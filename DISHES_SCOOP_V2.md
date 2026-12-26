# Dishes scoop v2 — behavior contract

Companion to [`SCHEMA.md`](SCHEMA.md), [`scripts/52_dishes_scoop.sql`](scripts/52_dishes_scoop.sql), and [`RAW_MATERIALS_SCOOP_V2.md`](RAW_MATERIALS_SCOOP_V2.md).

Replaces **`scoop_config` for dishes** in Recipe Maker processed / dish-out pickers. Legacy `scoop_config` rows remain until costing and other SQL are cut over.

---

## Tables

| Object | Role |
|--------|------|
| `dishes_default_scoop_destination_unit` | One row per **dish_code**. `selected_scoop_name` = current **`dishes.dish_name`**. `destination_unit` is the dish’s stock/cost unit (**gm** for most food, **piece** for e.g. water, **ml** if used). Default core `scoop_name` = `gm` only when dest is gm. |
| `dishes_scoop` | Master row per **(dish_code `scoop_item_id`, core `scoop_name`, version)**. Allowed cores: **dest unit** (`gm` / `ml` / `piece`, factor 1) and **`1_portion`**. Extra cores (imported `ml`/`piece`/`portion` reciepe, etc.) are deleted. |
| `dishes_reciepe` / `dishes_out` / `dishes_inventory` | Lookups: which `scoop_id` applies for that UI, plus **suffix stored on the lookup row**. No `dishes_in`. |

FK: `dishes_scoop.scoop_item_id` → `dishes_default_scoop_destination_unit.dish_code` → `dishes.dish_code`.

A trigger on `dishes` keeps `selected_scoop_name` (and `dishes_scoop.scoop_item_name`) aligned when dish name/code changes.

---

## Wire string

```text
LOWER(TRIM(selected_scoop_name))
  || '_' || LOWER(TRIM(core scoop_name))
  || COALESCE(lookup.suffix, default for context)
```

Examples (dish name `ALOO GOBI MATAR`, dest core `gm` with reciepe+out lookups, `1_portion` same):

- Recipe: `aloo gobi matar_gm_reciepe`, `aloo gobi matar_1_portion_reciepe`
- Dish out: `aloo gobi matar_gm_out`, `aloo gobi matar_1_portion_out`

Implementation: [`dishScoop.js`](dishScoop.js)

---

## `1_portion` (per dish — not a global factor)

Core `1_portion` means **one serving** of that dish. How much dest unit that is **varies by dish** and lives on that dish’s `dishes_scoop` row (`scoop_name = 1_portion`):

| Example | Dest | `1_portion` equals |
|---------|------|---------------------|
| CHILLY PANEER | gm | **250 gm** → `qty_in_grams = 250` |
| VEG BIRYANI | gm | **300 gm** → `qty_in_grams = 300` |
| water | piece | **1 piece** → `qty_in_piece = 1` |

Rules:

- Put the amount in **the column that matches dest** (`qty_in_grams` / `qty_in_ml` / `qty_in_piece`). Do not assume 1 portion = 1 gm or 1 piece for every dish.
- **Temporary default (now):** `factor = 250` and `qty_in_grams = 250` → **250 gm = 1 portion**, noted on `dishes_scoop.comments`. Recipe Maker qty `0.5` × 250 gm = **125 gm** until that dish is updated (e.g. veg biryani should become 300 gm; water 1 piece).
- Put the amount in **the column that matches dest** (`qty_in_grams` / `qty_in_ml` / `qty_in_piece`).
- `1_portion` is a normal `dishes_scoop` core. Suffixes live on `dishes_reciepe` / `dishes_out` (`_reciepe`, `_out`). No empty-suffix special case.

---

## Switching destination unit

On [`dishes_scoop.html`](dishes_scoop.html): pick dest (`gm` / `ml` / `piece`) and **Apply dest**.

- Updates `destination_unit` on `dishes_default_scoop_destination_unit` only. **Does not delete** other scoop cores.
- Ensures dest core exists with **reciepe + out** lookup rows.

Do **not** seed ml and piece scoops for every dish. Default dest is **gm**.

---

## Populate

```bash
docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 -f scripts/52_dishes_scoop.sql
docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
  -f scripts/oneoff/populate_dishes_scoop_from_scoop_config_v1.sql
```

Import reads latest `scoop_config` wires whose `scoop_item_id` or item name matches a dish; cores via `scoop_wire_core_key(selected dish name, wire)`. Dishes with no import get `gm` + `1_portion`.

---

## Gap page

| Page | SQL |
|------|-----|
| `dish_scoop_fix_recipe_scoop.html` | `scripts/useful_queries/recipe_entries_v2_dish_scoop_gaps.sql` |

Same page, two sections: processed ingredients / standard dish-out, and **Usable in other dish** (`usable_processed_scoop` vs `dishes_out`). **Fix recipe** → Recipe Maker. Raw-material ingredient gaps stay on `raw_material_scoop_fix_recipe_scoop.html`.

Old recipe wires that still use a previous dish name as prefix will flag `cannot_parse_core_key` / `no_active_v2_scoop_for_core` until re-saved with the current name.

---

## App cutover (this iteration)

| Surface | Source |
|---------|--------|
| `dishes_scoop.html` | Configure cores, factor / qty, dest unit, lookups (same idea as `raw_materials_scoop.html`) |
| Recipe Maker processed ingredients | `dishes_scoop` + `dishes_reciepe` only |
| Recipe Maker dish-out / usable processed | `dishes_scoop` + `dishes_out` only |
| Recipe Maker raw ingredients | still `raw_materials_scoop` + `raw_materials_reciepe` |
| Recipe Maker / Query **Calculate cost** | `dish_cost_cases.sql` → `dish_cost_lines` (and staging) via `raw_materials_scoop` + `dishes_scoop` lookups |
| Dish cost published row / `current_stock` | `dish_cost` still from staging totals; stock still `scoop_config` until a later pass |
