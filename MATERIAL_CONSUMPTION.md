# Material consumption

For one date window (start date → end date):

```text
consumed stock = initial stock + order_items − final stock
consumed value (₹) = consumed stock × rate per unit
```

`order_items` here means **purchases** (Inventory In bills), converted into the same unit as stock (gm, ml, or piece).

You do **not** subtract Inventory Out. Kitchen use, wastage, and sales are whatever disappeared from the equation.

Run from the **Others** tab → Material consumption, or in pgAdmin:

```sql
SELECT * FROM refresh_material_consumption_report(
    DATE '2026-12-06',
    DATE '2026-12-14'
);
```

Results are stored in `material_consumption_report` (one row per pgNo for that window). Running the same dates again replaces that window only.

## Initial stock and final stock

Store (`stock_baselines`) and kitchen (`kitchen_stock_baselines`) are **added** for the same pgNo.

For **initial** stock, look at the **start date**. For **final** stock, look at the **end date**.

For each place (store, then kitchen):

1. Prefer a count **on that exact date** (end date first for final; start date for initial).
2. If that pgNo has no count on that date, use the **latest count before** that date.
3. Add store qty + kitchen qty.

Qty used is the column that matches the material’s destination unit (`raw_materials_destination_unit`): gm, ml, or piece.

**Example (oil, dest unit = ml, window 6 Dec → 14 Dec)**

- 6 Dec store count: 8,000 ml. No kitchen row on 6 Dec; last kitchen count 30 Nov: 1,200 ml.  
  **Initial = 8,000 + 1,200 = 9,200 ml**
- 14 Dec store count: 5,000 ml. 14 Dec kitchen: 400 ml.  
  **Final = 5,000 + 400 = 5,400 ml**

If there is no 14 Dec store take, the report uses 6 Dec store 8,000 ml as the final store qty (latest before 14 Dec).

## Purchases (order_items)

Every Inventory In line whose bill date is **from start date through end date inclusive**.

Skip bills whose bill number is `recipe` or `initail` (those are not real purchases).

The bill stores **scoop qty** (e.g. 2 tins), not ml. Conversion:

```text
purchased qty (in dest unit) = line qty × scoop size
```

### Scoop join (plain English)

1. Take the purchase line (`order_items`): pgNo, qty, `scoop_id` if saved, otherwise the scoop name in `scoopin`.
2. Find the material’s dest unit (gm / ml / piece).
3. Look up **one** row in `raw_materials_scoop` for that pgNo:
   - If the line has `scoop_id`, use that scoop.
   - Else match `scoop_name` to `scoopin` (ignore case).
   - If several versions exist, take the **latest version**.
4. Scoop size:
   - dest gm → `qty_in_grams`, else `factor`
   - dest ml → `qty_in_ml`, else `factor`
   - dest piece → `qty_in_piece`, else `factor`

**Example:** dest unit ml. Two tins of oil; that scoop is 15,000 ml.

`2 × 15,000 = 30,000 ml purchased`

If the scoop cannot be matched, that line’s converted qty is null and it does **not** add to purchases.

## Putting the example together

```text
consumed stock = 9,200 + 30,000 − 5,400 = 33,800 ml
```

Rate: latest `raw_materials_cost` for that pgNo (per ml). If none, initial rate table (`rateperlitre / 1000` for ml).

```text
consumed value = 33,800 × rate_per_ml
```

## Totals

- **Do not add consumed qty across materials** (gm + ml + piece is meaningless).
- **Do add consumed value (₹)** — that is the total cost consumed for the window.

## What this report does not include

- Kitchen **processed** dish baselines
- Inventory Out rows (already in “consumed”)
- POS item report / dishes

## Tables

| Table | Role |
|--------|------|
| `stock_baselines` | Store count |
| `kitchen_stock_baselines` | Kitchen raw-material count |
| `orders` + `order_items` | Purchases |
| `raw_materials_scoop` | Scoop size for converting bill qty |
| `raw_materials_destination_unit` | gm / ml / piece |
| `raw_materials_cost` | Rate (else `initail_raw_materail_cost_billno_reciepe`) |
| `material_consumption_report` | Saved result for the date window |
