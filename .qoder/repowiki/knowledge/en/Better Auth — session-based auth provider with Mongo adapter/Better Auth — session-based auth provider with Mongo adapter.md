---
kind: external_dependency
name: Better Auth — session-based auth provider with Mongo adapter
slug: better-auth
category: external_dependency
category_hints:
    - auth_protocol
scope:
    - '**'
---

Backend uses `better-auth` v1.6.25 with `@better-auth/mongo-adapter` for persistence; sessions are configured in `backend/lib/session.ts` and the auth instance in `backend/lib/auth.ts`. Secrets come from `BETTER_AUTH_SECRET` and `BETTER_AUTH_URL` in `.env.local`. OAuth providers (Google, Facebook) are declared but disabled — their `*_CLIENT_ID`/`*_CLIENT_SECRET` fields are empty. The `driver` app consumes the same auth via `better-auth` directly (session cookies), while `admin` and `customer` use their own `services/auth.ts` wrappers around the backend endpoints.