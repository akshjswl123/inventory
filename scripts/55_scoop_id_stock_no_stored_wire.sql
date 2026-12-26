-- scoop_id on In/Out/Recipe lines; drop stored lookup.wire + dishes_lookup_set_wire;
-- NOTE: Do not DROP/replace current_stock_by_pgno here. Live v2 view is
-- public.current_stock_by_pgno_v2 (scripts/56_current_stock_by_pgno_v2.sql).
-- The DROP VIEW current_stock_by_pgno below is historical — skip that section
-- when re-applying; old scoop_config view is sunset later.
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 -f scripts/55_scoop_id_stock_no_stored_wire.sql

ALTER TABLE public.order_items ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.inventory_out_items ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.recipe_entries ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.order_entries ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.order_out ADD COLUMN IF NOT EXISTS scoop_id bigint;

DROP TRIGGER IF EXISTS dishes_out_set_wire ON public.dishes_out;
DROP TRIGGER IF EXISTS dishes_reciepe_set_wire ON public.dishes_reciepe;
DROP TRIGGER IF EXISTS dishes_inventory_set_wire ON public.dishes_inventory;
DROP TRIGGER IF EXISTS dishes_scoop_refresh_lookup_wires ON public.dishes_scoop;
DROP TRIGGER IF EXISTS dishes_ddu_refresh_lookup_wires ON public.dishes_default_scoop_destination_unit;
DROP FUNCTION IF EXISTS public.dishes_lookup_set_wire() CASCADE;
DROP FUNCTION IF EXISTS public.dishes_refresh_lookup_wires() CASCADE;
DROP FUNCTION IF EXISTS public.dishes_ddu_refresh_lookup_wires() CASCADE;
DROP FUNCTION IF EXISTS public.dish_scoop_wire(text, text, text) CASCADE;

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

UPDATE public.order_items oi
SET scoop_id = x.scoop_id
FROM (
    SELECT DISTINCT ON (oi2.id)
        oi2.id,
        rms.scoop_id
    FROM public.order_items oi2
    INNER JOIN public.raw_materials_in rmi ON TRIM(rmi.pg_no) = TRIM(oi2.pgno)
    INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
    WHERE LOWER(TRIM(rms.status)) = 'active'
      AND LOWER(TRIM(
            COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
          )) = LOWER(TRIM(oi2.scoopin))
    ORDER BY oi2.id, rms.version DESC, rms.scoop_id DESC
) x
WHERE oi.id = x.id
  AND oi.scoop_id IS NULL;

UPDATE public.inventory_out_items ioi
SET scoop_id = x.scoop_id
FROM (
    SELECT DISTINCT ON (ioi2.id)
        ioi2.id,
        rms.scoop_id
    FROM public.inventory_out_items ioi2
    INNER JOIN public.raw_materials_out rmo ON TRIM(rmo.pg_no) = TRIM(ioi2.pgno)
    INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmo.scoop_id
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmo.pg_no)
    WHERE LOWER(TRIM(rms.status)) = 'active'
      AND LOWER(TRIM(
            COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out')
          )) = LOWER(TRIM(ioi2.scoop_out))
    ORDER BY ioi2.id, rms.version DESC, rms.scoop_id DESC
) x
WHERE ioi.id = x.id
  AND ioi.scoop_id IS NULL;

UPDATE public.recipe_entries re
SET scoop_id = x.scoop_id
FROM (
    SELECT DISTINCT ON (re2.id)
        re2.id,
        COALESCE(rmw.scoop_id, dw.scoop_id) AS scoop_id
    FROM public.recipe_entries re2
    LEFT JOIN (
        SELECT
            TRIM(rmr.pg_no) AS pg_no,
            rms.scoop_id,
            rms.version,
            LOWER(TRIM(
                COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe')
            )) AS wire
        FROM public.raw_materials_reciepe rmr
        INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmr.scoop_id
        LEFT JOIN public.raw_material_selected_scoop rss
            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmr.pg_no)
        WHERE LOWER(TRIM(rms.status)) = 'active'
    ) rmw
        ON TRIM(rmw.pg_no) = TRIM(re2."pgNo")
       AND rmw.wire = LOWER(TRIM(re2.receipescoop))
    LEFT JOIN public.v_dishes_scoop_lookup_wires dw
        ON UPPER(TRIM(dw.dish_code)) = UPPER(TRIM(re2."pgNo"))
       AND dw.lookup_key IN ('reciepe', 'out')
       AND LOWER(TRIM(dw.status)) = 'active'
       AND LOWER(TRIM(dw.wire)) = LOWER(TRIM(re2.receipescoop))
    WHERE COALESCE(rmw.scoop_id, dw.scoop_id) IS NOT NULL
    ORDER BY re2.id, rmw.version DESC NULLS LAST, dw.version DESC NULLS LAST
) x
WHERE re.id = x.id
  AND re.scoop_id IS NULL;

-- SUNSET: do not apply this DROP/CREATE on live DBs. Use scripts/56_current_stock_by_pgno_v2.sql
-- (public.current_stock_by_pgno_v2). Legacy current_stock_by_pgno stays on scoop_config.
DROP VIEW IF EXISTS public.current_stock_by_pgno;

CREATE VIEW public.current_stock_by_pgno AS
WITH
active_baseline AS (
    SELECT DISTINCT ON (TRIM(pgno))
        TRIM(pgno) AS pgno,
        baseline_date,
        id AS baseline_id,
        COALESCE(qty_gm, 0)::numeric AS baseline_gm,
        COALESCE(qty_ml, 0)::numeric AS baseline_ml,
        COALESCE(qty_piece, 0)::numeric AS baseline_piece
    FROM public.stock_baselines
    WHERE LOWER(TRIM(status)) = 'active'
    ORDER BY TRIM(pgno), baseline_date DESC, created_at DESC, id DESC
),
move_in AS (
    SELECT
        TRIM(oi.pgno) AS pgno,
        TRIM(oi.itemname) AS itemname,
        TRIM(oi.scoopin) AS scoop_name,
        oi.scoop_id,
        oi.qty::numeric AS qty,
        o.dt::date AS move_dt
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    WHERE oi.pgno IS NOT NULL AND TRIM(oi.pgno) <> ''
      AND oi.itemname IS NOT NULL AND TRIM(oi.itemname) <> ''
      AND oi.qty IS NOT NULL AND oi.qty > 0
      AND (
            oi.scoop_id IS NOT NULL
         OR (oi.scoopin IS NOT NULL AND TRIM(oi.scoopin) <> '')
      )

    UNION ALL

    SELECT
        TRIM(oe.pgno),
        TRIM(oe.itemname),
        TRIM(oe.scoopin),
        oe.scoop_id,
        oe.qty::numeric,
        oe.dt::date
    FROM public.order_entries oe
    WHERE oe.pgno IS NOT NULL AND TRIM(oe.pgno) <> ''
      AND oe.itemname IS NOT NULL AND TRIM(oe.itemname) <> ''
      AND oe.qty IS NOT NULL AND oe.qty > 0
      AND (
            oe.scoop_id IS NOT NULL
         OR (oe.scoopin IS NOT NULL AND TRIM(oe.scoopin) <> '')
      )
),
move_out AS (
    SELECT
        TRIM(ioi.pgno) AS pgno,
        TRIM(ioi.itemname) AS itemname,
        TRIM(ioi.scoop_out) AS scoop_name,
        ioi.scoop_id,
        ioi.qty::numeric AS qty,
        io.dt::date AS move_dt
    FROM public.inventory_out_items ioi
    INNER JOIN public.inventory_out io ON io.id = ioi.inventory_out_id
    WHERE ioi.pgno IS NOT NULL AND TRIM(ioi.pgno) <> ''
      AND ioi.itemname IS NOT NULL AND TRIM(ioi.itemname) <> ''
      AND ioi.qty IS NOT NULL AND ioi.qty > 0
      AND (
            ioi.scoop_id IS NOT NULL
         OR (ioi.scoop_out IS NOT NULL AND TRIM(ioi.scoop_out) <> '')
      )

    UNION ALL

    SELECT
        TRIM(oo."pgNo"),
        TRIM(oo.itemname),
        TRIM(oo.scoop_out),
        oo.scoop_id,
        oo.qty::numeric,
        oo.dt::date
    FROM public.order_out oo
    WHERE oo."pgNo" IS NOT NULL AND TRIM(oo."pgNo") <> ''
      AND oo.itemname IS NOT NULL AND TRIM(oo.itemname) <> ''
      AND oo.qty IS NOT NULL AND oo.qty > 0
      AND (
            oo.scoop_id IS NOT NULL
         OR (oo.scoop_out IS NOT NULL AND TRIM(oo.scoop_out) <> '')
      )
),
move_in_after AS (
    SELECT m.*
    FROM move_in m
    LEFT JOIN active_baseline ab ON ab.pgno = m.pgno
    WHERE ab.pgno IS NULL OR m.move_dt > ab.baseline_date
),
move_out_after AS (
    SELECT m.*
    FROM move_out m
    LEFT JOIN active_baseline ab ON ab.pgno = m.pgno
    WHERE ab.pgno IS NULL OR m.move_dt > ab.baseline_date
),
rm_in_lookup AS (
    SELECT DISTINCT ON (s.pgno, s.wire)
        s.pgno,
        s.scoop_id,
        s.wire,
        s.destination_unit,
        s.factor,
        s.qty_in_grams,
        s.qty_in_ml,
        s.qty_in_piece
    FROM (
        SELECT
            TRIM(rmi.pg_no) AS pgno,
            rms.scoop_id,
            LOWER(TRIM(
                COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
            )) AS wire,
            LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
            rms.factor,
            rms.qty_in_grams,
            rms.qty_in_ml,
            rms.qty_in_piece,
            rms.version
        FROM public.raw_materials_in rmi
        INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
        LEFT JOIN public.raw_material_selected_scoop rss
            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
        LEFT JOIN public.raw_materials_destination_unit rdu
            ON TRIM(rdu.pg_no) = TRIM(rms.scoop_item_id)
        WHERE LOWER(TRIM(rms.status)) = 'active'
          AND LOWER(TRIM(COALESCE(rdu.destination_unit, ''))) IN ('gm', 'ml', 'piece')
    ) s
    ORDER BY s.pgno, s.wire, s.version DESC, s.scoop_id DESC
),
rm_out_lookup AS (
    SELECT DISTINCT ON (s.pgno, s.wire)
        s.pgno,
        s.scoop_id,
        s.wire,
        s.destination_unit,
        s.factor,
        s.qty_in_grams,
        s.qty_in_ml,
        s.qty_in_piece
    FROM (
        SELECT
            TRIM(rmo.pg_no) AS pgno,
            rms.scoop_id,
            LOWER(TRIM(
                COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out')
            )) AS wire,
            LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
            rms.factor,
            rms.qty_in_grams,
            rms.qty_in_ml,
            rms.qty_in_piece,
            rms.version
        FROM public.raw_materials_out rmo
        INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmo.scoop_id
        LEFT JOIN public.raw_material_selected_scoop rss
            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmo.pg_no)
        LEFT JOIN public.raw_materials_destination_unit rdu
            ON TRIM(rdu.pg_no) = TRIM(rms.scoop_item_id)
        WHERE LOWER(TRIM(rms.status)) = 'active'
          AND LOWER(TRIM(COALESCE(rdu.destination_unit, ''))) IN ('gm', 'ml', 'piece')
    ) s
    ORDER BY s.pgno, s.wire, s.version DESC, s.scoop_id DESC
),
in_converted AS (
    SELECT
        m.pgno,
        CASE sc.destination_unit
            WHEN 'gm' THEN m.qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric)
            ELSE 0::numeric END AS add_gm,
        CASE sc.destination_unit
            WHEN 'ml' THEN m.qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric)
            ELSE 0::numeric END AS add_ml,
        CASE sc.destination_unit
            WHEN 'piece' THEN m.qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric)
            ELSE 0::numeric END AS add_piece
    FROM move_in_after m
    INNER JOIN rm_in_lookup sc
        ON sc.pgno = m.pgno
       AND (
            (m.scoop_id IS NOT NULL AND sc.scoop_id = m.scoop_id)
         OR (m.scoop_id IS NULL AND sc.wire = LOWER(TRIM(m.scoop_name)))
       )
),
out_converted AS (
    SELECT
        m.pgno,
        CASE sc.destination_unit
            WHEN 'gm' THEN m.qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric)
            ELSE 0::numeric END AS sub_gm,
        CASE sc.destination_unit
            WHEN 'ml' THEN m.qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric)
            ELSE 0::numeric END AS sub_ml,
        CASE sc.destination_unit
            WHEN 'piece' THEN m.qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric)
            ELSE 0::numeric END AS sub_piece
    FROM move_out_after m
    INNER JOIN rm_out_lookup sc
        ON sc.pgno = m.pgno
       AND (
            (m.scoop_id IS NOT NULL AND sc.scoop_id = m.scoop_id)
         OR (m.scoop_id IS NULL AND sc.wire = LOWER(TRIM(m.scoop_name)))
       )
),
tot_in AS (
    SELECT pgno, SUM(add_gm) AS total_in_gm, SUM(add_ml) AS total_in_ml, SUM(add_piece) AS total_in_piece
    FROM in_converted
    GROUP BY pgno
),
tot_out AS (
    SELECT pgno, SUM(sub_gm) AS total_out_gm, SUM(sub_ml) AS total_out_ml, SUM(sub_piece) AS total_out_piece
    FROM out_converted
    GROUP BY pgno
),
catalog_names AS (
    SELECT TRIM(rm."pgNo") AS pgno,
           STRING_AGG(DISTINCT TRIM(rm.itemname), ',' ORDER BY TRIM(rm.itemname)) AS itemnames
    FROM public.raw_materials rm
    WHERE rm."pgNo" IS NOT NULL AND TRIM(rm."pgNo") <> ''
      AND rm.itemname IS NOT NULL AND TRIM(rm.itemname) <> ''
    GROUP BY TRIM(rm."pgNo")
),
movement_names AS (
    SELECT u.pgno, STRING_AGG(DISTINCT u.itemname, ',' ORDER BY u.itemname) AS itemnames
    FROM (SELECT pgno, itemname FROM move_in_after UNION SELECT pgno, itemname FROM move_out_after) u
    GROUP BY u.pgno
),
all_pg AS (
    SELECT pgno FROM tot_in
    UNION SELECT pgno FROM tot_out
    UNION SELECT pgno FROM catalog_names
    UNION SELECT pgno FROM active_baseline
)
SELECT
    a.pgno AS "pgNo",
    COALESCE(cn.itemnames, mn.itemnames) AS itemnames,
    ab.baseline_id,
    ab.baseline_date,
    ROUND(COALESCE(ab.baseline_gm, 0)::numeric, 4) AS baseline_gm,
    ROUND(COALESCE(ab.baseline_ml, 0)::numeric, 4) AS baseline_ml,
    ROUND(COALESCE(ab.baseline_piece, 0)::numeric, 4) AS baseline_piece,
    ROUND(COALESCE(i.total_in_gm, 0)::numeric, 4) AS total_in_gm,
    ROUND(COALESCE(i.total_in_ml, 0)::numeric, 4) AS total_in_ml,
    ROUND(COALESCE(i.total_in_piece, 0)::numeric, 4) AS total_in_piece,
    ROUND(COALESCE(o.total_out_gm, 0)::numeric, 4) AS total_out_gm,
    ROUND(COALESCE(o.total_out_ml, 0)::numeric, 4) AS total_out_ml,
    ROUND(COALESCE(o.total_out_piece, 0)::numeric, 4) AS total_out_piece,
    ROUND((COALESCE(ab.baseline_gm, 0) + COALESCE(i.total_in_gm, 0) - COALESCE(o.total_out_gm, 0))::numeric, 4) AS current_stock_gm,
    ROUND((COALESCE(ab.baseline_ml, 0) + COALESCE(i.total_in_ml, 0) - COALESCE(o.total_out_ml, 0))::numeric, 4) AS current_stock_ml,
    ROUND((COALESCE(ab.baseline_piece, 0) + COALESCE(i.total_in_piece, 0) - COALESCE(o.total_out_piece, 0))::numeric, 4) AS current_stock_piece
FROM all_pg a
LEFT JOIN active_baseline ab ON ab.pgno = a.pgno
LEFT JOIN tot_in i ON i.pgno = a.pgno
LEFT JOIN tot_out o ON o.pgno = a.pgno
LEFT JOIN catalog_names cn ON cn.pgno = a.pgno
LEFT JOIN movement_names mn ON mn.pgno = a.pgno;

ALTER VIEW public.current_stock_by_pgno OWNER TO poc;
GRANT SELECT ON public.current_stock_by_pgno TO poc;
