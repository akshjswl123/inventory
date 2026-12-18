-- =============================================================================
-- Item report derived dish_cost — APPLY (manual only; NOT run in migrations)
-- =============================================================================
-- Preview first:
--   scripts/useful_queries/item_report_derived_dish_cost_calculations.sql
--
-- Related combo script (already separate):
--   scripts/42_dish_cost_combo_D9002_chole_kulche_tawa_pulao_raita.sql
--
-- Run only when approved:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/43_item_report_derived_dish_cost_apply.sql
-- =============================================================================
--
-- ---------------------------------------------------------------------------
-- D9002  Chole Kulche + Tawa Pulao + Raita
-- ---------------------------------------------------------------------------
-- Use scripts/42_…sql (sum published components). Reference:
--   D001  7.7741 + D095  30.0534 + D085  35.8500 = 73.6775
--   Alt: D086 Boondi raita instead of D085 → 61.5275
-- (Not duplicated here — keep 42 as the apply script for D9002.)
--
-- ---------------------------------------------------------------------------
-- D9007  Corn Palak  |  D9019  Palak Paneer
-- ---------------------------------------------------------------------------
-- Item report: same published total as LEHSUNI PANEERPALAK PANEER D046
-- (menu “Lahsuni Paneer”). D9007 = same number as D9019.
-- Example: D046 dish_cost 32.4683 → D9019 and D9007 = 32.4683.
--
-- ---------------------------------------------------------------------------
-- D108  Fast Track Mini Meal
-- ---------------------------------------------------------------------------
-- Thali = 1× Butter Naan + 1× Lachha Paratha + sides at 100g each:
--   D076 BUTTER NAAN           → dish_cost (full portion)
--   D079 LACHHA PARATHA        → dish_cost (full portion)
--   D059 MIX veg               → dish_cost × (100 / SUM(recipe inGm for D059))
--   D063 DAL tadka             → dish_cost × (100 / SUM(recipe inGm for D063))
--   D091 STEAM RICE            → dish_cost × (100 / 275)   [275g = full rice batch]
-- Example with current published numbers (inGm D059=255, D063=421):
--   5.9167 + 2.9100 + 64.4358/255×100 + 30.1132/421×100 + 15.6/275×100 ≈ 46.9211
--
-- ---------------------------------------------------------------------------
-- D078  Garlic Butter Naan
-- ---------------------------------------------------------------------------
--   D076 (butter naan base dish_cost) + 5g × butter ₹/gm
-- Butter ₹/gm from latest dish_cost_staging line on D045 where itemname = butter
--   (same source as recipe walk — typically margarine/butter line rate, e.g. 0.1780/gm)
-- Example: 5.9167 + 5×0.1780 = 6.8067
-- Note: published D077 GARLIC NAAN (7.1227) is a separate full-recipe total.
--
-- ---------------------------------------------------------------------------
-- D133  Kit Kat Shake (menu code D133)
-- ---------------------------------------------------------------------------
-- Costing lives on dish_code D191 KITKAT SHAKE in dish_cost_staging / dish_cost.
-- Patch: copy D191.dish_cost onto D133 for item report (e.g. 87.1096).
--
-- ---------------------------------------------------------------------------
-- D055  Mushroom Masala (menu)  |  D9021  Paneer Cheese Masala
-- ---------------------------------------------------------------------------
-- Item report: same published total as KADHAI PANEER D040 (dish_cost from dish_cost).
-- Example: D040 = 57.5343 → D055 and D9021 = 57.5343 until recipe cost published.
--
-- ---------------------------------------------------------------------------
-- D9023  Paneer Kofta
-- ---------------------------------------------------------------------------
-- Until D9023 is costed: proxy VEG KOFTA D054 dish_cost (e.g. 51.1497).
--
-- ---------------------------------------------------------------------------
-- D028  Paneer Noodles
-- ---------------------------------------------------------------------------
--   D027 HAKKA NOODLES dish_cost + 5g paneer × PANEER ₹/gm
-- PANEER ₹/gm from latest D045 staging line (itemname PANEER), e.g. 0.3200/gm
-- Example: 34.8971 + 5×0.32 = 36.4971
-- (Full recipe D028 uses more paneer; this is the item-report shortcut you specified.)
--
-- ---------------------------------------------------------------------------
-- D168  Paneer Punjabi Rice Bowl
-- ---------------------------------------------------------------------------
-- Published D045 PANEER PUNJABI dish_cost 75.2904 = cost for 435g finished curry.
--   rate_per_gm = 75.2904 / 435 = 0.173081
-- Bowl uses 217.5g curry → 75.2904 / 435 × 217.5 = 37.6452
--
-- Published D091 STEAM RICE dish_cost 15.6000 = cost for 275g batch (per your spec).
--   rate_per_gm = 15.6 / 275 = 0.056727
-- Bowl uses 200g rice → 15.6 / 275 × 200 = 11.3455
--
-- Total D168 ≈ 37.6452 + 11.3455 = 48.9907
--
-- ---------------------------------------------------------------------------
-- D065  Roasted Papad
-- ---------------------------------------------------------------------------
-- Fixed manual cost: 8.0000 (not from recipe walk).
--
-- =============================================================================
-- UPSERTS
-- =============================================================================

INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
VALUES
    ('dish_total', 'D108', 'Fast Track Mini Meal', 'portion', 46.9211, false,
     'PATCH D108 | see script header formula'),
    ('dish_total', 'D078', 'Garlic Butter Naan', 'piece', 6.8067, false,
     'PATCH D078 | D076 + 5g @ staging D045 butter rate'),
    ('dish_total', 'D133', 'Kit Kat Shake', 'portion', 87.1096, false,
     'PATCH D133 | = D191 KITKAT SHAKE'),
    ('dish_total', 'D028', 'Paneer Noodles', 'portion', 36.4971, false,
     'PATCH D028 | D027 + 5g paneer @ D045 PANEER rate'),
    ('dish_total', 'D168', 'Paneer Punjabi Rice Bowl', 'portion', 48.9907, false,
     'PATCH D168 | 217.5g @ D045/435 + 200g rice @ D091/275'),
    ('dish_total', 'D9023', 'Paneer Kofta', 'portion', 51.1497, false,
     'PATCH D9023 | proxy D054 VEG KOFTA'),
    ('dish_total', 'D065', 'Roasted Papad', 'piece', 8.0000, false,
     'PATCH D065 | manual fixed 8'),
    ('dish_total', 'D055', 'Mushroom Masala', 'piece', 57.5343, false,
     'PATCH D055 | same dish_cost as KADHAI PANEER D040 57.5343 (item report)'),
    ('dish_total', 'D9021', 'Paneer Cheese Masala', 'piece', 57.5343, false,
     'PATCH D9021 | same dish_cost as KADHAI PANEER D040 57.5343 (item report)')
ON CONFLICT (dish_code) DO UPDATE SET
    row_kind = EXCLUDED.row_kind,
    dishname = EXCLUDED.dishname,
    destination_unit = EXCLUDED.destination_unit,
    dish_cost = EXCLUDED.dish_cost,
    incomplete = EXCLUDED.incomplete,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

-- D9019 Palak Paneer + D9007 Corn Palak = D046 Lehsuni paneer (reads current dish_cost)
INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
SELECT
    'dish_total',
    v.code,
    v.name,
    COALESCE(l.destination_unit, 'portion'),
    l.dish_cost,
    false,
    format('PATCH %s | same dish_cost as D046 LEHSUNI PANEERPALAK PANEER %s', v.code, l.dish_cost)
FROM public.dish_cost l
CROSS JOIN (
    VALUES
        ('D9019', 'Palak Paneer'),
        ('D9007', 'Corn Palak')
) AS v(code, name)
WHERE UPPER(TRIM(l.dish_code)) = 'D046'
  AND l.dish_cost IS NOT NULL
ON CONFLICT (dish_code) DO UPDATE SET
    row_kind = EXCLUDED.row_kind,
    dishname = EXCLUDED.dishname,
    destination_unit = EXCLUDED.destination_unit,
    dish_cost = EXCLUDED.dish_cost,
    incomplete = EXCLUDED.incomplete,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

SELECT dish_code, dishname, dish_cost, cost_calculation
FROM public.dish_cost
WHERE UPPER(TRIM(dish_code)) IN (
    'D108', 'D078', 'D133', 'D028', 'D168', 'D9023', 'D065', 'D055', 'D9021',
    'D9019', 'D9007', 'D046'
)
ORDER BY dish_code;