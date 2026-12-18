-- Item report dish_cost patches (Zomato gaps) — composite / derived costs.
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/43_item_report_dish_cost_patches.sql
--
-- NOT patched here (missing recipe or source cost — see header comments):
--   D9019 Palak Paneer — no dish_cost, no recipe on D9019
--   D9007 Corn Palak      — same as Palak Paneer when available
--   D055  Mushroom Masala — no recipe / staging on D055 (menu name ≠ MUSHROOM DO PYAZA recipe)

-- Constants for derived rates (documented in cost_calculation on insert)
--   Butter add-on (staging D045 line "butter"): 0.1780 ₹/gm
--   Paneer add-on (staging D045 line PANEER):   0.3200 ₹/gm
--   Paneer Punjabi D045: 75.2904 ₹ / 435 g → 217.5 g = 37.6452
--   Steam rice D091:     15.6000 ₹ / 275 g → 200 g = 11.3455

INSERT INTO public.dish_cost (
    row_kind, dish_code, dishname, destination_unit, dish_cost, incomplete, cost_calculation
)
VALUES
    (
        'dish_total', 'D108', 'Fast Track Mini Meal',
        'portion', 46.9211, false,
        'PATCH | D076 naan 5.9167 + D079 lachha 2.9100 + D059 mix veg 100g (64.4358/255*100=25.2690) + D063 dal 100g (30.1132/421*100=7.1528) + D091 rice 100g (15.6/275*100=5.6727)'
    ),
    (
        'dish_total', 'D078', 'Garlic Butter Naan',
        'piece', 6.8067, false,
        'PATCH | D076 BUTTER NAAN 5.9167 + 5g butter @ 0.1780/gm (D045 staging line) = 6.8067'
    ),
    (
        'dish_total', 'D133', 'Kit Kat Shake',
        'portion', 87.1096, false,
        'PATCH | copied published KITKAT SHAKE D191 dish_cost 87.1096 (menu D133)'
    ),
    (
        'dish_total', 'D028', 'Paneer Noodles',
        'portion', 36.4971, false,
        'PATCH | D027 HAKKA NOODLES 34.8971 + 5g paneer @ 0.3200/gm (D045 staging PANEER line) = 36.4971'
    ),
    (
        'dish_total', 'D168', 'Paneer Punjabi Rice Bowl',
        'portion', 48.9907, false,
        'PATCH | D045 punjabi 217.5g @ 75.2904/435gm=0.173081/gm → 37.6452 + D091 rice 200g @ 15.6/275gm=0.056727/gm → 11.3455 = 48.9907'
    ),
    (
        'dish_total', 'D9023', 'Paneer Kofta',
        'portion', 51.1497, false,
        'PATCH | VEG KOFTA D054 dish_cost 51.1497 (proxy until D9023 recipe published)'
    ),
    (
        'dish_total', 'D065', 'Roasted Papad',
        'piece', 8.0000, false,
        'PATCH | manual fixed cost 8 (user)'
    )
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
    'D9002', 'D9007', 'D9019', 'D108', 'D078', 'D133', 'D055', 'D9023', 'D028', 'D168', 'D065'
)
ORDER BY dish_code;