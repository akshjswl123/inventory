# Inventory system — design reference

Companion to [`SCHEMA.md`](SCHEMA.md) (table/column inventory). This document explains **how the pieces fit together** for operations and engineering: data flow, versioning, costing, and deployment shape.

**Status:** Living doc (discussion captured Dec 2026). Logical relationships only — **no database FK constraints** are planned for now.

---

## Layman summary (one page)

1. **Product catalog** — We track purchased ingredients by **pgNo** (product code). The same pgNo can appear under different names on bills. Dishes we sell or prepare are tracked by **dish code** in the **dishes** table (not duplicated in raw materials).
2. **Units (scoops)** — Bills, stock-out, and recipes use named scoops (kg, bag, recipe gm scoop, etc.). Each scoop converts to **one** small unit for that item: **grams**, **ml**, or **pieces**. Obsolete scoops are marked **unused** while we move to a single active unit per item.
3. **Bills in** — Vendor purchases are saved and **increase** stock (after conversion). Saving a bill also refreshes **purchase rates** used for costing (`raw_materials_cost`).
4. **Stock out** — Kitchen/issue entries **decrease** stock the same way.
5. **Current stock** — Reported per pgNo (gm/ml/piece). Can start from a **physical count baseline** plus movements after that date (see [Stock and baselines](#stock-and-baselines)).
6. **Recipes** — Each dish lists ingredients (raw materials or **other dishes** we already make as semi-finished items). **Save to DB** stores the recipe.
7. **Food cost** — **Calculate cost** walks the recipe (including sub-dishes) and builds a detailed breakdown in **staging**. **Official / report numbers** are updated only when someone deliberately publishes to **`dish_cost`** (manual on purpose, to avoid mistaken rollouts). Some report gaps were filled with **one-off SQL patches** (see technical footnotes).
8. **App** — Browser UI talks to a **Node (Express)** server, which reads and writes **PostgreSQL**.

---

## POC database facts (verified)

These counts and paths reflect the current **`poc_db`** environment used for development.

| Topic | POC reality |
|--------|-------------|
| Inventory In writes | `orders` + `order_items` only (`order_entries` empty) |
| Inventory Out writes | `inventory_out` + `inventory_out_items` only (`order_out` empty) |
| `raw_materials` | Multiple `itemname` rows per `pgNo` (aliases on bills) |
| `dishes` | 1:1 `dish_code` ↔ `dish_name` today (unlike raw materials) |
| `dish_cost_staging` | Full line-level cost walk per dish |
| `dish_cost` | One **`dish_total`** row per `dish_code` (manual / deliberate publish) |
| Processed ingredients | Recipe lines where `"pgNo"` = another `dishes.dish_code` (~238 lines); **not** stored in `raw_materials` |

Stock and cost **read** paths may still union legacy flat tables (`order_entries`, `order_out`) where old data exists; the UI does not write to those tables in POC.

---

## Design decisions (agreed)

| # | Decision |
|---|----------|
| 1 | **Inventory In/Out:** normalized tables are the active write path (`orders`/`order_items`, `inventory_out`/`inventory_out_items`). |
| 2 | **`dishes`:** today one name per code in POC; document logical model separately from alias-heavy `raw_materials`. |
| 3 | **`dish_cost`:** populated **manually / deliberately** so staging experiments do not accidentally change official report cost. |
| 4 | **Processed / semi-finished items:** live in **`dishes` only**; referenced from recipes via `"pgNo"` = child `dish_code`. |
| 5 | **ER diagram:** logical keys only; **do not add FK constraints** for now. |
| 6 | **Bill In / Out scoop pickers (v2):** wire prefix from `raw_material_selected_scoop`, not legacy per-core `scoop_item_name` on fetch. Full rules: [`RAW_MATERIALS_SCOOP_V2.md`](RAW_MATERIALS_SCOOP_V2.md). |

---

## Section 1 — Catalog

### `raw_materials`

| Column / idea | Meaning |
|---------------|---------|
| `"pgNo"` | Stable product code for purchasing, stock, and recipe lines |
| `itemname` | Display / vendor spelling; **not** unique |
| Aliases | **Many rows may share one `pgNo`** with different names |

### `dishes`

| Column / idea | Meaning |
|---------------|---------|
| `dish_code` | Stable identifier (menu / recipe SKU) |
| `dish_name` | Human name; unique per code in current data |
| Scope | All sellable and **processed** items used inside other recipes |

**Layman:** pgNo = what we **buy**; dish code = what we **make or sell**. Sub-recipes (e.g. prepared dough) are dishes, not raw material catalog rows.

---

## Section 2 — Units: `scoop_config` and v2 scoops

**Bill In / Inventory Out (when `raw_materials_scoop` exists)** use v2 lookups and **`raw_material_selected_scoop`** for wire names. Other-tab stock uses **`current_stock_by_pgno_v2`** (`_in` / `_out` / `_inventory`). Legacy `scoop_config` view `current_stock_by_pgno` is **sunset later**. **Contract:** [`RAW_MATERIALS_SCOOP_V2.md`](RAW_MATERIALS_SCOOP_V2.md).

### Legacy: `scoop_config`

Scoop rows define how a named scoop converts into a **destination unit** (`gm`, `ml`, or `piece`).

| Field | Role |
|-------|------|
| `scoop_item_name` | Matches catalog name (`raw_materials.itemname` or dish name) |
| `scoop_item_id` | `pgNo` **or** `dish_code` |
| `scoop_name` | Key used on bills, stock-out, and recipe lines |
| `destination_unit` | Smallest usable unit for that item family |
| `factor` | Multiplier to destination unit (e.g. `aata_kg` → 1000 when dest = `gm`) |
| `qty_in_grams` / `qty_in_ml` / `qty_in_piece` | Alternative explicit qty; equivalent to `factor` when populated consistently |
| `unused` | If true, scoop is **ignored** in Inventory In, Out, Recipe Maker, and purchase-rate logic |
| `version` | Historied saves; use latest per `item_versions` |

**Goal:** one **active** destination unit per item; `unused` supports migration off duplicate/legacy scoops.

Scoop rules apply to **dishes** as well as raw materials (e.g. recipe scoops, portion scoops).

### TODO — `_1_portion` and bad `destination_unit` (deferred)

| Item | Status |
|------|--------|
| Dish portion scoops named like `*_1_portion` with missing or incorrect `destination_unit` | **Deferred** — fix via **adhoc SQL** (or small one-off scripts), not automatic migrations |
| Document exact remediation per dish/scoop | **Not done** — track when dumps or older `scoop_config` versions are restored |
| POC latest scoop version | No `*_1_portion*` rows and no empty `destination_unit` on max version at time of check; **older backups may still differ** |

When writing remediation SQL, follow patterns in existing scoop dedupe / cleanup scripts under `scripts/` and bump `item_versions` for `scoop_config` where appropriate.

**Related helper tables** (technical): `raw_materials_destination_unit`, `raw_materials_default_scoop`, `raw_material_selected_scoop`, `raw_materials_storage`.

---

## Section 3 — Versioning: `item_versions`

One row per `(item_code, item_type)` with integer **`version`**. Higher version = newer save.

| `item_type` | What it versions |
|-------------|------------------|
| `dishes` | `recipe_entries` for that dish code |
| `scoop_config` | Scoop rows (keyed by scoop name in `item_code`) |
| `raw_materials_cost` | Material rate snapshots |
| `dish_cost_staging` | Line-level calculated dish cost for that dish code |

**Rule:** For any versioned table, reports and costing must filter to the **current** version (from `item_versions` or documented max-version rules in SQL/JS).

| UI / action (typical) | Persists | Bumps `item_type` |
|----------------------|----------|-------------------|
| Inventory In — Save to DB | `orders`, `order_items`, `raw_materials_cost` | `raw_materials_cost` (per pgNo affected) |
| Scoop tab — Save to DB | `scoop_config` | `scoop_config` |
| Recipe Maker — Save to DB | `recipe_entries` | `dishes` |
| Recipe cost — Calculate / staging publish | `dish_cost_staging` | `dish_cost_staging` |
| Official dish total — manual | `dish_cost` (`row_kind = dish_total`) | *(not versioned table; one row per dish_code)* |

---

## Section 4 — Inventory In and `raw_materials_cost`

### Write path (POC)

`saveOrder` → parent row in **`orders`**, lines in **`order_items`**. On success, purchase rates are upserted into **`raw_materials_cost`** for pgNos on that bill (using active scoop config and latest purchase line per unit family — see `scripts/useful_queries/README.md`).

### Stock effect

All inbound scoops for a pgNo convert to gm/ml/piece and **add** to **`current_stock_by_pgno`**.

**Example:** Bill 1 — aata 1 kg; Bill 2 — aata 10 gm → **1010 gm** on hand (same pgNo, dest `gm`).

### `raw_materials_cost`

| Column | Populated when dest unit is |
|--------|----------------------------|
| `ratepergram` | `gm` |
| `rateperml` | `ml` |
| `rateperpiece` | `piece` |

`based_on_billno` ties the rate to the purchase bill used. Version column aligns with `item_versions` (`raw_materials_cost`).

Legacy **`order_entries`** is not written by the current UI; views may still read it if present.

---

## Section 5 — Inventory Out

### Write path (POC)

`saveInventoryOut` → **`inventory_out`** header + **`inventory_out_items`** lines.

Stock decreases with the same scoop → destination conversion as In.

**Example:** Current 2000 gm; out 1 kg then 10 gm → **990 gm** remaining.

Categories for grouping issues live in **`categories`** (distinct from menu **`menu_categories`**).

Legacy **`order_out`** — read-only union for stock if legacy data exists.

---

## Section 6 — Stock and baselines

### `current_stock_by_pgno_v2` (live view)

- Per **`pgNo`**: same qty columns as the legacy view, plus inventory scoop wire/factor.
- ACTIVE **`stock_baselines`**: start from verified qty on **`baseline_date`**, then in/out **after** that date via **`raw_materials_in` / `_out`**.
- Baseline packaging / default scoop: **`raw_materials_inventory`** (`_inventory`).
- DDL: `scripts/56_current_stock_by_pgno_v2.sql`.

### `current_stock_by_pgno` (legacy — sunset later)

Same baseline + movement window, conversion via **`scoop_config`**. `scripts/32_current_stock_by_pgno.sql`. Do not DROP until v2 is trusted.

### `kitchen_stock_baselines`

Separate physical-count workflow for restaurant/kitchen; **not** fed into store current-stock views today.

DDL: `scripts/38_stock_baselines.sql`, live qty `scripts/56_current_stock_by_pgno_v2.sql`.

---

## Section 7 — Recipe Maker: `recipe_entries`

| Field | Source |
|-------|--------|
| `dishname`, `dishcode` | `dishes` |
| `reciepeitemname`, `"pgNo"` | `raw_materials` **or** child **`dishes.dish_code`** (processed) |
| `receipescoop`, `qty`, `"inGm"` / `"inML"` / `"inPiece"` | Line quantities |
| `is_usable_in_other_dish`, `usable_processed_scoop`, `qty_of_scoops` | Reusable semi-finished output |

**Save to DB** writes `recipe_entries` and bumps recipe version; it does **not** by itself set official report totals in `dish_cost`.

**Calculate cost** (Recipe / dish cost UI) uses **`dishCostWalk.js`**: reads latest recipe, `raw_materials_cost`, scoop config, recursively expands processed dishes, writes line-level rows to **`dish_cost_staging`**.

Non-ingredient rows (`totalingredientsqty`, `totalprocessedqty`, `dish_out`, etc.) are structural/summary lines — exclude from layman ingredient lists; document in recipe CSV conventions.

---

## Section 8 — Staging vs official cost

| Store | Purpose | Typical population |
|-------|---------|-------------------|
| **`dish_cost_staging`** | Full breakdown: every material and sub-dish line, rates, line costs, incomplete flags | Calculate / batch cost jobs |
| **`dish_cost`** | **Official** dish-level total (`dish_cost` column, `row_kind = dish_total`) | **Manual** insert/update only (one row per `dish_code`) |

**Why manual `dish_cost`:** avoid pushing experimental staging numbers into profitability / POS reports by mistake.

**Exceptions:** Some `dish_cost` rows exist without matching staging (adhoc totals). Item-report gap fills are documented in [`data/ITEM_REPORT_DISH_COST_PATCHES_41_45_REFERENCE.md`](data/ITEM_REPORT_DISH_COST_PATCHES_41_45_REFERENCE.md). Those are **controlled one-offs**, not the main recipe pipeline.

**Item report:** POS lines in **`item_report_lines`** joined to published / patched costs for sales vs food cost analysis.

---

## Logical entity relationship (no FKs)

```mermaid
erDiagram
    raw_materials {
        text pgNo
        text itemname
    }
    dishes {
        text dish_code
        text dish_name
    }
    scoop_config {
        text scoop_item_id
        text scoop_name
        text destination_unit
        boolean unused
        int version
    }
    orders {
        bigint id
        date dt
        text billno
    }
    order_items {
        bigint order_id
        text pgno
        text scoopin
    }
    inventory_out {
        bigint id
        date dt
    }
    inventory_out_items {
        bigint inventory_out_id
        text pgno
        text scoop_out
    }
    recipe_entries {
        text dishcode
        text pgNo
        text receipescoop
        int version
    }
    raw_materials_cost {
        text pgNo
        numeric ratepergram
        int version
    }
    dish_cost_staging {
        text dish_code
        text pgNo_or_dishCode
        numeric line_cost
        int version
    }
    dish_cost {
        text dish_code
        numeric dish_cost
    }
    item_versions {
        text item_code
        text item_type
        int version
    }
    stock_baselines {
        text pgNo
        date baseline_date
        text status
    }

    orders ||--o{ order_items : contains
    inventory_out ||--o{ inventory_out_items : contains
    raw_materials }o--o{ scoop_config : "pgNo = scoop_item_id"
    dishes }o--o{ scoop_config : "dish_code = scoop_item_id"
    dishes ||--o{ recipe_entries : dishcode
    raw_materials }o--o{ recipe_entries : "pgNo"
    dishes }o--o{ recipe_entries : "pgNo = dish_code processed"
    order_items }o..o{ raw_materials_cost : "pgno rates from bill"
    recipe_entries }o..o{ dish_cost_staging : "cost walk"
    dish_cost_staging }o..o{ dish_cost : "manual publish total"
    item_versions }o..o{ recipe_entries : versions dishes
    item_versions }o..o{ scoop_config : versions scoop
    stock_baselines }o..o{ raw_materials : pgNo
```

Joins are **logical** (text keys). Dashed flows indicate compute/publish paths, not enforced referential integrity.

---

## Architecture

```mermaid
flowchart LR
    subgraph client [Browser]
        UI[Tab UI HTML/JS]
    end
    subgraph app [Node server]
        SRV[server.js]
        DBQ[dbqueries.js]
        DCW[dishCostWalk.js]
    end
    subgraph data [PostgreSQL]
        TBL[(Tables)]
        VW[(Views e.g. current_stock_by_pgno_v2)]
    end
    UI -->|HTTP /api| SRV
    SRV --> DBQ
    SRV --> DCW
    DBQ --> TBL
    DBQ --> VW
    DCW --> TBL
```

| Layer | Responsibility |
|-------|----------------|
| Tab UI | Inventory In/Out, Scoop, Recipe Maker, Query, stock baselines, item report, menus |
| `server.js` | Express routes, uploads, orchestration |
| `dbqueries.js` | CRUD, bills, inventory out, recipe save, RMC upsert, item report, static data |
| `dishCostWalk.js` | Recursive recipe cost → `dish_cost_staging` |
| SQL scripts | Schema migrations, views, seeds, adhoc patches (`scripts/*.sql`) |

**Deploy (POC):** Docker services `poc_db`, `poc_app`; env via `PGHOST` / `PGDATABASE` (see `dbqueries.js` defaults).

---

## Related docs

| File | Content |
|------|---------|
| [`SCHEMA.md`](SCHEMA.md) | Table and view catalog |
| [`01_schema.sql`](01_schema.sql) | DDL source of truth |
| [`scripts/useful_queries/README.md`](scripts/useful_queries/README.md) | RMC and stock calculation detail |
| [`scripts/useful_queries/versioning_runbook.md`](scripts/useful_queries/versioning_runbook.md) | Version migration steps |
| [`data/raw_material_estimation_guide.md`](data/raw_material_estimation_guide.md) | Recursive material estimation |
| [`data/ITEM_REPORT_DISH_COST_PATCHES_41_45_REFERENCE.md`](data/ITEM_REPORT_DISH_COST_PATCHES_41_45_REFERENCE.md) | Item report cost one-offs |

---

## Open / deferred items

| Item | Notes |
|------|--------|
| `_1_portion` / invalid `destination_unit` | Adhoc SQL remediation — **deferred** (see [Section 2 TODO](#todo--_1_portion-and-bad-destination_unit-deferred)) |
| Consolidate legacy flat In/Out tables | Read paths only until legacy data retired |
| Auto-publish `dish_cost` from staging | **Out of scope** — deliberate manual publish |
| Database FK constraints | **Out of scope** for now |