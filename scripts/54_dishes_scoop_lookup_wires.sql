-- Dish lookup wires are computed on v_dishes_scoop_lookup_wires (join), not stored.
-- Stored lookup.wire and dishes_lookup_set_wire were removed in scripts/55_scoop_id_stock_no_stored_wire.sql.
-- Apply 55 instead of this file on live DBs.

DROP FUNCTION IF EXISTS public.dish_scoop_wire(text, text, text) CASCADE;
DROP FUNCTION IF EXISTS public.dishes_lookup_set_wire() CASCADE;
DROP FUNCTION IF EXISTS public.dishes_lookup_wire_from_joins(bigint, text) CASCADE;
DROP TRIGGER IF EXISTS dishes_out_set_wire ON public.dishes_out;
DROP TRIGGER IF EXISTS dishes_reciepe_set_wire ON public.dishes_reciepe;
DROP TRIGGER IF EXISTS dishes_inventory_set_wire ON public.dishes_inventory;

DROP VIEW IF EXISTS public.v_dishes_scoop_lookup_wires;
ALTER TABLE public.dishes_out DROP COLUMN IF EXISTS wire;
ALTER TABLE public.dishes_reciepe DROP COLUMN IF EXISTS wire;
ALTER TABLE public.dishes_inventory DROP COLUMN IF EXISTS wire;

-- TODO: Make all dishes_scoop with uppercase as dishname
CREATE OR REPLACE VIEW public.v_dishes_scoop_lookup_wires AS
SELECT
    ds.scoop_id,
    TRIM(ds.scoop_item_id) AS dish_code,
    lk.lookup_key,
    lk.lookup_table,
    lk.suffix,
    CASE
        WHEN NULLIF(TRIM(COALESCE(NULLIF(TRIM(ddu.selected_scoop_name), ''), ds.scoop_item_name)), '') IS NULL
          OR NULLIF(TRIM(ds.scoop_name), '') IS NULL THEN NULL
        ELSE LOWER(TRIM(COALESCE(NULLIF(TRIM(ddu.selected_scoop_name), ''), ds.scoop_item_name)))
            || '_' || LOWER(TRIM(ds.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(lk.suffix)), ''), '')
    END AS wire,
    TRIM(ds.scoop_name) AS scoop_core,
    LOWER(TRIM(COALESCE(NULLIF(TRIM(ddu.destination_unit), ''), 'gm'))) AS destination_unit,
    CASE LOWER(TRIM(COALESCE(NULLIF(TRIM(ddu.destination_unit), ''), 'gm')))
        WHEN 'gm' THEN COALESCE(ds.qty_in_grams, ds.factor, 1::numeric)
        WHEN 'ml' THEN COALESCE(ds.qty_in_ml, ds.factor, 1::numeric)
        WHEN 'piece' THEN COALESCE(ds.qty_in_piece, ds.factor, 1::numeric)
        ELSE COALESCE(ds.factor, 1::numeric)
    END AS scoop_factor,
    ds.factor,
    ds.qty_in_grams,
    ds.qty_in_ml,
    ds.qty_in_piece,
    ds.version,
    ds.status,
    COALESCE(NULLIF(TRIM(ddu.selected_scoop_name), ''), ds.scoop_item_name) AS scoop_item_name,
    'dishes_scoop'::text AS scoop_source
FROM public.dishes_scoop ds
LEFT JOIN public.dishes_default_scoop_destination_unit ddu
    ON TRIM(ddu.dish_code) = TRIM(ds.scoop_item_id)
INNER JOIN (
    SELECT scoop_id, dish_code, suffix, 'out'::text AS lookup_key, 'dishes_out'::text AS lookup_table
    FROM public.dishes_out
    UNION ALL
    SELECT scoop_id, dish_code, suffix, 'reciepe', 'dishes_reciepe'
    FROM public.dishes_reciepe
    UNION ALL
    SELECT scoop_id, dish_code, suffix, 'inventory', 'dishes_inventory'
    FROM public.dishes_inventory
) lk ON lk.scoop_id = ds.scoop_id;

ALTER VIEW public.v_dishes_scoop_lookup_wires OWNER TO poc;
GRANT SELECT ON public.v_dishes_scoop_lookup_wires TO poc;
