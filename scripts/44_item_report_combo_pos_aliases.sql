-- POS-only lines: menu + dish_cost (item report Zomato/dine-in)
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/44_item_report_combo_pos_aliases.sql
--
-- Chilly Paneer + Veg Fried Rice  → D9034  = D013 + D034 (42.7000 + 37.4500 = 80.1500)
-- Gobi Manchurian                 → D016   = D011 MANCHURIAN 71.3812 (menu name)
-- Paneer Crispy                   → D9035  = D010 CRISPY VEG + 200g paneer @ D045 staging PANEER rate/gm

INSERT INTO public.dishes (dish_name, dish_code)
VALUES
    ('Chilly Paneer + Veg Fried Rice', 'D9034'),
    ('Paneer Crispy', 'D9035')
ON CONFLICT (dish_code) DO NOTHING;

INSERT INTO public.dinein_menu (dishcode, dishname, price, version)
VALUES
    ('D9034', 'Chilly Paneer + Veg Fried Rice', 0, 1),
    ('D016', 'Gobi Manchurian', 0, 1),
    ('D9035', 'Paneer Crispy', 0, 1)
ON CONFLICT (dishcode, dishname, version) DO NOTHING;

-- D9034 combo
INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
SELECT
    'dish_total',
    'D9034',
    'Chilly Paneer + Veg Fried Rice',
    'portion',
    ROUND(COALESCE(p.dish_cost, 0) + COALESCE(r.dish_cost, 0), 4),
    false,
    format(
        'PATCH D9034 | D013 CHILLY PANEER %s + D034 VEG FRIED RICE %s = %s',
        p.dish_cost, r.dish_cost,
        ROUND(COALESCE(p.dish_cost, 0) + COALESCE(r.dish_cost, 0), 4)
    )
FROM public.dish_cost p
CROSS JOIN public.dish_cost r
WHERE UPPER(TRIM(p.dish_code)) = 'D013'
  AND UPPER(TRIM(r.dish_code)) = 'D034'
ON CONFLICT (dish_code) DO UPDATE SET
    dish_cost = EXCLUDED.dish_cost,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

-- D016 Gobi Manchurian = MANCHURIAN D011
INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
SELECT
    'dish_total',
    'D016',
    'GOBI MANCHURIAN',
    COALESCE(m.destination_unit, 'portion'),
    m.dish_cost,
    false,
    format('PATCH D016 Gobi Manchurian menu | same as D011 MANCHURIAN %s', m.dish_cost)
FROM public.dish_cost m
WHERE UPPER(TRIM(m.dish_code)) = 'D011'
ON CONFLICT (dish_code) DO UPDATE SET
    dishname = EXCLUDED.dishname,
    dish_cost = EXCLUDED.dish_cost,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

-- D9035 Paneer Crispy = D010 + 200g paneer
WITH paneer_rate AS (
    SELECT NULLIF(TRIM(s.rate), '')::numeric AS rate_per_gm
    FROM public.dish_cost_staging s
    WHERE UPPER(TRIM(s.dish_code)) = 'D045'
      AND LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND LOWER(TRIM(s.itemname)) = 'paneer'
      AND LOWER(TRIM(COALESCE(s.destination_unit, ''))) = 'gm'
    ORDER BY NULLIF(TRIM(s.dish_cost_version), '')::integer DESC
    LIMIT 1
)
INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
SELECT
    'dish_total',
    'D9035',
    'Paneer Crispy',
    'portion',
    ROUND(c.dish_cost + 200 * COALESCE(pr.rate_per_gm, 0), 4),
    false,
    format(
        'PATCH D9035 | D010 CRISPY VEG %s + 200g paneer @ %s/gm = %s',
        c.dish_cost,
        pr.rate_per_gm,
        ROUND(c.dish_cost + 200 * COALESCE(pr.rate_per_gm, 0), 4)
    )
FROM public.dish_cost c
CROSS JOIN paneer_rate pr
WHERE UPPER(TRIM(c.dish_code)) = 'D010'
ON CONFLICT (dish_code) DO UPDATE SET
    dish_cost = EXCLUDED.dish_cost,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

SELECT dish_code, dishname, dish_cost, cost_calculation
FROM public.dish_cost
WHERE UPPER(TRIM(dish_code)) IN ('D9034', 'D016', 'D9035')
ORDER BY dish_code;