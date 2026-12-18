-- (full) POS dishes as separate catalog entries: dishcode = base code + '-F'
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/38_dish_full_variants_F.sql
-- Idempotent where possible (ON CONFLICT DO NOTHING).

-- ---------------------------------------------------------------------------
-- D025-F  Chilly / Chili Garlic Noodles (full)
-- Base: D025 CHILLY GARLIC NOODLES  |  POS: Chilly Garlic Noodles (full)
-- ---------------------------------------------------------------------------
INSERT INTO public.dishes (dish_name, dish_code)
VALUES ('CHILLY GARLIC NOODLES (FULL)', 'D025-F')
ON CONFLICT (dish_code) DO NOTHING;

INSERT INTO public.dinein_menu (dishcode, dishname, price, version)
VALUES
    ('D025-F', 'Chilly Garlic Noodles (full)', 339, 1),
    ('D025-F', 'Chilly Garlic Noodles  (full)', 249, 1)
ON CONFLICT (dishcode, dishname, version) DO NOTHING;

INSERT INTO public.recipe_entries (
    dishname, dishcode, reciepeitemname, "pgNo", receipescoop, qty,
    "inGm", "inML", "inPiece", is_usable_in_other_dish,
    usable_processed_scoop, qty_of_scoops, comments, version
)
SELECT
    'CHILLY GARLIC NOODLES (FULL)',
    'D025-F',
    reciepeitemname, "pgNo", receipescoop, qty,
    "inGm", "inML", "inPiece", is_usable_in_other_dish,
    usable_processed_scoop, qty_of_scoops,
    COALESCE(comments, '') || ' [cloned from D025; adjust qty for full portion]',
    1
FROM public.recipe_entries
WHERE UPPER(TRIM(dishcode)) = 'D025'
  AND NOT EXISTS (
      SELECT 1 FROM public.recipe_entries r2
      WHERE UPPER(TRIM(r2.dishcode)) = 'D025-F'
  );

INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, dish_case, line_kind, itemname,
    "pgNo_or_dishCode", receipescoop, qty, destination_unit, scoop_factor,
    rate, line_cost, is_usable_in_other_dish, out_scoop, qty_of_scoops,
    out_unit, out_factor, dish_cost, cost_of_one_scoop, rate_per_destination_unit,
    incomplete, cost_calculation
)
SELECT
    row_kind, 'D025-F', 'CHILLY GARLIC NOODLES (FULL)', dish_case, line_kind, itemname,
    "pgNo_or_dishCode", receipescoop, qty, destination_unit, scoop_factor,
    rate, line_cost, is_usable_in_other_dish, out_scoop, qty_of_scoops,
    out_unit, out_factor, dish_cost, cost_of_one_scoop, rate_per_destination_unit,
    incomplete,
    COALESCE(cost_calculation, '') || ' [cloned from D025; recalc for full portion]'
FROM public.dish_cost
WHERE UPPER(TRIM(dish_code)) = 'D025'
ON CONFLICT (dish_code) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Other (full) variants: same pattern (menu names must match POS item report)
-- ---------------------------------------------------------------------------

INSERT INTO public.dishes (dish_name, dish_code) VALUES
    ('HAKKA NOODLES (FULL)', 'D027-F'),
    ('MANCHURIAN NOODLES (FULL)', 'D031-F'),
    ('VEG FRIED RICE (FULL)', 'D034-F'),
    ('SCHEZWAN FRIED RICE (FULL)', 'D035-F'),
    ('PANEER FRIED RICE (FULL)', 'D036-F'),
    ('MANCHURIAN FRIED RICE (FULL)', 'D037-F')
ON CONFLICT (dish_code) DO NOTHING;

INSERT INTO public.dinein_menu (dishcode, dishname, price, version) VALUES
    ('D027-F', 'Hakka Noodles (full)', 249, 1),
    ('D031-F', 'MANCHURIAN NOODLES (full)', 259, 1),
    ('D031-F', 'Manchurian Noodles (full)', 339, 1),
    ('D034-F', 'VEG FRIED RICE (full)', 239, 1),
    ('D035-F', 'SCHEZWAN FRIED RICE (full)', 239, 1),
    ('D035-F', 'Schezwan Fried Rice (full)', 239, 1),
    ('D036-F', 'Paneer Fried Rice (full)', 259, 1),
    ('D037-F', 'MANCHURIAN FRIED RICE (full)', 249, 1),
    ('D037-F', 'Manchurian Fried Rice (full)', 249, 1)
ON CONFLICT (dishcode, dishname, version) DO NOTHING;

-- Clone recipes (one shot per base code if -F has no rows yet)
INSERT INTO public.recipe_entries (
    dishname, dishcode, reciepeitemname, "pgNo", receipescoop, qty,
    "inGm", "inML", "inPiece", is_usable_in_other_dish,
    usable_processed_scoop, qty_of_scoops, comments, version
)
SELECT v.dishname, v.new_code, r.reciepeitemname, r."pgNo", r.receipescoop, r.qty,
       r."inGm", r."inML", r."inPiece", r.is_usable_in_other_dish,
       r.usable_processed_scoop, r.qty_of_scoops,
       COALESCE(r.comments, '') || ' [cloned from ' || v.base_code || ']',
       1
FROM (VALUES
    ('D027', 'D027-F', 'HAKKA NOODLES (FULL)'),
    ('D031', 'D031-F', 'MANCHURIAN NOODLES (FULL)'),
    ('D034', 'D034-F', 'VEG FRIED RICE (FULL)'),
    ('D035', 'D035-F', 'SCHEZWAN FRIED RICE (FULL)'),
    ('D036', 'D036-F', 'PANEER FRIED RICE (FULL)'),
    ('D037', 'D037-F', 'MANCHURIAN FRIED RICE (FULL)')
) AS v(base_code, new_code, dishname)
JOIN public.recipe_entries r ON UPPER(TRIM(r.dishcode)) = v.base_code
WHERE NOT EXISTS (
    SELECT 1 FROM public.recipe_entries r2
    WHERE UPPER(TRIM(r2.dishcode)) = v.new_code
);

-- Clone dish_cost totals from base (recalculate in Recipe Cost when portions differ)
INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, dish_case, line_kind, itemname,
    "pgNo_or_dishCode", receipescoop, qty, destination_unit, scoop_factor,
    rate, line_cost, is_usable_in_other_dish, out_scoop, qty_of_scoops,
    out_unit, out_factor, dish_cost, cost_of_one_scoop, rate_per_destination_unit,
    incomplete, cost_calculation
)
SELECT
    d.row_kind, v.new_code, v.dishname, d.dish_case, d.line_kind, d.itemname,
    d."pgNo_or_dishCode", d.receipescoop, d.qty, d.destination_unit, d.scoop_factor,
    d.rate, d.line_cost, d.is_usable_in_other_dish, d.out_scoop, d.qty_of_scoops,
    d.out_unit, d.out_factor, d.dish_cost, d.cost_of_one_scoop, d.rate_per_destination_unit,
    d.incomplete,
    COALESCE(d.cost_calculation, '') || ' [cloned from ' || v.base_code || ']'
FROM (VALUES
    ('D027', 'D027-F', 'HAKKA NOODLES (FULL)'),
    ('D031', 'D031-F', 'MANCHURIAN NOODLES (FULL)'),
    ('D034', 'D034-F', 'VEG FRIED RICE (FULL)'),
    ('D035', 'D035-F', 'SCHEZWAN FRIED RICE (FULL)'),
    ('D036', 'D036-F', 'PANEER FRIED RICE (FULL)'),
    ('D037', 'D037-F', 'MANCHURIAN FRIED RICE (FULL)')
) AS v(base_code, new_code, dishname)
JOIN public.dish_cost d ON UPPER(TRIM(d.dish_code)) = v.base_code
ON CONFLICT (dish_code) DO NOTHING;