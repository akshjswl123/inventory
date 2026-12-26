-- =============================================================================
-- current_stock_by_pgno_v2 — baseline + movements AFTER baseline_date
-- =============================================================================
-- Live Other-tab / API stock qty. Does NOT replace public.current_stock_by_pgno
-- (legacy scoop_config; sunset later — see scripts/32_current_stock_by_pgno.sql).
--
-- Conversion:
--   in  → raw_materials_scoop + raw_materials_in  (_in wire, same as rmScoopBillIn.js)
--   out → raw_materials_scoop + raw_materials_out (_out wire)
-- Extra columns: inventory scoop from raw_materials_inventory (_inventory).
-- Qty (gm/ml/piece) must match legacy current_stock_by_pgno when v2 wires
-- map the same bill/out scoops (only scoop tables changed, not qty math).
-- Check: scripts/useful_queries/current_stock_v2_vs_legacy.sql
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/56_current_stock_by_pgno_v2.sql
-- Query: SELECT * FROM public.current_stock_by_pgno_v2 ORDER BY "pgNo";
-- =============================================================================

ALTER TABLE public.order_items ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.inventory_out_items ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.order_entries ADD COLUMN IF NOT EXISTS scoop_id bigint;
ALTER TABLE public.order_out ADD COLUMN IF NOT EXISTS scoop_id bigint;

DROP VIEW IF EXISTS public.current_stock_by_pgno_v2;

CREATE VIEW public.current_stock_by_pgno_v2 AS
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
            LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in') AS wire,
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
            LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out') AS wire,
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
rm_inventory_lookup AS (
    SELECT DISTINCT ON (s.pgno)
        s.pgno,
        s.scoop_id AS inventory_scoop_id,
        s.wire AS inventory_scoop_wire,
        s.destination_unit AS inventory_destination_unit,
        CASE s.destination_unit
            WHEN 'gm' THEN COALESCE(s.qty_in_grams, s.factor, 1::numeric)
            WHEN 'ml' THEN COALESCE(s.qty_in_ml, s.factor, 1::numeric)
            WHEN 'piece' THEN COALESCE(s.qty_in_piece, s.factor, 1::numeric)
            ELSE COALESCE(s.factor, 1::numeric)
        END AS inventory_factor,
        TRIM(s.scoop_name) AS inventory_scoop_core
    FROM (
        SELECT
            TRIM(rmi.pg_no) AS pgno,
            rms.scoop_id,
            LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_inventory') AS wire,
            LOWER(TRIM(COALESCE(rdu.destination_unit, 'gm'))) AS destination_unit,
            TRIM(rms.scoop_name) AS scoop_name,
            rms.factor,
            rms.qty_in_grams,
            rms.qty_in_ml,
            rms.qty_in_piece,
            rms.version
        FROM public.raw_materials_inventory rmi
        INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
        LEFT JOIN public.raw_material_selected_scoop rss
            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
        LEFT JOIN public.raw_materials_destination_unit rdu
            ON TRIM(rdu.pg_no) = TRIM(rms.scoop_item_id)
        WHERE LOWER(TRIM(rms.status)) = 'active'
    ) s
    ORDER BY s.pgno, s.version DESC, s.scoop_id DESC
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
    ROUND((COALESCE(ab.baseline_piece, 0) + COALESCE(i.total_in_piece, 0) - COALESCE(o.total_out_piece, 0))::numeric, 4) AS current_stock_piece,
    inv.inventory_scoop_wire,
    inv.inventory_scoop_id,
    inv.inventory_factor,
    inv.inventory_scoop_core,
    inv.inventory_destination_unit
FROM all_pg a
LEFT JOIN active_baseline ab ON ab.pgno = a.pgno
LEFT JOIN tot_in i ON i.pgno = a.pgno
LEFT JOIN tot_out o ON o.pgno = a.pgno
LEFT JOIN catalog_names cn ON cn.pgno = a.pgno
LEFT JOIN movement_names mn ON mn.pgno = a.pgno
LEFT JOIN rm_inventory_lookup inv ON inv.pgno = a.pgno;

ALTER VIEW public.current_stock_by_pgno_v2 OWNER TO poc;
GRANT SELECT ON public.current_stock_by_pgno_v2 TO poc;
