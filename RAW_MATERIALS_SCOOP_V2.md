# Raw materials scoop v2 — behavior contract

Companion to [`SCHEMA.md`](SCHEMA.md) and [`scripts/51_raw_materials_scoop.sql`](scripts/51_raw_materials_scoop.sql).

This document captures **agreed rules** so Bill In, Inventory Out, RMC save, gap reports, and imports stay aligned. **Do not reintroduce per-row legacy wire prefixes in fetch paths.**

---

## Tables and roles

| Object | Role |
|--------|------|
| `raw_materials_scoop` | Master row per **(pgNo `scoop_item_id`, core `scoop_name`, version)**. `scoop_name` is **core only** (`pkt`, `gm`, `bag`, …), not the full wire string. |
| `raw_materials_in` / `_out` / `_reciepe` / `_inventory` | Lookup: which `scoop_id` applies on a **pg_no** for that UI context, plus `suffix` (`_in`, `_out`, …). |
| `raw_material_selected_scoop` | **One canonical wire prefix per pgNo** (or dish code): `selected_scoop_name`. Chosen on **raw material scoop names** UI; required before adding scoops on **Scoop v2** UI. |
| `raw_materials_scoop.scoop_item_name` | Stored display/canonical name on the master row (aligned with selected scoop when created/edited via Scoop v2 API). **Not** the source of truth for Bill In/Out dropdown wires at runtime (see below). |
| `scoop_config` | Legacy flat config. **Sunset later.** Live stock is `current_stock_by_pgno_v2` (`scripts/56_current_stock_by_pgno_v2.sql`); Bill In/Out pickers use v2 only when `raw_materials_scoop` exists. |

**Multiple `raw_materials.itemname` rows can share one `pgNo`.** Only **one** wire prefix per pgNo is active for v2 wires: `raw_material_selected_scoop.selected_scoop_name`.

---

## Wire string (full scoop name on bills / out lines)

Steady-state wire for Bill In / Out / RMC join:

```text
LOWER(TRIM(COALESCE(NULLIF(TRIM(selected_scoop_name), ''), scoop_item_name)))
  || '_' || LOWER(TRIM(core scoop_name))
  || COALESCE(NULLIF(LOWER(TRIM(lookup.suffix)), ''), '_in' | '_out' | …)
```

Examples (pg 73, selected = `butter`, cores `pkt` and `gm`):

- In: `butter_pkt_in`, `butter_gm_in`
- Out: `butter_pkt_out`, `butter_gm_out`

**Implementation (single source):** [`rmScoopBillIn.js`](rmScoopBillIn.js)

- `sqlRmScoopItemNameLower`, `sqlRmScoopInWire`, `sqlRmScoopOutWire`
- `loadRmScoopBillInCatalog` / `loadRmScoopBillOutCatalog` → `SCOOP_IN_CATALOG` / `SCOOP_OUT_CATALOG` on `/api/static-data`
- Catalog queries **LEFT JOIN** `raw_material_selected_scoop` on lookup `pg_no`

Any SQL that matches bill/out lines to v2 scoops must use the **same expression** (not bare `rms.scoop_item_name` alone).

| Consumer | File |
|----------|------|
| Static In/Out/Recipe (raw material) pickers | `rmScoopBillIn.js` → `staticDataQueries.js` |
| `raw_materials_cost` from bills | `dbqueries.js` (`sqlRmScoopInWire` + `rss` join) |
| RMC line review | `scripts/useful_queries/raw_materials_cost_line_detail.sql` |
| Bill In gap report | `scripts/useful_queries/order_items_v2_scoop_in_gaps.sql` |
| Inventory Out gap report | `scripts/useful_queries/inventory_out_v2_scoop_out_gaps.sql` |
| Recipe raw-ingredient gap report | `scripts/useful_queries/recipe_entries_v2_scoop_reciepe_gaps.sql` |
| Store stock qty (Other tab / API) | `current_stock_by_pgno_v2` — `_in`/`_out` movements, `_inventory` for baseline scoop (`scripts/56_current_stock_by_pgno_v2.sql`). Legacy `current_stock_by_pgno` sunset later. |

UI filters pickers by **pgNo** only (`scoopStaticBuilders.scoopPickerCatalogForMaterial`); wires for that pg all share the **selected** prefix after fetch.

---

## What sets `scoop_item_name` on master rows

| Path | Rule |
|------|------|
| **Scoop v2 UI** create/edit | `resolveScoopItemName()` in `raw_materials_scoop_page_api.js`: `raw_material_selected_scoop` first, else first `raw_materials.itemname` on pg. Fails if neither exists. |
| **One-off import** | `scripts/oneoff/populate_raw_materials_scoop_from_scoop_config_v1.sql`: `scoop_item_name` = **selected scoop**, else first catalog itemname, **not** legacy `scoop_config.scoop_item_name` per wire. |
| **Raw material scoop names UI** | Updates **`raw_material_selected_scoop` only** (`saveRawMaterialScoopNameSelections` in `dbqueries.js`). **Does not** `UPDATE raw_materials_scoop`. |

Bill In/Out tabs read wires from **selected scoop at fetch time**, so changing selected name immediately changes dropdown options without rewriting master rows.

Optional one-time display sync (not used by the app):

- `scripts/oneoff/align_raw_materials_scoop_item_name_from_selected_scoop.sql`

---

## Legacy / diverged data

Historical `order_items.scoopin` or `inventory_out_items.scoop_out` may still use **old prefixes** (e.g. long vendor name) from before selected scoop was set or from legacy `scoop_config` import.

- **Fix in UI:** gap pages → deep link → correct scoop → Save  
  - Bill In: `raw_material_scoop_fix_bill_scoop.html`  
  - Out: `raw_material_scoop_fix_out_scoop.html`
- Gap SQL parses cores using `raw_material_selected_scoop` + `scoop_wire_core_key()`. Old wires that do not start with the selected prefix may show `no_active_v2_scoop_for_core` until the line is re-saved with a current wire.
  - Bill In: `raw_material_scoop_fix_bill_scoop.html`
  - Out: `raw_material_scoop_fix_out_scoop.html`
  - Recipe (raw ingredients): `raw_material_scoop_fix_recipe_scoop.html`

**Do not** fix divergence by putting legacy per-wire names back into catalog loaders.

---

## Import and migration checklist

When changing v2 scoop behavior:

1. Update **`rmScoopBillIn.js`** first; mirror the same SQL in any standalone `.sql` reports that join wires.
2. Bump **`staticDataFetcher.js`** `CACHE_KEY` (browser static cache) after catalog shape changes.
3. If changing one-off import rules, edit **`populate_raw_materials_scoop_from_scoop_config_v1.sql`** — never set `scoop_item_name` from each legacy wire’s own `scoop_config.scoop_item_name` when that differs per core on the same pgNo.
4. Ensure **`raw_material_selected_scoop`** is set for each pg before expecting correct wires or Scoop v2 creates.
5. Recipe **processed** rows, dish-out scoops, and `scoopsForDishName()` use **`dishes_scoop`** when populated (see [`DISHES_SCOOP_V2.md`](DISHES_SCOOP_V2.md)). Gap page: `dish_scoop_fix_recipe_scoop.html`.

---

## Anti-patterns (avoid)

- Building Bill In/Out catalog wires from **`rms.scoop_item_name` only** while rows on the same pg still carry mixed legacy prefixes.
- Auto-`UPDATE raw_materials_scoop` on every selected-scoop UI save (tabs are driven by **fetch**, not stored row names).
- Re-importing v2 from `scoop_config` without joining **`raw_material_selected_scoop`** for `scoop_item_name`.
- Using **line itemname** alone as wire prefix in reports **instead of** selected scoop, unless explicitly adding a fallback for migration (document any exception here).

---

## Related UI

| Page | Purpose |
|------|---------|
| `raw_materials_scoop.html` | Edit cores, factors, lookups, versions |
| `rawMaterialScoopNames.html` | Set `raw_material_selected_scoop` per pg |
| `index.html` In/Out tabs | Pickers from `SCOOP_*_CATALOG` (v2) |
| `index.html` Recipe Maker **ingredients** | `RECIPE_SCOOP_CATALOG` (v2 via `loadRmScoopRecipeCatalog`) |
| `index.html` Recipe **processed / dish out** | Still `scoop_config` via `SCOOP_CONFIG_BY_DISH_NAME`, `ScoopDishLoader` — **not** v2 |
| `rmc_bill_review.html` | Purchase lines vs RMC; same wire math as save |