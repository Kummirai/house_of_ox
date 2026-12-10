Three Next.js App Router route handlers under `app/api/`:
- `GET /api/categories` — delegates to `getAllCategories` from `@/lib/models/Category`.
- `GET /api/menu` — parses `category`, `restaurant`, and `search` query params and delegates to `getAllMenuItems` from `@/lib/models/MenuItem`.
- `POST /api/seed` — connects to MongoDB via `connectToDatabase()`, then calls `insertCategories`, `insertRestaurants`, and `insertMenuItems` with hard-coded seed arrays (`categories`, `restaurantDocs`, `menuItems`) defined at module scope; returns document counts per collection.

Dependency direction is one-way: these routes depend on `@/lib/models/*` (CRUD helpers) and `@/lib/mongodb` for the connection; they are not depended upon by other modules. Each handler wraps its body in try/catch and returns `NextResponse.json` with an `{ error }` payload on failure.