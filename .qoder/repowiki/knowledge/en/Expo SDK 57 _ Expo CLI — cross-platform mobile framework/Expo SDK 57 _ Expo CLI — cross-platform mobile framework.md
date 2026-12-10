---
kind: external_dependency
name: Expo SDK 57 / Expo CLI — cross-platform mobile framework
slug: expo
category: external_dependency
category_hints:
    - framework_behavior
scope:
    - '**'
---

All three client apps (`customer`, `admin`, `driver`) are Expo Router projects on Expo SDK 57 (React Native 0.86). The `expo` package exposes its CLI via `node_modules/expo/bin/cli`, which delegates to `@expo/cli` installed as a nested dependency under `node_modules/expo/node_modules/@expo/cli`; if `node_modules/.bin` is missing or empty, `npm start` fails with `'expo' is not recognized`. Each app has `expo-dev-client` (development/preview builds) and `expo-updates` (driver only, for OTA updates against EAS). Build profiles are declared per-app in `eas.json` with `development`/`preview`/`production` entries; production builds output Android APKs by default.

- verify exact API/params against official docs