-- After a double restore, keep one row per PK and restore constraints to match local poc.
-- Item report: DROP (re-import CSV). Does not touch dish_cost_staging backups.

BEGIN;

-- Wipe item report (CSV re-import)
DROP TABLE IF EXISTS public.item_report_lines CASCADE;
DROP TABLE IF EXISTS public.item_report_summary_costs CASCADE;

-- Dedup tables that use surrogate id
DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'categories',
        'dinein_menu',
        'dish_cost',
        'dish_cost_lines',
        'dishes',
        'inventory_out',
        'inventory_out_items',
        'item_versions',
        'kitchen_stock_baselines',
        'order_items',
        'initail_raw_materail_cost_billno_reciepe'
    ]
    LOOP
        IF to_regclass('public.' || t) IS NULL THEN
            CONTINUE;
        END IF;
        IF t = 'initail_raw_materail_cost_billno_reciepe' THEN
            EXECUTE format(
                'DELETE FROM public.%I a USING public.%I b WHERE a.ctid < b.ctid AND a.source_row_id = b.source_row_id',
                t, t
            );
        ELSE
            EXECUTE format(
                'DELETE FROM public.%I a USING public.%I b WHERE a.ctid < b.ctid AND a.id = b.id',
                t, t
            );
        END IF;
    END LOOP;
END
$$;

DELETE FROM public.dishes_scoop a
USING public.dishes_scoop b
WHERE a.ctid < b.ctid AND a.scoop_id = b.scoop_id;

DELETE FROM public.dishes_default_scoop_destination_unit a
USING public.dishes_default_scoop_destination_unit b
WHERE a.ctid < b.ctid AND a.dish_code = b.dish_code;

DELETE FROM public.dishes_out a
USING public.dishes_out b
WHERE a.ctid < b.ctid AND a.dish_code = b.dish_code AND a.scoop_id = b.scoop_id;

DELETE FROM public.dishes_reciepe a
USING public.dishes_reciepe b
WHERE a.ctid < b.ctid AND a.dish_code = b.dish_code AND a.scoop_id = b.scoop_id;

DELETE FROM public.dishes_inventory a
USING public.dishes_inventory b
WHERE a.ctid < b.ctid AND a.dish_code = b.dish_code AND a.scoop_id = b.scoop_id;

ALTER TABLE public.categories DROP CONSTRAINT IF EXISTS categories_pkey;
ALTER TABLE public.categories ADD CONSTRAINT categories_pkey PRIMARY KEY (id);

ALTER TABLE public.dinein_menu DROP CONSTRAINT IF EXISTS dinein_menu_pkey;
ALTER TABLE public.dinein_menu ADD CONSTRAINT dinein_menu_pkey PRIMARY KEY (id);

ALTER TABLE public.dish_cost DROP CONSTRAINT IF EXISTS dish_cost_pkey;
ALTER TABLE public.dish_cost ADD CONSTRAINT dish_cost_pkey PRIMARY KEY (id);

ALTER TABLE public.dish_cost_lines DROP CONSTRAINT IF EXISTS dish_cost_lines_pkey;
ALTER TABLE public.dish_cost_lines ADD CONSTRAINT dish_cost_lines_pkey PRIMARY KEY (id);

ALTER TABLE public.dishes DROP CONSTRAINT IF EXISTS dishes_pkey;
ALTER TABLE public.dishes ADD CONSTRAINT dishes_pkey PRIMARY KEY (id);
ALTER TABLE public.dishes DROP CONSTRAINT IF EXISTS dishes_dish_code_key;
ALTER TABLE public.dishes ADD CONSTRAINT dishes_dish_code_key UNIQUE (dish_code);

ALTER TABLE public.dishes_default_scoop_destination_unit DROP CONSTRAINT IF EXISTS dishes_default_scoop_destination_unit_pkey;
ALTER TABLE public.dishes_default_scoop_destination_unit
    ADD CONSTRAINT dishes_default_scoop_destination_unit_pkey PRIMARY KEY (dish_code);

ALTER TABLE public.dishes_scoop DROP CONSTRAINT IF EXISTS dishes_scoop_pkey;
ALTER TABLE public.dishes_scoop ADD CONSTRAINT dishes_scoop_pkey PRIMARY KEY (scoop_id);

ALTER TABLE public.dishes_out DROP CONSTRAINT IF EXISTS dishes_out_pkey;
ALTER TABLE public.dishes_out ADD CONSTRAINT dishes_out_pkey PRIMARY KEY (dish_code, scoop_id);

ALTER TABLE public.dishes_reciepe DROP CONSTRAINT IF EXISTS dishes_reciepe_pkey;
ALTER TABLE public.dishes_reciepe ADD CONSTRAINT dishes_reciepe_pkey PRIMARY KEY (dish_code, scoop_id);

ALTER TABLE public.initail_raw_materail_cost_billno_reciepe DROP CONSTRAINT IF EXISTS initail_raw_materail_cost_billno_reciepe_pkey;
ALTER TABLE public.initail_raw_materail_cost_billno_reciepe
    ADD CONSTRAINT initail_raw_materail_cost_billno_reciepe_pkey PRIMARY KEY (source_row_id);

ALTER TABLE public.inventory_out DROP CONSTRAINT IF EXISTS inventory_out_pkey;
ALTER TABLE public.inventory_out ADD CONSTRAINT inventory_out_pkey PRIMARY KEY (id);

ALTER TABLE public.inventory_out_items DROP CONSTRAINT IF EXISTS inventory_out_items_pkey;
ALTER TABLE public.inventory_out_items ADD CONSTRAINT inventory_out_items_pkey PRIMARY KEY (id);

ALTER TABLE public.item_versions DROP CONSTRAINT IF EXISTS item_versions_pkey;
ALTER TABLE public.item_versions ADD CONSTRAINT item_versions_pkey PRIMARY KEY (id);
ALTER TABLE public.item_versions DROP CONSTRAINT IF EXISTS item_versions_code_type_key;
ALTER TABLE public.item_versions ADD CONSTRAINT item_versions_code_type_key UNIQUE (item_code, item_type);

ALTER TABLE public.kitchen_stock_baselines DROP CONSTRAINT IF EXISTS kitchen_stock_baselines_pkey;
ALTER TABLE public.kitchen_stock_baselines ADD CONSTRAINT kitchen_stock_baselines_pkey PRIMARY KEY (id);

ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS order_items_pkey;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_pkey PRIMARY KEY (id);

ALTER TABLE public.inventory_out_items DROP CONSTRAINT IF EXISTS inventory_out_items_inventory_out_id_fkey;
ALTER TABLE public.inventory_out_items
    ADD CONSTRAINT inventory_out_items_inventory_out_id_fkey
    FOREIGN KEY (inventory_out_id) REFERENCES public.inventory_out(id) ON DELETE CASCADE;

ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS order_items_order_id_fkey;
ALTER TABLE public.order_items
    ADD CONSTRAINT order_items_order_id_fkey
    FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE CASCADE;

CREATE UNIQUE INDEX IF NOT EXISTS kitchen_stock_baselines_one_active_per_pgno
    ON public.kitchen_stock_baselines (TRIM(BOTH FROM pgno))
    WHERE (lower(TRIM(BOTH FROM status)) = 'active');

COMMIT;
