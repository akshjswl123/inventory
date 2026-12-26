# Local `poc` vs Neon `neondb` (26 Dec 2026)

Not a full clone. Local is a **diverged dump** plus later UI work (scoop v2) plus **selective copies** from Neon (IN after 9 Dec, store/kitchen **21 Dec** snapshots, OUT after 14 Dec).

App today: Docker **local** (`PGHOST=db`, database `poc`, `PGSSLMODE=disable`). Neon is live shop data. Toggle: [`SWITCH_DATABASES.md`](SWITCH_DATABASES.md).

---

## What we copied (keep both histories)

| What | Rule | Result on local |
|------|------|-----------------|
| `orders` / `order_items` | Missing `(vendor, dt, billno)` after **2026-12-09** | 19 new bills (ids 105–123). Did not copy Neon ids. |
| `stock_baselines` | Insert Neon **21 Dec**; keep **14 Dec** | 14 Dec still there (15 PGs still ACTIVE). 21 Dec 95 ACTIVE. Unique: one ACTIVE per pgNo — older ACTIVE retired when 21 Dec landed. |
| `kitchen_stock_baselines` | Insert Neon **21 Dec**; keep **14 Dec** | 14 Dec 70 PGs (51 still ACTIVE). 21 Dec 30 ACTIVE. |
| `inventory_out` / `_items` | All Neon issues with `dt > 14 Dec` | 6 headers / 52 lines. **Same day, same items twice is valid** (15 Dec 15:01, 15:02, 17:10 all kept). |

Scripts (idempotent-ish):

- `scripts/oneoff/sync_neon_orders_after_date.js`
- `scripts/oneoff/sync_neon_baselines_and_out_after_date.js` (dates as `::text` — node-pg `date` was shifting to 20 Dec)

Unmatched `scoop_id` after copy (user fixing IN in UI):

- Bills: [RF5139112 15 Dec](http://localhost:3050/index.html?tab=in&billNo=RF5139112&dt=2026-12-15), [8914 23 Dec](http://localhost:3050/index.html?tab=in&billNo=8914&dt=2026-12-23) — `kg_in` / `superpkt_in` / extra spaces. SQL: `scripts/useful_queries/unmatched_in_scoop_fix_bills.sql`
- OUT: 5 lines `pkt_out` (pg 12, 111A, 74, 79)

---

## Local-only schema (not on Neon)

Do **not** expect these on Neon. App on local **needs** them (v2 stock).

- `raw_materials_scoop`, `raw_materials_in` / `_out` / `_inventory` / `_reciepe`
- `dishes_scoop`, `dishes_out` / `_reciepe` / `_inventory`, `dishes_default_scoop_destination_unit`
- `dish_cost_lines`
- views `current_stock_by_pgno_v2`, `v_dishes_scoop_lookup_wires`

`scoop_config` is on **both** (7684 rows). Legacy; local v2 stock does not use it for qty.

---

## Not in full sync (shared tables)

### Orders — not “Neon-only new shop bills”

**Only Neon (3)** — look like bill-number edits vs local, same vendor/date:

| Neon | Local |
|------|--------|
| Paneer 12 Nov **1211** | **12112** |
| Paneer 5 Dec **99** | **992** |
| Paneer 8 Dec **01** | **013** |

**Only local (11)** never on Neon: extra 23 Nov bills, paneer 11–13 Dec, Chanduram INV2723 / INV2694, etc.

`order_items` counts differ because of that, duplicate 8914 lines on local, and Neon saves after the copy.

### `inventory_out` / `_items` — why local has **more**

Copied Neon after 14 Dec. **Did not delete** local-only 10–14 Dec issues (ids 45–52, including two issues on 12/13/14 Dec).

15/17/18/22 Dec OUT **is on both**. **Neon 13 Dec 14:59** (1 line) was **not** copied (`dt > 14 Dec`).

Local `_items` 407 vs Neon 352 ≈ 52 copied lines + leftover 10–14 Dec local lines.

### `dishes`

Nothing missing on local. Local extras: **P100** Chop masala, **P101** PROCESSED MASALA OF TIKKA. Neon recipe code **P10** vs local **P100**.

### `recipe_entries`

Not a missing-Neon problem. 183 current recipes on both. Local **version is higher** on 22 dishes (edited locally). One code: Neon **P10** / local **P100**.

### `item_versions` — **still used by the app**

Recipe Maker, dish cost, RMC, estimator, Query calculate-cost. Types: `dishes`, `dish_cost_staging`, `raw_materials_cost`, `scoop_config`. Recipe/RMC/scoop counters match; `dish_cost_staging` 180 Neon vs 190 local.

### `raw_materials_cost`

Not Neon-ahead only. Latest per pgNo: ~99 same bill, **25 different bill**, 3 PGs Neon-only latest (48, 67, B5 on 7998). Neon extra versions mostly 7998/8914. Local extra 24–26 Dec from using the app locally.

### `dish_cost_staging`

Treat as **N/A** for sync (rebuild locally from Query calculate cost). Neon has more historical staging rows.

### Other count gaps (not copied)

`item_report_csv_*`, `dish_cost_sql_run` / `_after_ersion`, scoop_config backups, `initail_raw_materail_cost_billno_reciepe` (0 Neon / 162 local), `saved_sql_analyses` (0 Neon / 8 local).

---

## Will the app run fine?

**Yes on local Docker** (`poc` + v2 scoop tables). Inventory In/Out, Recipe, current stock v2, Query, baselines all talk to local.

Caveats (wrong **numbers**, not crashes):

1. Unmatched `scoop_id` on those IN/OUT lines → dest qty / stock for those PGs off until Save / `_in`/`_out` scoop exists.
2. Current store stock uses **21 Dec** ACTIVE where that pgNo exists; kitchen PGs only on **14 Dec** still use 14 Dec.
3. Do **not** `switch-to-neon.sh` for the current app without applying v2 scoop DDL on Neon — `current_stock_by_pgno_v2` and `raw_materials_scoop` are missing there.
4. Do not bulk upsert RMC from all orders unless you want local 24–26 Dec rates overwritten from `scoop_config`.

---

## Next actions (only if you want closer sync)

1. Finish Fix-bill scoops (RF5139112, 8914); de-dupe 8914 lines. Optional: add `kg` / `superpkt` `_in` cores.
2. Decide local-only OUT 10–14 Dec: keep (local ops) or delete if Neon is truth.
3. Copy Neon OUT **13 Dec 14:59** if you want that issue.
4. Do **not** overwrite local recipes with Neon v1 on the 22 dishes local already bumped.
5. RMC: copy missing Neon versions **or** keep local latest — pick one source of truth per pgNo; do not blindly merge version numbers.
6. Rebuild dish cost on local when recipes/RMC are settled (`dish_cost_staging` N/A to copy).
7. Optional: copy Neon 13 Dec OUT; ignore CSV report / staging backups unless you need history dumps.

PG Dump on Query tab works on local (`PGSSLMODE=disable`). It dumps **whatever DB the app is pointed at**.
