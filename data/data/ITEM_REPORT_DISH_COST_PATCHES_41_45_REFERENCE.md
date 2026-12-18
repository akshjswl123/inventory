# Item report dish cost patches (scripts 41–45)

**Purpose:** Reference for shareholders and operations on how missing or zero **food cost (₹)** values were filled for the **item profitability report** (sales vs recipe cost), including the week **16–22 Nov 2026** gap cleanup.

**Important:** These are **controlled one-off database updates** (not automatic migrations). They make the item report complete when POS menu names, combo SKUs, half portions, or aggregator channels do not map cleanly to published recipe costs. **Official recipe costing** still lives in recipe walk / `dish_cost_staging`; publishing from Recipe Cost can replace these numbers unless rules are merged into staging.

**Source scripts (repo):**

| # | File | Role |
|---|------|------|
| 41 | `scripts/41_dish_full_variants_dish_cost_400gm.sql` | Full (-F) portion: cost per gram from staging × **400 g** |
| 42 | `scripts/42_dish_cost_combo_D9002_chole_kulche_tawa_pulao_raita.sql` | Combo **sum of components** |
| 43 | `scripts/43_item_report_derived_dish_cost_apply.sql` | Derived meals, proxies, one fixed papad cost |
| 44 | `scripts/44_item_report_combo_pos_aliases.sql` | POS combos and name aliases |
| 45 | `scripts/45_item_report_zero_dishcost_proxy_patch.sql` | Remaining zero-cost lines + menu name fixes |

**Machine-readable export:** `data/dish_cost_patches_scripts_41_45_shareholder.csv`  
**Technical export (SQL-style comments):** `data/dish_cost_patches_scripts_41_45.csv`

---

## How costs are assigned (methods)

| Method | Meaning | Shareholder note |
|--------|---------|------------------|
| **Recipe × 400 g** | Base dish recipe cost ÷ total grams in recipe × 400 g full portion | Same ingredient rates as kitchen recipe; scaled to “full” size |
| **Component sum** | Combo = add published costs of each part | Transparent bundle math |
| **Derived formula** | Built from 2+ dishes/weights (e.g. rice bowl = curry portion + rice portion) | Documented in script header |
| **Same as similar dish** | Copy cost from closest menu item (e.g. Gobi Manchurian = Veg Manchurian) | Conservative proxy until dedicated recipe is published |
| **Half portion** | 50% of full dish cost | Half dal / half rice SKUs |
| **Manual placeholder** | Fixed ₹ (packaging, water, energy drink, papad) | Low rupee items; updated when purchase data available |
| **POS name alias** | Link POS spelling to existing dish code; cost unchanged | Fixes “missing dish code” only |

Amounts shown below are **reference values at patch time** (Nov 2026). Live DB may differ slightly if component costs changed before re-run.

---

## Script 41 — Full (-F) variants (400 g)

Cost = (staging recipe total ÷ recipe grams) × 400.

| Code | Item | Ref. cost (₹) | Basis |
|------|------|---------------|--------|
| D025-F | Chilly Garlic Noodles (Full) | 42.66 | D025 @ 285 g → ₹/g × 400 |
| D027-F | Hakka Noodles (Full) | 44.31 | D027 @ 315 g |
| D031-F | Manchurian Noodles (Full) | 76.04 | D031 @ 215 g |
| D034-F | Veg Fried Rice (Full) | 36.10 | D034 @ 415 g |
| D035-F | Schezwan Fried Rice (Full) | 38.54 | D035 @ 355 g |
| D036-F | Paneer Fried Rice (Full) | 44.17 | D036 @ 355 g |
| D037-F | Manchurian Fried Rice (Full) | 63.18 | D037 @ 355 g |

---

## Script 42 — Combo

| Code | Item | Ref. cost (₹) | Basis |
|------|------|---------------|--------|
| D9002 | Chole Kulche + Tawa Pulao + Raita | 73.68 | D001 + D095 + D085 (7.77 + 30.05 + 35.85) |

---

## Script 43 — Derived / proxy (item report)

| Code | Item | Ref. cost (₹) | Basis |
|------|------|---------------|--------|
| D108 | Fast Track Mini Meal | 46.92 | Naan + paratha + 100 g portions of veg, dal, rice |
| D078 | Garlic Butter Naan | 6.81 | Butter naan + 5 g butter @ recipe rate |
| D133 | Kit Kat Shake | 87.11 | Same as Kitkat shake recipe (D191) |
| D028 | Paneer Noodles | 36.50 | Hakka noodles + 5 g paneer @ recipe rate |
| D168 | Paneer Punjabi Rice Bowl | 48.99 | Scaled curry (D045) + rice (D091) for bowl weights |
| D9023 | Paneer Kofta | 51.15 | Proxy: Veg Kofta (D054) |
| D065 | Roasted Papad | 8.00 | Fixed manual (not from recipe walk) |
| D055 | Mushroom Masala | 57.53 | Same as Kadhai Paneer (D040) for report |
| D9021 | Paneer Cheese Masala | 57.53 | Same as D040 |
| D9019 | Palak Paneer | 32.47 | Same as Lehsuni Paneer (D046) — follows D046 at apply |
| D9007 | Corn Palak | 32.47 | Same as D046 |

---

## Script 44 — Combos & POS names

| Code | Item | Ref. cost (₹) | Basis |
|------|------|---------------|--------|
| D9034 | Chilly Paneer + Veg Fried Rice | 80.15 | D013 + D034 |
| D016 | Gobi Manchurian | 71.38 | Same as Veg Manchurian (D011) |
| D9035 | Paneer Crispy | 140.38 | Crispy veg (D010) + 200 g paneer @ recipe rate |

---

## Script 45 — Proxies, halves, manual, menu aliases

### New / adjusted costs

| Code | Item | Ref. cost (₹) | Basis |
|------|------|---------------|--------|
| D116 | Mexican Loaded Cheese Nachos | 47.70 | Proxy: Cheese Fries (D113) |
| D9022 | Paneer Do Pyaza | 57.53 | Proxy: Kadhai Paneer (D040) |
| D9001 | Chola Mashal Salad | 45.00 | Proxy: Green salad (D081) |
| D087 | Butter Milk | 13.00 | Same as lemon soda (D088) |
| D118 | Classic Hot Coffee | 39.30 | Same as cold coffee (D127) |
| D119 | Cappuccino | 39.30 | Same as D127 |
| D089 | Soft drink (Coke/Fanta/Sprite) | 17.50 | Same as D125 |
| D121 | Peach Iced Tea | 13.00 | Same as D088 |
| D066 | Fried Papad | 8.00 | Same as roasted papad (D065) |
| D9013 | Half Dal Tadka | 15.06 | ½ of dal tadka (D063) |
| D9016 | Jeera Rice Half | 9.36 | ½ of jeera rice (D092) |
| D9029 | Steam Rice Half | 7.80 | ½ of steam rice (D091) |
| D9003 | Classic Lassi | 15.00 | Manual beverage placeholder |
| D9005 | Container 1 | 5.00 | Manual packaging |
| D9006 | Container 2 | 10.00 | Manual packaging |
| D9025 | Red Bull | 50.00 | Manual until purchase rate |
| D9027 | Small Water | 5.00 | Manual |
| D9033 | Water Bottle | 8.00 | Manual |

### POS name → existing code (cost = already published on that code)

Aloo Gobi Lehsuni (D057), Cocktail Rice (D032), Chili Garlic Noodles (D025), Dal Kolhapuri (D060), Ice Cream Mango (D104), Kumbh Kadhai (D052), Mushroom Do Pyaza (D055), Manchurian Bowl variants (D037/D031), Paneer Bhurji (D039), Paneer Butter Masala Rice Bowl (D167), Paneer Khurchan (D042), Roasted Masala Papad (D067).

---

## Audit trail in database

Each patched row sets or updates `dish_cost.cost_calculation` with a `PATCH…` or `COMBO_SUM…` or `PATCH_ITEM_REPORT_400GM…` prefix so finance can filter patched lines in SQL.

---

## Limitations (for governance)

1. **Proxies** (e.g. coffee = cold coffee cost) understate or overstate margin vs true recipe until dedicated costing is done.  
2. **Manual ₹** (water, containers, Red Bull) should be reconciled to purchase invoices periodically.  
3. **Re-publish** from Recipe Cost may overwrite patches; keep scripts 41–45 as the approved rule set.  
4. Figures in this document are **reference snapshots**; item report uses current `dish_cost.dish_cost` at report run time.

---

*Prepared from inventory system scripts 41–45, Nov 2026.*