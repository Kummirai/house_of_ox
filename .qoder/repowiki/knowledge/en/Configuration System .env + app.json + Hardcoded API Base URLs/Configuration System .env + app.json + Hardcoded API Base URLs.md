---
kind: configuration_system
name: 'Configuration System: .env + app.json + Hardcoded API Base URLs'
category: configuration_system
scope:
    - '**'
source_files:
    - backend/.env.local
    - backend/lib/mongodb.ts
    - backend/lib/auth.ts
    - backend/lib/session.ts
    - backend/next.config.ts
    - backend/scripts/seed.ts
    - admin/app.json
    - admin/src/services/api.ts
    - customer/app.json
    - customer/src/services/api.ts
    - driver/app.json
    - driver/src/services/api.ts
---

## Overview

The Kapuka Food Delivery Platform is a multi-package monorepo containing three Expo mobile apps (`admin`, `customer`, `driver`) and one Next.js backend (`backend`). Configuration is handled in an ad-hoc, per-package manner with no shared configuration library or central config service. The system relies on three mechanisms:

1. **`.env` files** for the backend (server-side secrets).
2. **`app.json` / `eas.json`** for Expo build metadata, permissions, and plugin tokens.
3. **Hardcoded constants** inside each client app's `src/services/api.ts` for the backend URL.

There is no runtime feature-flag system, no `.yaml`/`.toml`/`.properties` files, and no centralized config loader across packages.

---

## Backend Configuration

### Environment Variables

All server-side configuration lives in `backend/.env.local` and is consumed directly via `process.env` at module load time:

- `MONGODB_URI` — MongoDB Atlas connection string (required; used by `lib/mongodb.ts` and `scripts/seed.ts`).
- `MONGODB_DB_NAME` — database name, defaults to `kapuka_food` if unset.
- `BETTER_AUTH_SECRET` — Better-Auth signing secret.
- `BETTER_AUTH_URL` — base URL for Better-Auth cookies.
- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` — OAuth providers (currently empty/disabled).
- `FACEBOOK_CLIENT_ID` / `FACEBOOK_CLIENT_SECRET` — OAuth providers (currently empty/disabled).

### Connection Layer

`backend/lib/mongodb.ts` reads these variables at import time and caches the `MongoClient` and `Db` instances in module-level variables (`cachedClient`, `cachedDb`). A single exported `connectToDatabase()` function returns the cached pair, reusing the connection across requests.

### Auth Configuration

`backend/lib/auth.ts` constructs the Better-Auth instance lazily (first call to `getAuth()`). It reads `GOOGLE_CLIENT_ID`/`SECRET` and `FACEBOOK_CLIENT_ID`/`SECRET` from `process.env` for social providers, and hardcodes cookie attributes (`sameSite: "none"`, `secure: true`) plus a fixed list of `trustedOrigins` including `http://localhost:8081`, `http://192.168.0.2:8081`, `http://localhost:3000`, and `http://192.168.0.2:3000`. Session expiry is set to 7 days with a 1-day update age.

### Next.js Config

`backend/next.config.ts` is minimal: it only sets `allowedDevOrigins: ["192.168.0.2"]`.

---

## Mobile App Configuration

### Expo Metadata (`app.json`)

Each app has its own `app.json` under its root directory:

- `admin/app.json` — declares `name: "admin"`, `slug: "admin"`, scheme `admin`, Android adaptive icons, web output `static`, plugins `expo-router` + `expo-splash-screen`, experiments `typedRoutes` + `reactCompiler`.
- `customer/app.json` — `name: "Kapuka Food"`, `slug: "kummiraifood"`, scheme `kummiraifood`, location permissions, Mapbox token in `plugins["@rnmapbox/maps"]`, Mapbox access token in `extra.mapboxAccessToken`, EAS project ID in `extra.eas.projectId`.
- `driver/app.json` — `name: "Kapuka Driver"`, `slug: "kummiraifood-driver"`, scheme `kummiraifood-driver`, location + foreground-service permissions, notifications plugin, Mapbox token, `updates.url` pointing to an Expo Updates endpoint, `runtimeVersion.policy: "appVersion"`, EAS project ID.

Build profiles are referenced via `package.json` scripts using `eas-cli` (e.g. `build:dev`, `build:preview`, `build:prod`, `update`, `update:check`). No separate `eas.json` was found in the tree.

### Hardcoded Backend URL

Every mobile app defines a hardcoded `API_BASE_URL` constant in its `src/services/api.ts`:

- `admin/src/services/api.ts` → `const API_BASE_URL = "http://192.168.0.2:3000";`
- `customer/src/services/api.ts` → `const API_BASE_URL = "http://192.168.0.2:3000";`
- `driver/src/services/api.ts` → `const API_BASE_URL = "http://192.168.0.2:3000";`

All three also export `{ API_BASE_URL }` for reuse. There is no environment variable, no `EXPO_PUBLIC_` prefix, and no `expo-constants` usage for this value — it is a literal IP address that must be changed manually per developer machine.

### Client-Side Secrets

The driver app depends on `expo-secure-store` (in `driver/package.json`) but there is no corresponding secure-storage wrapper visible in the provided paths. The customer and admin apps depend on `@react-native-async-storage/async-storage` for local state (e.g. cart, auth context) rather than secrets.

---

## Conventions Observed

- **Backend secrets live in `.env.local`** and are read via `process.env` at module scope, not through a typed config object.
- **MongoDB credentials are required** — `MONGODB_URI` is accessed with a non-null assertion (`!`), so a missing value will throw at import time.
- **Default values are applied inline** — e.g. `MONGODB_DB_NAME || "kapuka_food"`.
- **Trusted origins are hardcoded** in `lib/auth.ts` as a static array; adding a new dev host requires editing the source file.
- **Mobile apps pin the backend URL as a literal string** in `src/services/api.ts`; changing the backend host requires editing all three apps.
- **Expo build metadata (icons, permissions, plugins, tokens) is declared in `app.json`**, with some tokens duplicated between `plugins` and `extra` (Mapbox token appears in both `customer/app.json` and `driver/app.json`).
- **No cross-package config sharing** exists — each package owns its own `app.json`, `package.json`, and env setup independently.

---

## Constraints Enforced by Code

- `MONGODB_URI` must be present at process start; otherwise `lib/mongodb.ts` throws when imported.
- Better-Auth session cookies require `sameSite: "none"` and `secure: true`, meaning the backend must be served over HTTPS or `localhost` with explicit trust.
- Social provider clients are optional — empty `GOOGLE_CLIENT_ID`/`FACEBOOK_CLIENT_SECRET` simply disables those providers without erroring.
- `next.config.ts` enforces `allowedDevOrigins: ["192.168.0.2"]`, restricting which origins can reach the dev server.