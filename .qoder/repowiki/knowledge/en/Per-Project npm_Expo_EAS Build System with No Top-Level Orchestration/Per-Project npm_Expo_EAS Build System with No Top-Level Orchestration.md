---
kind: build_system
name: Per-Project npm/Expo/EAS Build System with No Top-Level Orchestration
category: build_system
scope:
    - '**'
source_files:
    - backend/package.json
    - backend/next.config.ts
    - customer/package.json
    - customer/eas.json
    - customer/app.json
    - driver/package.json
    - driver/eas.json
    - driver/app.json
    - driver/.npmrc
    - admin/package.json
    - admin/app.json
---

## Overview

This repository is a monorepo of four independent Node/Expo projects (`backend`, `customer`, `admin`, `driver`). There is **no top-level build system**: no root `Makefile`, no `Dockerfile`, no `docker-compose.yml`, no CI configuration (`.github/workflows`, CircleCI, Travis), and no shared build scripts at the repo root. Each subproject owns its own dependency manifest, build commands, and artifact pipeline.

## Toolchain per project

| Project | Runtime / Framework | Dependency manager | Build tooling | Artifact pipeline |
|---|---|---|---|---|
| `backend` | Next.js 16.2.12 (App Router) + TypeScript | npm (`package.json`) | `next build` / `next dev` / `next start` | None in-tree; `npm run build` produces `.next/` output |
| `customer` | Expo ~57.0.7 / React Native 0.86 / Expo Router | npm (`package.json`) | `expo start`, `expo lint` | EAS CLI via `build:production` script (`eas-cli@latest build --profile production --platform android`) |
| `admin` | Expo ~57.0.8 / React Native 0.86 / Expo Router | npm (`package.json`) | `expo start`, `expo lint` | No EAS config or build script present |
| `driver` | Expo ~57.0.8 / React Native 0.86 / Expo Router | npm (`package.json`) | `expo start`, `expo lint` | EAS CLI via `build:dev` / `build:preview` / `build:prod` scripts plus OTA `update` / `update:check` |

## Key files

- `backend/package.json` — defines `dev`, `build`, `start`, `lint` scripts using `next-*` commands; depends on `next`, `react`, `mongodb`, `better-auth`.
- `backend/next.config.ts` — minimal Next config exposing only `allowedDevOrigins: ["192.168.0.2"]`.
- `customer/package.json` — `start`, `android`, `ios`, `web`, `lint`, `reset-project`, and `build:production` (EAS Android APK).
- `customer/eas.json` — EAS profiles `development` (development client, internal distribution), `preview` (internal), `production` (`autoIncrement: true`, `android.buildType: "apk"`); `cli.version >= 21.0.2`; `appVersionSource: "remote"`.
- `driver/package.json` — `build:dev` / `build:preview` / `build:prod` all invoke `npx eas-cli build --profile <name> --platform android --non-interactive`; `update` pushes an OTA update to branch `production`.
- `driver/eas.json` — same profile shape as customer but explicitly sets `android.buildType: "apk"` for development and preview too; `runtimeVersion.policy: "appVersion"`.
- `driver/.npmrc` — `legacy-peer-deps=true` (relaxes peer dependency resolution).
- `admin/app.json` — Expo app metadata (slug `admin`, scheme `admin`, plugins `expo-router`, `expo-splash-screen`, experiments `typedRoutes`, `reactCompiler`).
- `customer/app.json` — slug `kummiraifood`, package `com.kummiraifoodsteam.kummiraifood`, Mapbox token and EAS projectId under `extra`.
- `driver/app.json` — slug `kummiraifood-driver`, package `com.kummiraifoodsteam.kapukadriver`, `updates.url` pointing to `u.expo.dev`, `runtimeVersion.policy: "appVersion"`.

## Architecture & conventions observed

1. **No cross-project orchestration.** Each directory is self-contained. A developer must `cd` into a project and run its scripts manually; there is no single command that builds everything.
2. **Expo apps use EAS for artifacts.** Both `customer` and `driver` pin `eas-cli` version constraints (`>= 21.0.2`) and define `development` / `preview` / `production` profiles. Production builds use `autoIncrement: true` so the app version bumps automatically rather than from `app.json` `version: "1.0.0"`.
3. **Android-only APKs.** All EAS profiles set `android.buildType: "apk"`; no iOS IPA builds are configured anywhere.
4. **Driver uses OTA updates.** The driver app declares `expo-updates` and `runtimeVersion.policy: "appVersion"`, with `update` / `update:check` scripts targeting the `production` branch on `u.expo.dev`.
5. **Backend has no containerization.** There is no Dockerfile or docker-compose; deployment would be done by running `npm run build` then `npm run start` (or `next start`).
6. **Linting is npm-script driven.** Every project exposes a `lint` script (`eslint` for backend, `expo lint` for Expo apps). `backend` additionally runs `eslint-config-next`.
7. **Peer dependency relaxation.** Only `driver` opts out of strict peer checks via `.npmrc` `legacy-peer-deps=true`.

## Conventions and constraints

- **Build entry points are npm scripts** inside each project's `package.json`; there is no Makefile, shell wrapper, or CI job at the repo root.
- **EAS CLI version is pinned** to `>= 21.0.2` in both `customer/eas.json` and `driver/eas.json`.
- **Production app versions auto-increment** via `eas.json` `build.production.autoIncrement: true` (customer and driver); the static `version: "1.0.0"` in `app.json` is not used for release numbering.
- **All mobile artifacts are Android APKs** — enforced by `android.buildType: "apk"` in every EAS profile across `customer/eas.json` and `driver/eas.json`.
- **Driver OTA updates target branch `production`** — enforced by the literal strings in `driver/package.json` (`--branch production`) and `driver/app.json` (`updates.url`).
- **Next.js dev origin is whitelisted** to `192.168.0.2` in `backend/next.config.ts`.
- **Experiments enabled consistently** — `typedRoutes` and `reactCompiler` are turned on in `admin/app.json` and `customer/app.json`; `driver/app.json` enables only `typedRoutes`.
- **No CI, Docker, or top-level build script exists** — confirmed by absence of `Makefile`, `Dockerfile`, `docker-compose.*`, and `.github/` directories at the repository root.