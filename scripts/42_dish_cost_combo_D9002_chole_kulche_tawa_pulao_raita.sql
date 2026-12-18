-- Combo D9002: Chole Kulche + Tawa Pulao + Raita = sum of component dish_cost (published).
-- Components: D001 CHOLE KULCHE + D095 VEG TAWA PULAO + D085 MIX RAITA
-- (If combo uses Boondi Raita D086 instead of Mix, use 61.5275 — see comments below.)
--
-- Ref (dish_cost v9 staging totals):
--   D001  7.7741  |  D095  30.0534  |  D085  35.8500  →  total  73.6775
--   D086 Boondi   23.7000  → alt total  61.5275
--
-- Preview all item-report derived costs (no writes):
--   scripts/useful_queries/item_report_derived_dish_cost_calculations.sql
-- Apply bundle (commented): scripts/43_item_report_derived_dish_cost_apply.sql
--
-- Run D9002 only when approved:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/42_dish_cost_combo_D9002_chole_kulche_tawa_pulao_raita.sql

INSERT INTO public.dish_cost (
    row_kind,
    dish_code,
    dishname,
    destination_unit,
    dish_cost,
    incomplete,
    cost_calculation
)
SELECT
    'dish_total',
    'D9002',
    'Chole Kulche + Tawa Pulao + Raita',
    'portion',
    ROUND(
        COALESCE(d1.dish_cost, 0)
        + COALESCE(d95.dish_cost, 0)
        + COALESCE(d85.dish_cost, 0),
        4
    ),
    false,
    format(
        'COMBO_SUM | D001 %s + D095 %s + D085 %s = %s',
        d1.dish_cost,
        d95.dish_cost,
        d85.dish_cost,
        ROUND(
            COALESCE(d1.dish_cost, 0)
            + COALESCE(d95.dish_cost, 0)
            + COALESCE(d85.dish_cost, 0),
            4
        )
    )
FROM public.dish_cost d1
CROSS JOIN public.dish_cost d95
CROSS JOIN public.dish_cost d85
WHERE UPPER(TRIM(d1.dish_code)) = 'D001'
  AND UPPER(TRIM(d95.dish_code)) = 'D095'
  AND UPPER(TRIM(d85.dish_code)) = 'D085'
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
WHERE UPPER(TRIM(dish_code)) = 'D9002';