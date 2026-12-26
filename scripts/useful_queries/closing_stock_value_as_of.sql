-- Closing stock quantity and value as of a calendar date.
-- pgAdmin: edit as_of_date below ('YYYY-MM-DD'), run all.
--
-- Qty conversion matches current_stock_by_pgno_v2 (not legacy scoop_config view):
--   in  → raw_materials_scoop + raw_materials_in  (_in)
--   out → raw_materials_scoop + raw_materials_out (_out)
-- Rate: latest raw_materials_cost dest rate, else initail_raw_materail_cost_billno_reciepe.

WITH params AS (
    SELECT '2026-12-01'::date AS as_of_date   -- <<< change closing date
),
active_baseline AS (
    SELECT DISTINCT ON (TRIM(pgno))
        TRIM(pgno) AS pgno,
        baseline_date,
        COALESCE(qty_gm, 0)::numeric AS baseline_gm,
        COALESCE(qty_ml, 0)::numeric AS baseline_ml,
        COALESCE(qty_piece, 0)::numeric AS baseline_piece
    FROM public.stock_baselines
    WHERE LOWER(TRIM(status)) = 'active'
      AND baseline_date <= (SELECT as_of_date FROM params)
    ORDER BY TRIM(pgno), baseline_date DESC, created_at DESC, id DESC
),
move_in AS (
    SELECT TRIM(oi.pgno) AS pgno, TRIM(oi.itemname) AS itemname, TRIM(oi.scoopin) AS scoop_name,
           oi.qty::numeric AS qty, o.dt::date AS move_dt
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    WHERE oi.pgno IS NOT NULL AND TRIM(oi.pgno) <> ''
      AND oi.qty IS NOT NULL AND oi.qty > 0
      AND oi.scoopin IS NOT NULL AND TRIM(oi.scoopin) <> ''
    UNION ALL
    SELECT TRIM(oe.pgno), TRIM(oe.itemname), TRIM(oe.scoopin), oe.qty::numeric, oe.dt::date
    FROM public.order_entries oe
    WHERE oe.pgno IS NOT NULL AND TRIM(oe.pgno) <> ''
      AND oe.qty IS NOT NULL AND oe.qty > 0
      AND oe.scoopin IS NOT NULL AND TRIM(oe.scoopin) <> ''
),
move_out AS (
    SELECT TRIM(ioi.pgno) AS pgno, TRIM(ioi.itemname) AS itemname, TRIM(ioi.scoop_out) AS scoop_name,
           ioi.qty::numeric AS qty, io.dt::date AS move_dt
    FROM public.inventory_out_items ioi
    INNER JOIN public.inventory_out io ON io.id = ioi.inventory_out_id
    WHERE ioi.pgno IS NOT NULL AND TRIM(ioi.pgno) <> ''
      AND ioi.qty IS NOT NULL AND ioi.qty > 0
      AND ioi.scoop_out IS NOT NULL AND TRIM(ioi.scoop_out) <> ''
    UNION ALL
    SELECT TRIM(oo."pgNo") AS pgno, TRIM(oo.itemname) AS itemname, TRIM(oo.scoop_out) AS scoop_name,
           oo.qty::numeric AS qty, oo.dt::date AS move_dt
    FROM public.order_out oo
    WHERE oo."pgNo" IS NOT NULL AND TRIM(oo."pgNo") <> ''
      AND oo.qty IS NOT NULL AND oo.qty > 0
      AND oo.scoop_out IS NOT NULL AND TRIM(oo.scoop_out) <> ''
),
move_in_window AS (
    SELECT m.*
    FROM move_in m
    CROSS JOIN params p
    LEFT JOIN active_baseline ab ON ab.pgno = m.pgno
    WHERE m.move_dt <= p.as_of_date
      AND (ab.pgno IS NULL OR m.move_dt > ab.baseline_date)
),
move_out_window AS (
    SELECT m.*
    FROM move_out m
    CROSS JOIN params p
    LEFT JOIN active_baseline ab ON ab.pgno = m.pgno
    WHERE m.move_dt <= p.as_of_date
      AND (ab.pgno IS NULL OR m.move_dt > ab.baseline_date)
),
rm_in_lookup AS (
    SELECT DISTINCT ON (s.pgno, s.wire)
        s.pgno, s.wire, s.destination_unit, s.factor, s.qty_in_grams, s.qty_in_ml, s.qty_in_piece
    FROM (
        SELECT
            TRIM(rmi.pg_no) AS pgno,
            LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in') AS wire,
            LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
            rms.factor, rms.qty_in_grams, rms.qty_in_ml, rms.qty_in_piece, rms.version, rms.scoop_id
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
        s.pgno, s.wire, s.destination_unit, s.factor, s.qty_in_grams, s.qty_in_ml, s.qty_in_piece
    FROM (
        SELECT
            TRIM(rmo.pg_no) AS pgno,
            LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out') AS wire,
            LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
            rms.factor, rms.qty_in_grams, rms.qty_in_ml, rms.qty_in_piece, rms.version, rms.scoop_id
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
    SELECT m.pgno,
        CASE sc.destination_unit WHEN 'gm' THEN m.qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric) ELSE 0 END AS add_gm,
        CASE sc.destination_unit WHEN 'ml' THEN m.qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric) ELSE 0 END AS add_ml,
        CASE sc.destination_unit WHEN 'piece' THEN m.qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric) ELSE 0 END AS add_piece
    FROM move_in_window m
    INNER JOIN rm_in_lookup sc
        ON sc.pgno = m.pgno AND sc.wire = LOWER(TRIM(m.scoop_name))
),
out_converted AS (
    SELECT m.pgno,
        CASE sc.destination_unit WHEN 'gm' THEN m.qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric) ELSE 0 END AS sub_gm,
        CASE sc.destination_unit WHEN 'ml' THEN m.qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric) ELSE 0 END AS sub_ml,
        CASE sc.destination_unit WHEN 'piece' THEN m.qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric) ELSE 0 END AS sub_piece
    FROM move_out_window m
    INNER JOIN rm_out_lookup sc
        ON sc.pgno = m.pgno AND sc.wire = LOWER(TRIM(m.scoop_name))
),
tot_in AS (
    SELECT pgno, SUM(add_gm) AS total_in_gm, SUM(add_ml) AS total_in_ml, SUM(add_piece) AS total_in_piece
    FROM in_converted GROUP BY pgno
),
tot_out AS (
    SELECT pgno, SUM(sub_gm) AS total_out_gm, SUM(sub_ml) AS total_out_ml, SUM(sub_piece) AS total_out_piece
    FROM out_converted GROUP BY pgno
),
all_pg AS (
    SELECT pgno FROM tot_in
    UNION SELECT pgno FROM tot_out
    UNION SELECT pgno FROM active_baseline
),
stock AS (
    SELECT
        a.pgno,
        ab.baseline_date,
        ROUND((COALESCE(ab.baseline_gm, 0) + COALESCE(i.total_in_gm, 0) - COALESCE(o.total_out_gm, 0))::numeric, 4) AS stock_gm,
        ROUND((COALESCE(ab.baseline_ml, 0) + COALESCE(i.total_in_ml, 0) - COALESCE(o.total_out_ml, 0))::numeric, 4) AS stock_ml,
        ROUND((COALESCE(ab.baseline_piece, 0) + COALESCE(i.total_in_piece, 0) - COALESCE(o.total_out_piece, 0))::numeric, 4) AS stock_piece
    FROM all_pg a
    LEFT JOIN active_baseline ab ON ab.pgno = a.pgno
    LEFT JOIN tot_in i ON i.pgno = a.pgno
    LEFT JOIN tot_out o ON o.pgno = a.pgno
),
catalog_names AS (
    SELECT TRIM(rm."pgNo") AS pgno,
           MIN(TRIM(rm.itemname)) AS catalog_name
    FROM public.raw_materials rm
    WHERE rm."pgNo" IS NOT NULL AND TRIM(rm."pgNo") <> ''
    GROUP BY TRIM(rm."pgNo")
),
rmc_latest AS (
    SELECT DISTINCT ON (TRIM("pgNo"))
        TRIM("pgNo") AS pgno,
        ratepergram, rateperml, rateperpiece, based_on_billno, version
    FROM public.raw_materials_cost
    ORDER BY TRIM("pgNo"), version DESC, last_updated_at DESC, id DESC
),
initail_rate AS (
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        TRIM(r."pgNo") AS pgno,
        NULLIF(r.rateperkg, 0) / 1000.0 AS ratepergram,
        NULLIF(r.rateperlitre, 0) / 1000.0 AS rateperml,
        NULLIF(r.rateperpiece, 0) AS rateperpiece,
        COALESCE(NULLIF(TRIM(r.based_on_billno), ''), 'recipe') AS based_on_billno
    FROM public.initail_raw_materail_cost_billno_reciepe r
    ORDER BY UPPER(TRIM(r."pgNo")), r.source_row_id DESC
),
valued AS (
    SELECT
        s.pgno,
        cn.catalog_name,
        du.destination_unit,
        s.baseline_date,
        s.stock_gm,
        s.stock_ml,
        s.stock_piece,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN COALESCE(r.ratepergram, i.ratepergram)
            WHEN 'ml' THEN COALESCE(r.rateperml, i.rateperml)
            WHEN 'piece' THEN COALESCE(r.rateperpiece, i.rateperpiece)
        END AS rate_per_unit,
        CASE
            WHEN LOWER(TRIM(du.destination_unit)) = 'gm' AND r.ratepergram IS NOT NULL THEN r.based_on_billno
            WHEN LOWER(TRIM(du.destination_unit)) = 'ml' AND r.rateperml IS NOT NULL THEN r.based_on_billno
            WHEN LOWER(TRIM(du.destination_unit)) = 'piece' AND r.rateperpiece IS NOT NULL THEN r.based_on_billno
            ELSE i.based_on_billno
        END AS based_on_billno,
        CASE
            WHEN LOWER(TRIM(du.destination_unit)) = 'gm' AND r.ratepergram IS NOT NULL THEN 'raw_materials_cost'
            WHEN LOWER(TRIM(du.destination_unit)) = 'ml' AND r.rateperml IS NOT NULL THEN 'raw_materials_cost'
            WHEN LOWER(TRIM(du.destination_unit)) = 'piece' AND r.rateperpiece IS NOT NULL THEN 'raw_materials_cost'
            WHEN i.pgno IS NOT NULL THEN 'initail_raw_materail_cost_billno_reciepe'
            ELSE NULL
        END AS rate_source,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN s.stock_gm
            WHEN 'ml' THEN s.stock_ml
            WHEN 'piece' THEN s.stock_piece
            ELSE NULL
        END AS stock_qty,
        ROUND(
            CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN COALESCE(s.stock_gm, 0) * COALESCE(r.ratepergram, i.ratepergram, 0)
                WHEN 'ml' THEN COALESCE(s.stock_ml, 0) * COALESCE(r.rateperml, i.rateperml, 0)
                WHEN 'piece' THEN COALESCE(s.stock_piece, 0) * COALESCE(r.rateperpiece, i.rateperpiece, 0)
                ELSE 0
            END::numeric,
            2
        ) AS stock_value
    FROM stock s
    LEFT JOIN catalog_names cn ON cn.pgno = s.pgno
    LEFT JOIN public.raw_materials_destination_unit du ON TRIM(du.pg_no) = s.pgno
    LEFT JOIN rmc_latest r ON r.pgno = s.pgno
    LEFT JOIN initail_rate i ON UPPER(i.pgno) = UPPER(s.pgno)
    WHERE COALESCE(s.stock_gm, 0) <> 0
       OR COALESCE(s.stock_ml, 0) <> 0
       OR COALESCE(s.stock_piece, 0) <> 0
)
SELECT
    v.*,
    (SELECT as_of_date FROM params) AS as_of_date
FROM valued v
ORDER BY stock_value DESC NULLS LAST, pgno;
