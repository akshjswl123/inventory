-- Rebuild material_consumption_report for one date window, then list it.
-- Edit the two DATEs, then run in pgAdmin / psql.
-- Formula: consumed_qty = initial_stock + purchases - final_stock
--   initial/final = latest store + kitchen baseline on or before each date
--   purchases = Inventory In (order_items) on dates from start through end inclusive
--   rate = raw_materials_cost else initail (per destination unit)

SELECT *
FROM public.refresh_material_consumption_report(
    DATE '2026-12-06',
    DATE '2026-12-14'
);
