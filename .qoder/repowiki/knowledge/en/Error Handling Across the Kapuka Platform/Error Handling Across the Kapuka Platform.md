---
kind: error_handling
name: Error Handling Across the Kapuka Platform
category: error_handling
scope:
    - '**'
source_files:
    - backend/lib/session.ts
    - backend/lib/auth.ts
    - backend/app/api/admin/drivers/route.ts
    - backend/app/api/admin/orders/[id]/assign/route.ts
    - backend/app/api/admin/orders/[id]/status/route.ts
    - backend/app/api/auth/session/route.ts
    - backend/app/api/debug/route.ts
    - admin/src/services/api.ts
    - customer/src/services/api.ts
    - driver/src/services/api.ts
---

## Overview

The Kapuka platform uses a simple, ad-hoc error-handling strategy with no centralized error framework. Errors are represented as plain JavaScript `Error` objects (mostly string messages) on the backend and returned as JSON `{ error: string }` payloads from Next.js API routes. On the client side, all three Expo apps share an identical `services/api.ts` helper that wraps `fetch` and returns a `{ data?, error? }` tuple instead of throwing.

There is **no** custom error class hierarchy, no sentinel error constants file, no global error middleware, and no `panic`/`recover` equivalent in this JS codebase.

## Backend (Next.js App Router)

### Authentication errors
- `backend/lib/session.ts` defines `requireAdminSession(headers)` and `requireDriverSession(headers)`. Both throw `new Error("UNAUTHORIZED")` when the session is missing or the role does not match.
- Route handlers catch these via `try/catch` and inspect `error.message === "UNAUTHORIZED"` to return `NextResponse.json({ error: "Unauthorized" }, { status: 401 })`.
- Example: `backend/app/api/admin/drivers/route.ts`, `backend/app/api/admin/orders/[id]/assign/route.ts`, `backend/app/api/admin/orders/[id]/route.ts`, `backend/app/api/admin/orders/[id]/status/route.ts`, `backend/app/api/admin/categories/route.ts`, `backend/app/api/admin/menu/route.ts`, `backend/app/api/admin/restaurants/route.ts`, `backend/app/api/admin/restaurants/[id]/route.ts`.

### Validation / business errors
- Route handlers return early with explicit HTTP status codes and human-readable messages:
  - `400`: e.g. `{ error: "driverId is required" }`, `{ error: "status is required" }`, `{ error: "menuName is required" }`.
  - `404`: e.g. `{ error: "Order not found" }`, `{ error: "Not found" }`.
- These are written inline per route; there is no shared validation layer or error-code enum.

### Generic fallback
- Every admin route follows the same shape: wrap body in `try/catch`, check for `"UNAUTHORIZED"`, otherwise return `{ error: error.message || "Failed to ..." }` with `status: 500`.
- Some routes (e.g. `backend/app/api/admin/restaurants/[id]/route.ts`) return `error.message` directly without a fallback string.

### Session endpoint
- `backend/app/api/auth/session/route.ts` catches any exception and returns `{ user: null, session: null }` with `status: 401` — it swallows the actual error message.

### Debug endpoint
- `backend/app/api/debug/route.ts` is a diagnostic GET that connects to MongoDB, pings the database, lists collections, and returns a `{ ok, logs }` payload. It catches exceptions and appends `error.constructor.name`, `error.message`, `error.code`, and `error.cause` to the log array before returning `status: 500`. This is the only place where raw error internals are surfaced.

### No global error handler
- There is no `app/error.tsx`, no `unhandledrejection` listener, and no Next.js `onRequestError` hook. Uncaught exceptions bubble up to Next.js's default error response.

## Client-side (Expo apps)

All three mobile apps (`admin`, `customer`, `driver`) ship an almost identical `src/services/api.ts`:

- A private `request<T>(method, path, opts)` function performs `fetch` with a 10-second `AbortController` timeout (only in `admin`; `customer` and `driver` omit the timeout).
- Success responses (`2xx`) return `{ data }`.
- Non-2xx responses build an `errorMsg` starting with `Request failed (${res.status})`, then attempt to parse the body and override it with `errBody.message || errBody.error` if present. The inner `res.json()` parse is wrapped in `try/catch {}` so a malformed error body degrades gracefully.
- Network-level failures (DNS failure, abort, CORS, etc.) are caught by the outer `catch (err: any)` and return `{ error: err.message || "Network error" }`.
- Cookie persistence around `AsyncStorage` is also wrapped in `try/catch {}` blocks that silently swallow errors.
- The exported `api` object exposes typed `get/post/put/patch/delete` helpers returning `Promise<{ data?: T; error?: string }>`. Callers must check `error` rather than relying on thrown exceptions.

Key differences between the three clients:
- `admin/src/services/api.ts` includes a 10s request timeout and more verbose `console.log` output (including cookies and CSRF token). It also sends the `x-csrf-token` header extracted from the `better-auth.csrf-token` cookie.
- `customer` and `driver` add `headers["Origin"] = API_BASE_URL` and do not set a timeout.
- All three extract the CSRF token via the regex `/better-auth\.csrf-token=([^;]+)/`.

## Conventions observed

1. **Backend auth errors are signaled by throwing `new Error("UNAUTHORIZED")`** from `lib/session.ts` and matched by `error.message === "UNAUTHORIZED"` in each route handler. This is the only sentinel-error convention in the repo.
2. **Every admin API route wraps its body in `try/catch`** and converts errors into `NextResponse.json({ error: ... }, { status: ... })`.
3. **HTTP status codes are chosen per-route**: `401` for unauthorized, `400` for missing/invalid parameters, `404` for not-found resources, `500` for unexpected server errors.
4. **Client requests never throw**; they resolve with `{ data, error }`. Callers are responsible for checking `error`.
5. **Silent swallowing of non-critical errors**: `AsyncStorage` read/write operations use bare `catch {}` blocks, so storage failures degrade silently.
6. **No central error types, error codes, or middleware** exist. Each route repeats the same pattern.
7. **Debug endpoint** is the only place where raw error metadata (`constructor.name`, `code`, `cause`) is collected and returned to the caller.

## Key files

- `backend/lib/session.ts` — throws `Error("UNAUTHORIZED")` for auth checks
- `backend/lib/auth.ts` — Better-Auth configuration (session expiry, trusted origins)
- `backend/app/api/admin/drivers/route.ts` — example of try/catch + UNAUTHORIZED handling
- `backend/app/api/admin/orders/[id]/assign/route.ts` — example of 400/404/401/500 handling
- `backend/app/api/admin/orders/[id]/status/route.ts` — example of parameter validation
- `backend/app/api/auth/session/route.ts` — session endpoint that swallows errors
- `backend/app/api/debug/route.ts` — diagnostic endpoint surfacing raw error details
- `admin/src/services/api.ts` — client request wrapper with timeout and error normalization
- `customer/src/services/api.ts` — client request wrapper (no timeout)
- `driver/src/services/api.ts` — client request wrapper (no timeout)
