-- One-off item report: proxy dish_cost (+ menu where POS name had no dishcode)
-- Source list: data/item_report_zero_dishcost_2026-11-16_22_all_channels.csv (16–22 Nov 2026)
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/45_item_report_zero_dishcost_proxy_patch.sql
--
-- Proxy reference (published dish_cost unless noted):
--   D116 Nachos        ← D113 Cheese Fries 47.7000
--   D087 Butter Milk   ← D088 Lemon Soda 13.0000
--   D118/D119 coffee   ← D127 Classic cold coffee 39.3000
--   D089/Coke/Fanta/Sprite ← D125 Coke/Sprite 17.5000
--   D9003 Lassi        ← ½ × D087 proxy (13 → use 15 round) = 15.0000 manual
--   D9005/D9006      ← 5 / 10 manual packaging
--   D9001 salad      ← D081 Green salad 45.0000
--   D066 Fried Papad  ← D065 Roasted Papad 8.0000
--   D9013 Half dal   ← ½ D063 Dal tadka 30.1132 → 15.0566
--   D9016 Jeera half ← ½ D092 Jeera rice 18.7200 → 9.3600
--   D9029 Steam half ← ½ D091 Steam rice 15.6000 → 7.8000
--   D9022 Do Pyaza   ← D040 Kadhai Paneer 57.5343
--   D121 Peach tea   ← D088 Lemon Soda 13.0000
--   D9025 Red Bull   ← 50.0000 manual (until bill cost)
--   D9027/D9033 water ← 5 / 8 manual
--   POS aliases: Aloo Gobi LEHSUNI→D057; COCKTAIL RICE→D032; Chili Garlic Noodles→D025
--   DAL KOLHAPURI→D060; Ice Cream Mango→D104; KUMBH KADHAI→D052
--   MUSHROOM DO PYAZA→D055; Manchurian Bowl (Fried Rice)→D037; (Noodles)→D031
--   Paneer Bhurji→D039; PBM Rice Bowl→D167; Paneer Khurchan→D042
--   Roasted Masala Papad→D067

-- ---------------------------------------------------------------------------
-- Menu rows (exact POS item_name from item report)
-- ---------------------------------------------------------------------------
INSERT INTO public.dinein_menu (dishcode, dishname, price, version)
VALUES
    ('D057', 'Aloo Gobi LEHSUNI', 0, 1),
    ('D032', 'COCKTAIL RICE', 0, 1),
    ('D025', 'Chili Garlic Noodles', 0, 1),
    ('D060', 'DAL KOLHAPURI', 0, 1),
    ('D104', 'Ice Cream Mango', 0, 1),
    ('D052', 'KUMBH KADHAI', 0, 1),
    ('D055', 'MUSHROOM DO PYAZA', 0, 1),
    ('D037', 'Manchurian Bowl ( Noodles/rice ) (Fried Rice)', 0, 1),
    ('D031', 'Manchurian Bowl ( Noodles/rice ) (Noodles)', 0, 1),
    ('D039', 'Paneer Bhurji', 0, 1),
    ('D167', 'Paneer Butter Masala Rice Bowl', 0, 1),
    ('D042', 'Paneer Khurchan', 0, 1),
    ('D067', 'Roasted Masala Papad', 0, 1)
ON CONFLICT (dishcode, dishname, version) DO NOTHING;

-- Blank dishcode rows block item-report match when D104 row also exists
DELETE FROM public.dinein_menu
WHERE TRIM(dishname) = 'Ice Cream Mango'
  AND COALESCE(NULLIF(TRIM(dishcode), ''), '') = '';

-- ---------------------------------------------------------------------------
-- dish_cost: copy from similar dish (dynamic SELECT where possible)
-- ---------------------------------------------------------------------------

INSERT INTO public.dish_cost (row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation)
SELECT 'dish_total', t.target_code, t.target_name, COALESCE(s.destination_unit, 'portion'),
    s.dish_cost, false,
    format('PATCH %s | proxy %s %s %s', t.target_code, t.source_code, s.dishname, s.dish_cost)
FROM (VALUES
    ('D116', 'Mexican Loaded Cheese Nachos', 'D113'),
    ('D9022', 'Paneer Do Pyaza', 'D040'),
    ('D9001', 'Chola Mashal Salad', 'D081')
) AS t(target_code, target_name, source_code)
JOIN public.dish_cost s ON UPPER(TRIM(s.dish_code)) = t.source_code
ON CONFLICT (dish_code) DO UPDATE SET
    dish_cost = EXCLUDED.dish_cost, cost_calculation = EXCLUDED.cost_calculation, last_updated_at = CURRENT_TIMESTAMP;

INSERT INTO public.dish_cost (row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation)
SELECT 'dish_total', v.code, v.name, 'portion', src.dish_cost, false,
    format('PATCH %s | = %s %s', v.code, v.src, src.dish_cost)
FROM (VALUES
    ('D087', 'Butter Milk', 'D088'),
    ('D118', 'Classic Hot Coffee', 'D127'),
    ('D119', 'Cappuccino', 'D127'),
    ('D089', 'SOFT DRINK', 'D125'),
    ('D121', 'Peach Iced Tea', 'D088'),
    ('D066', 'FRIED PAPAD', 'D065')
) AS v(code, name, src)
JOIN public.dish_cost src ON UPPER(TRIM(src.dish_code)) = v.src
ON CONFLICT (dish_code) DO UPDATE SET dish_cost = EXCLUDED.dish_cost, cost_calculation = EXCLUDED.cost_calculation, last_updated_at = CURRENT_TIMESTAMP;

-- Half-portion scalings
INSERT INTO public.dish_cost (row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation)
SELECT 'dish_total', v.code, v.name, 'portion',
    ROUND(src.dish_cost / 2, 4), false,
    format('PATCH %s | half of %s %s', v.code, v.src, src.dish_cost)
FROM (VALUES
    ('D9013', 'Half Dal Tadka', 'D063'),
    ('D9016', 'Jeera Rice Half', 'D092'),
    ('D9029', 'Steam Rice Half', 'D091')
) AS v(code, name, src)
JOIN public.dish_cost src ON UPPER(TRIM(src.dish_code)) = v.src
ON CONFLICT (dish_code) DO UPDATE SET dish_cost = EXCLUDED.dish_cost, cost_calculation = EXCLUDED.cost_calculation, last_updated_at = CURRENT_TIMESTAMP;

-- Manual low-cost SKUs
INSERT INTO public.dish_cost (row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation)
VALUES
    ('dish_total', 'D9003', 'Classic Lassi', 'portion', 15.0000, false, 'PATCH D9003 | manual proxy ≈ light beverage'),
    ('dish_total', 'D9005', 'Container 1', 'piece', 5.0000, false, 'PATCH D9005 | manual packaging'),
    ('dish_total', 'D9006', 'Container 2', 'piece', 10.0000, false, 'PATCH D9006 | manual packaging'),
    ('dish_total', 'D9025', 'Red Bull', 'piece', 50.0000, false, 'PATCH D9025 | manual until purchase rate'),
    ('dish_total', 'D9027', 'Small Water', 'piece', 5.0000, false, 'PATCH D9027 | manual'),
    ('dish_total', 'D9033', 'Water Bottle', 'piece', 8.0000, false, 'PATCH D9033 | manual')
ON CONFLICT (dish_code) DO UPDATE SET dish_cost = EXCLUDED.dish_cost, cost_calculation = EXCLUDED.cost_calculation, last_updated_at = CURRENT_TIMESTAMP;

-- POS alias items: dish_cost already on base codes — ensure totals visible on same code (menu drives match)
-- No duplicate insert for D057,D032, etc. when dish_cost row exists; refresh cost_calculation tag only:
INSERT INTO public.dish_cost (row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation)
SELECT 'dish_total', v.menu_code, v.menu_name, COALESCE(d.destination_unit, 'portion'), d.dish_cost, false,
    'PATCH item_report POS alias | existing ' || v.menu_code || ' dish_cost'
FROM (VALUES
    ('D057', 'Aloo Gobi LEHSUNI'),
    ('D032', 'COCKTAIL RICE'),
    ('D025', 'Chili Garlic Noodles'),
    ('D060', 'DAL KOLHAPURI'),
    ('D104', 'Ice Cream Mango'),
    ('D052', 'KUMBH KADHAI'),
    ('D055', 'MUSHROOM DO PYAZA'),
    ('D037', 'Manchurian Bowl ( Noodles/rice ) (Fried Rice)'),
    ('D031', 'Manchurian Bowl ( Noodles/rice ) (Noodles)'),
    ('D039', 'Paneer Bhurji'),
    ('D167', 'Paneer Butter Masala Rice Bowl'),
    ('D042', 'Paneer Khurchan'),
    ('D067', 'Roasted Masala Papad')
) AS v(menu_code, menu_name)
JOIN public.dish_cost d ON UPPER(TRIM(d.dish_code)) = v.menu_code
WHERE d.dish_cost IS NOT NULL AND d.dish_cost > 0
ON CONFLICT (dish_code) DO UPDATE SET
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

SELECT dish_code, dishname, dish_cost, LEFT(cost_calculation, 80) AS cost_calculation
FROM public.dish_cost
WHERE cost_calculation LIKE 'PATCH%'
   OR dish_code IN (
    'D116','D087','D118','D119','D089','D9001','D9003','D9005','D9006','D066',
    'D9013','D9016','D9022','D121','D9025','D9027','D9029','D9033'
   )
ORDER BY dish_code;