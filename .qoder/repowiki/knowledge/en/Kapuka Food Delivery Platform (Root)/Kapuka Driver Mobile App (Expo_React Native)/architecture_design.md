The app is an Expo Router file-system based project rooted at `src/app`, with route groups under `(tabs)` for the main tabbed shell (`orders`, `active`, `history`, `earnings`, `profile`) and top-level screens for `auth/login`, `auth/register`, `order/[id]`, and `order-request`. A shared `src/app/_layout.tsx` wraps the router tree, while `src/app/navigation.tsx` renders a full-screen Mapbox map view that fetches driving directions from the Mapbox Directions API and overlays driver/destination markers plus a traffic-aware info panel.

State and data flow are layered:
- `src/context/AuthContext.tsx` exposes `AuthProvider` / `useAuth()` and enforces `role === 'driver'` on sign-in/sign-up.
- `src/services/auth.ts` defines typed `User`/`Session` interfaces and calls `/api/auth/*` endpoints via the HTTP client.
- `src/services/api.ts` is the single HTTP entry point: it persists Better-Auth cookies + CSRF token in `AsyncStorage` (`@kapuka_cookies`), merges `Set-Cookie` headers, injects `Cookie`/`x-csrf-token`/`Origin` headers, and exports `api.get/post/put/patch/delete`.
- `src/hooks/useLocation.ts` wraps `expo-location` to request foreground permissions and watch position updates.
- `src/theme/colors.ts` and `gradients.tsx` centralize design tokens; `src/components/` holds reusable UI (`ScreenContainer`, `RiderTabBar`, `FieldError`, `Pattern`).

Dependency direction is one-way: screens → context/hooks → services → `api.ts` → native modules (`expo-location`, `@rnmapbox/maps`, `expo-secure-store`, `expo-notifications`). The root `App.tsx` is a placeholder; the real entry is `index.ts` bootstrapping `expo-router/entry`.