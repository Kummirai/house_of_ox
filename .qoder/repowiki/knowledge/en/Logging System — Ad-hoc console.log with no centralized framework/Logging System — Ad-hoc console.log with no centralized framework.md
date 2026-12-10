---
kind: logging_system
name: Logging System — Ad-hoc console.log with no centralized framework
category: logging_system
scope:
    - '**'
source_files:
    - backend/lib/mongodb.ts
    - backend/lib/auth.ts
    - admin/src/services/api.ts
    - admin/src/services/auth.ts
    - customer/src/app/tracking.tsx
    - driver/src/app/(tabs)/active.tsx
    - driver/src/app/navigation.tsx
---

## What system/approach is used

The repository does **not** use a dedicated logging framework (no winston, pino, bunyan, debug, @sentry, etc.). Logging is entirely ad-hoc:

- Backend (`backend/`) uses bare `console.log` / `console.error` calls.
- Admin client (`admin/src/services/api.ts`, `admin/src/services/auth.ts`) uses `console.log` / `console.error` / `console.warn` for request/response debugging.
- Customer and driver apps (`customer/`, `driver/`) only emit `console.warn` for Directions API errors.
- The only structured logger configuration present is inside `better-auth` via `logger: { level: "info" }` in `backend/lib/auth.ts`.

There is no shared logger module, no log-level management, no sinks, and no routing of output to files or external services.

## Key files and packages

- `backend/lib/mongodb.ts` — connection lifecycle logs: `[DB] Using cached connection`, `[DB] MONGODB_URI: ...`, `[DB] Connected successfully`, `[DB] Using database: ...`, plus error paths emitting `[DB] Connection failed`, `[DB] Error code`, `[DB] Full error`.
- `backend/lib/auth.ts` — configures `betterAuth` with `logger.level = "info"`; this is the only place where a third-party library's internal logger is tuned.
- `admin/src/services/api.ts` — verbose `[API]`-prefixed `console.log` lines for method/url, body, cookies, CSRF token, response status, Set-Cookie, success body, error body, and fetch errors.
- `admin/src/services/auth.ts` — `[AUTH]`-prefixed `console.log` lines for signIn/signUp/getSession/signOut flows.
- `customer/src/app/tracking.tsx` and `driver/src/app/(tabs)/active.tsx`, `driver/src/app/navigation.tsx` — `console.warn("Directions API error:", err)` on map-direction failures.

## Architecture and conventions

Observed patterns (descriptive):

1. **Tag-prefix convention**: All `console.log`/`console.error` calls prefix messages with a bracketed tag identifying the subsystem, e.g. `[DB]`, `[API]`, `[AUTH]`. This is the de-facto way to distinguish sources since there is no logger instance.
2. **No central logger module**: There is no `lib/logger.ts` or equivalent; every file that needs to log calls `console.*` directly.
3. **Debug-only verbosity in admin**: The admin API client logs request bodies, cookies, and CSRF tokens — clearly intended as development-time diagnostics rather than production logging.
4. **Error vs info separation**: Success/connection events go through `console.log`; failures go through `console.error` (e.g. `mongodb.ts` connection failure path).
5. **Third-party logger tuning only**: The only non-console logging configuration is `betterAuth`'s `logger.level = "info"` in `backend/lib/auth.ts`.

## Conventions and constraints

- **Convention (observed)**: Prefix every log message with a `[SUBSYSTEM]` tag so output can be grepped by source.
- **Convention (observed)**: Use `console.log` for informational/connection events and `console.error` for failures.
- **Constraint (enforced by absence)**: No lint rule, build script, or CI step enforces a logging policy — there is no `eslint.config.mjs` rule banning `console.*` and no `@sentry`/`winston` dependency in `package.json`.
- **Constraint (enforced by code)**: `betterAuth` logger level is explicitly pinned to `"info"` in `backend/lib/auth.ts`; changing it requires editing that file.
- **Note**: Because logging is unstructured `console.*` output, there is no structured field schema, no log rotation, and no sink configuration anywhere in the repo.