# Switching databases (local vs Neon)

Docker Compose always uses one file: **`.env`**. You do not edit `.env` by hand for each switch — copy a **profile** into it with a script.

| Profile | Database | Typical use |
|--------|----------|-------------|
| **Local** | Postgres in Docker (`poc_db`, database `poc`) | Dev, seeds, experiments |
| **Neon** | Cloud Postgres (`neondb` on Neon) | Shared / production-like data |

Same `docker-compose.yaml` for both. The app and MCP read connection settings from `.env`.

---

## Files

| File | In git? | Purpose |
|------|---------|--------|
| `.env.local.example` | Yes | Template for local profile |
| `.env.neon.example` | Yes | Template for Neon profile |
| `.env.local` | No | Your local secrets & settings (copy from example) |
| `.env.neon` | No | Your Neon secrets & settings (copy from example) |
| `.env` | No | **Active** profile — what `docker compose up` uses |

Each profile includes **app** settings (`PGHOST`, `PGUSER`, …) and **MCP** settings (`POSTGRES_DSN`, `MCP_HTTP_PORT`, …) in one place.

---

## First-time setup

```bash
cp .env.local.example .env.local
cp .env.neon.example .env.neon
```

Edit `.env.local` if needed (defaults match Docker `poc` / `mcp_reader`).

Edit `.env.neon`:

- `PGUSER` / `PGPASSWORD` — Neon **write** user (e.g. `neondb_owner`), **pooler** host in `PGHOST`
- `POSTGRES_DSN` — Neon **read-only** `mcp_reader`, **direct** host (hostname **without** `-pooler`), with `?sslmode=require`

Then pick a profile:

```bash
./scripts/switch-to-local.sh
# or
./scripts/switch-to-neon.sh
```

Restart the stack so containers pick up the new `.env`:

```bash
docker compose down
docker compose up -d
```

---

## Switch profile (day to day)

```bash
./scripts/switch-to-local.sh    # .env ← .env.local
# or
./scripts/switch-to-neon.sh     # .env ← .env.neon

docker compose down && docker compose up -d
```

Optional — only recreate services that use the DB:

```bash
docker compose up -d --force-recreate app postgres-mcp
```

---

## Verify

**App**

```bash
curl -s http://127.0.0.1:3050/api/db-health | python3 -m json.tool
```

| Profile | Expect |
|---------|--------|
| Local | `"database": "poc"`, `"user": "poc"`, `"host": "db"`, `"ssl": false` |
| Neon | `"database": "neondb"`, owner user, `*.neon.tech` host, `"ssl": true` |

UI: http://localhost:3050

**MCP (Cursor)**

- Config: `.cursor/mcp.json` → `http://127.0.0.1:5000/mcp` (port from `MCP_HTTP_PORT` in `.env`)
- After switch, restart MCP in **Cursor Settings → MCP** if tools stop responding.
- MCP logs: `docker logs postgres-mcp` — should show `Application startup complete` (no pool connection errors).

---

## SSL notes

- **Local:** No SSL between containers (`PGHOST=db`). Set `PGSSLMODE=disable` (not empty). Empty `PGSSLMODE=` makes Query-tab **PG Dump** fail (`invalid sslmode value: ""`).
- **Neon app:** Set `PGSSLMODE=require` in `.env.neon` (passed into the app container). PG Dump then uses SSL against the pooler.
- **Neon MCP:** Put `sslmode=require` on `POSTGRES_DSN`. Use the **direct** endpoint for MCP, not the pooler (pooler rejects some MCP driver startup options).

---

## What still runs on Neon profile

`docker compose up` still starts the local **`db`** service for pgAdmin and optional local tooling. The **app** and **MCP** ignore it when `.env` points at Neon.

---

## Related docs

- Local vs Neon row sync (not a full clone): [`LOCAL_VS_NEON_SYNC.md`](LOCAL_VS_NEON_SYNC.md)
- Schema: [`SCHEMA.md`](SCHEMA.md)
- Design / architecture: [`DESIGN.md`](DESIGN.md)