---
kind: external_dependency
name: MongoDB Atlas cluster — primary data store
slug: mongodb-atlas
category: external_dependency
category_hints:
    - vendor_identity
    - auth_protocol
scope:
    - '**'
---

The backend connects to a MongoDB Atlas replica set (`atlas-zntouz-shard-0`) using the `mongodb` Node driver v7. Database name is `kapuka_food` and connection details come from `MONGODB_URI` + `MONGODB_DB_NAME` in `.env.local`. The URI includes TLS and `authSource=admin`, so the driver performs SCRAM-style auth against the `admin` database before selecting `kapuka_food`. Models live under `backend/lib/models/` and are wired through `backend/lib/mongodb.ts`.