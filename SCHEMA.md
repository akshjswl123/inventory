# Database schema reference

For data flows, versioning, costing, and architecture, see [`DESIGN.md`](DESIGN.md).

DDL lives in [`01_schema.sql`](01_schema.sql) (PostgreSQL `public` schema).

---

## Guide for business users (main tables)

These are the tables and reports most people care about day to day. Names match what you see in the app/exports (e.g. **pgNo** = product code on bills and recipes).

| What you want | Where to look | In plain English |
|---------------|---------------|------------------|
| **What materials do we track?** | `raw_materials` | Master list of ingredients and supplies. Each row has a **product code (pgNo)** and **item name** (plus optional comments). |
| **What came in on vendor bills?** | `order_items` (with `orders` for bill header) | **Bill line items**: what was bought, how much, which scoop/unit, rate, and line total. One bill = one `orders` row + many `order_items`. *(Some older data may still be in `order_entries` as flat bill lines.)* |
| **How is each dish made?** | `recipe_entries` | **Recipe details**: dish, each ingredient, scoops, quantities in gm/ml/piece, etc. **Always use the latest `version`** for a dish (see `item_versions` below). |
| **How do scoops convert to gm, ml, or pieces?** | `scoop_config` | **Conversion rules** from purchase/issue scoops into **destination units** (gm, ml, or piece). **Always use the latest `version`**. |
| **What does each dish cost (ingredient by ingredient)?** | `dish_cost_staging` | **Full dish cost breakdown**: every recipe line, rates, and cost for that dish/material. **Always use the latest version** (tracked as `dish_cost_staging` in `item_versions`). |
| **Which version is “current”?** | `item_versions` | One row per thing that gets versioned (recipe, dish cost, scoop list, material rates). Tells you the **current version number** to use when reading `recipe_entries`, `scoop_config`, or `dish_cost_staging`. Higher number = newer save. |
| **How much stock do we have now?** | `current_stock_by_pgno_v2` (view) | **Stock on hand by pgNo**: ACTIVE `stock_baselines` + bill in/out after `baseline_date`, converted with `raw_materials_scoop` + `_in`/`_out` lookups. Inventory scoop is `_inventory`. Legacy `current_stock_by_pgno` (`scoop_config`) sunset later. |

**Rule of thumb:** Whenever a table has a `version` column, filter to the **latest version** (or match the number shown in `item_versions` for that dish or item type).

---

## Technical reference

**Housekeeping:** Most tables have `created_at` / `last_updated_at`. On `UPDATE`, `touch_last_updated_at` sets `last_updated_at`. These columns are not part of app CSV formats.

**Related objects:** Functions `touch_last_updated_at()`, `normalize_item_version_code()`, `bump_item_version()`.

---

## 1. Normalized inventory (in / out)

| Table | Description |
|--------|-------------|
| `orders` | Parent purchase bill header. One row per vendor bill: vendor, date, bill number, customer, bill total, comments. Used with `order_items` as the normalized alternative to flat `order_entries`. |
| `order_items` | Child lines for purchase bills. Links to `orders`; item name, catalog `pgno`, inbound scoop (`scoopin`), qty, rate, line total, comments. Feeds stock-in logic (with `order_entries` in `current_stock_by_pgno_v2`). |
| `inventory_out` | Parent issuance / stock-out header. Category, date, time, issued-to, common tag, total qty—groups multiple outbound lines. |
| `inventory_out_items` | Child lines for stock-out. Links to `inventory_out`; item, `pgno`, outbound scoop (`scoop_out`), qty, comments. Feeds stock-out logic (with `order_out`). |

---

## 2. Flat schema (CSV / app rows)

| Table | Description |
|--------|-------------|
| `order_entries` | Flat purchase / stock-in rows (one row per bill line). Vendor, date, billno, item, pgno, scoopin, qty, rate, totals. Unique on `(vendor, dt, billno, itemname, pgno)`. |
| `order_out` | Flat stock-out rows. Category, date/time, item, pgNo, scoop_out, qty. Unique on item + pgNo + scoop + date + time. |
| `recipe_entries` | Recipe Maker CSV rows. Dish name/code, ingredient, pgNo, recipe scoop, qty and gm/ml/piece amounts, “usable in other dish” fields, version. |
| `raw_materials` | Raw material catalog: pgNo, item name, comments. |
| `raw_material_selected_scoop` | Canonical **wire prefix** per pgNo or dish code (PK `pg_no_or_dishcode`). Drives Bill In/Out v2 wires at fetch time. See [`RAW_MATERIALS_SCOOP_V2.md`](RAW_MATERIALS_SCOOP_V2.md). |
| `raw_materials_destination_unit` | One stock/cost unit per pgNo (from `scoop-ScoopConfig.csv`): destination unit (gm/ml/piece), purchase unit, scoop factor, conversion chain. |
| `raw_materials_default_scoop` | Per pgNo: highest-factor active `scoop_config` scoop whose destination unit matches `raw_materials_destination_unit` (packaging/division default). |
| `raw_materials_storage` | Physical rack/storage per pgNo (Rack column from scoop config CSV). |
| `raw_materials_direct_sale` | pgNo membership: materials sold direct (e.g. 96, 97, 98A–98E), not kitchen/recipe stock-out. PK `pg_no`. |
| `stock_baselines` | Physical stock verification per pgNo: baseline_date, verified gm/ml/piece, system calc at save, ACTIVE/RETIRED. One ACTIVE per pgNo. |
| `kitchen_stock_baselines` | Kitchen/restaurant physical count per pgNo (verified gm/ml/piece only, no system override columns). One ACTIVE per pgNo. **Not** used by store current-stock views (future restaurant-level stock). UI: `kitchen_stock_baselines.html`. |
| `raw_materials_cost` | Computed material rates from purchases + scoop_config: per gm/ml/piece rates, item name aliases, bill reference, version. One snapshot per `(pgNo, version)`. |
| `scoop_config` | Legacy scoop tab. **Sunset later.** Live stock conversion is `raw_materials_scoop` + lookups (`current_stock_by_pgno_v2`). |
| `raw_materials_scoop` | **(v2)** Scoop master; `scoop_name` = core key only (`sachet`, `bag`, …). **UNIQUE** (`scoop_item_id`, `scoop_name`, `version`). `scoop_item_id` **FK** → RDU. |
| `raw_materials_in` | **(v2)** Lookup: `pg_no` + `scoop_id` + `suffix` (`_in`, `_out`, `_reciepe`, `_inventory` only). Wire = `selected_scoop_name` \|\| `'_'` \|\| `scoop_name` \|\| `suffix`. |
| `raw_materials_out` | **(v2)** Lookup: `pg_no` + `scoop_id` + optional `suffix` — scoops for Inventory Out. |
| `raw_materials_reciepe` | **(v2)** Lookup: `pg_no` + `scoop_id` + optional `suffix` — scoops for Recipe Maker. |
| `raw_materials_inventory` | **(v2)** Lookup: `pg_no` + `scoop_id` + optional `suffix` — scoops for inventory/stock UI context. |
| UI | `raw_materials_scoop.html` — edit v2 scoops, lookups, versioning (`status` active/inactive). |

**v2 scoop contract (wires, pickers, import, gaps):** [`RAW_MATERIALS_SCOOP_V2.md`](RAW_MATERIALS_SCOOP_V2.md)

---

## 3. Static reference / catalog

| Table | Description |
|--------|-------------|
| `vendors` | Vendor lookup with unique `vendor_name`. |
| `categories` | Inventory-out category lookup (unique names)—not the same as menu categories. |
| `dishes` | Dish master: unique dish name and dish code. |
| `dishes_default_scoop_destination_unit` | **(v2)** One row per `dish_code`: dest unit **gm**, `selected_scoop_name` = current `dishes.dish_name`. |
| `dishes_scoop` | **(v2)** Dish scoop master; `scoop_item_id` = dish code; `scoop_name` = core key. UNIQUE (`scoop_item_id`, `scoop_name`, `version`). |
| `dishes_out` / `dishes_reciepe` / `dishes_inventory` | **(v2)** Lookups: dish_code + scoop_id + suffix. No `dishes_in`. See [`DISHES_SCOOP_V2.md`](DISHES_SCOOP_V2.md). |
| `dish_cost_lines` | **(v2)** Line-level dish cost from Recipe Maker / Query calculate, using `raw_materials_scoop` + `dishes_scoop`. Same columns as `dish_cost_staging` plus `scoop_source` / `scoop_id` / `scoop_core`. |
| `menu_categories` | Menu grouping for customer menu (id, name, display order)—distinct from `categories` used for `inventory_out`. |
| `dish_menu_category` | Many-to-many: which dishes appear in which menu categories, with sort order; FKs to `dishes` and `menu_categories`. |
| `dinein_menu` | Dine-in / in-restaurant menu prices: dish code/name, PetPooja id, online display name, price, versioned rows. |
| `zomato_menu` | Zomato aggregator menu prices (dish code/name, PetPooja id, price, version). |
| `swiggy_menu` | Swiggy aggregator menu prices (same shape as `zomato_menu`). |
| `petpooja_menu` | PetPooja POS menu export (wide row per `item_id`): categories, prices/availability by channel. Import via `scripts/petpooja_menu_import.sh`. |
| `dish_cost_staging` | CSV import staging for dish cost export—mostly text columns before load/transform (see `useful.sql`). |
| `dish_cost` | Published dish cost breakdown from staging: recipe lines, rates, line/dish costs, incomplete flag, etc. One row per `dish_code` (unique). |
| `item_report_staging` | POS CSV lines as imported (no unique dish key). Replaced per `report_date` on re-upload. |
| `item_report_lines` | Summed POS lines: unique per invoice/date/item/area; qty and money are `SUM` of staging for those dates. |
| `item_versions` | Version counter per logical item: one row per `(item_code, item_type)`. Types: `dishes` (recipe), `dish_cost_staging` (published cost), `raw_materials_cost`, `scoop_config`. Bumped via `bump_item_version()`. |
| `material_consumption_report` | Consumption window: initial + purchases − final per pgNo. Refresh via `refresh_material_consumption_report(start, end)`. |

**Total: 42 tables** (includes raw-material scoop v2 and dishes scoop v2)

---

## Views

| View | Description |
|------|-------------|
| `current_stock_by_pgno_v2` | Live runtime stock: ACTIVE `stock_baselines` + bill-in/out after `baseline_date` via `raw_materials_scoop` + in/out lookups; extra inventory scoop columns. `scripts/56_current_stock_by_pgno_v2.sql`. |
| `current_stock_by_pgno` | **Legacy** (`scoop_config`). Sunset later. `scripts/32_current_stock_by_pgno.sql`. |
| `v_menu_categories_and_dishes` | Menu categories with dishes and sort orders. |
| `v_dishes_with_menu_categories` | Dishes with aggregated menu category ids/names. |
| `v_dish_recipe_and_cost_versions` | Per dish code: recipe vs dish-cost version from `item_versions`. |