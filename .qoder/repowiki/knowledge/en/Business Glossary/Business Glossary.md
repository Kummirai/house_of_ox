---
kind: business_term
name: Business Glossary
category: business_term
scope:
    - '**'
---

### Kapuka Food
- Definition：Internal name of the food-delivery platform spanning four apps: a customer ordering app, a driver/rider app, an admin dashboard, and a Next.js backend.

### frontend
- Definition：Legacy package name of the customer-facing Expo app (`customer/package.json` declares `name: frontend`). Scripts and references still point at `frontend@1.0.0`.
- Aliases：customer app

### driver
- Definition：Rider/delivery-driver Expo app, the only client that integrates `expo-updates` and `expo-notifications` for accepting and tracking orders on the road.
- Aliases：rider app

### admin
- Definition：Expo-based admin dashboard providing tabs for analytics, menu, orders, restaurants, riders, users, and settings.
- Aliases：admin dashboard

### backend
- Definition：Next.js 16 API/backend serving REST routes under `app/api/` (auth, orders, restaurants, menu, categories, admin sub-routes, debug, seed) backed by MongoDB Atlas.
- Aliases：api、server

### EAS profile
- Definition：Build configuration entry in `eas.json` — `development` (with development client), `preview` (internal distribution), and `production` (auto-incremented APK) — invoked via `npx eas-cli` scripts.
- Aliases：build profile

### OTA update
- Definition：Over-the-air code push performed by the driver app via `expo-updates` and `eas-cli update --branch production` without rebuilding the APK.
- Aliases：code push
