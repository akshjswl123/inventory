-- Date-wise stock ledger for ONE pgNo: baselines, additions (in), subtractions (out).
-- Same scoop conversion as current_stock_by_pgno_v2.
-- counts_in_current: active baseline + in/out AFTER that baseline_date (what feeds live qty).
--
-- EDIT filter_params: SELECT '70A'::text AS pgno
-- UI: current_stock.html details panel. POST /api/query after patching filter_params.

WITH filter_params AS (
    SELECT NULL::text AS pgno
),
item_meta AS (
    SELECT
        TRIM(fp.pgno) AS pgno,
        COALESCE(
            NULLIF(LOWER(TRIM(rdu.destination_unit)), ''),
            NULLIF(LOWER(TRIM(cs.inventory_destination_unit)), ''),
            'gm'
        ) AS destination_unit,
        cs.baseline_date AS active_baseline_date,
        cs.baseline_id AS active_baseline_id,
        CASE COALESCE(
            NULLIF(LOWER(TRIM(rdu.destination_unit)), ''),
            NULLIF(LOWER(TRIM(cs.inventory_destination_unit)), ''),
            'gm'
        )
            WHEN 'gm' THEN cs.current_stock_gm
            WHEN 'ml' THEN cs.current_stock_ml
            WHEN 'piece' THEN cs.current_stock_piece
        END AS current_stock_dest,
        cs.itemnames
    FROM filter_params fp
    LEFT JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = TRIM(fp.pgno)
    LEFT JOIN public.current_stock_by_pgno_v2 cs
        ON TRIM(cs."pgNo") = TRIM(fp.pgno)
    WHERE TRIM(COALESCE(fp.pgno, '')) <> ''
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
        INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(rmi.pg_no)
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
        INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(rmo.pg_no)
        WHERE LOWER(TRIM(rms.status)) = 'active'
          AND LOWER(TRIM(COALESCE(rdu.destination_unit, ''))) IN ('gm', 'ml', 'piece')
    ) s
    ORDER BY s.pgno, s.wire, s.version DESC, s.scoop_id DESC
),
move_in AS (
    SELECT
        TRIM(oi.pgno) AS pgno,
        o.dt::date AS event_dt,
        TRIM(oi.itemname) AS itemname,
        TRIM(oi.scoopin) AS scoop_name,
        oi.scoop_id,
        oi.qty::numeric AS scoop_qty,
        TRIM(o.billno) AS ref,
        'order_items'::text AS source_table,
        oi.id AS source_id
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(oi.pgno)
    WHERE oi.qty IS NOT NULL AND oi.qty > 0
      AND (
            oi.scoop_id IS NOT NULL
         OR (oi.scoopin IS NOT NULL AND TRIM(oi.scoopin) <> '')
      )

    UNION ALL

    SELECT
        TRIM(oe.pgno),
        oe.dt::date,
        TRIM(oe.itemname),
        TRIM(oe.scoopin),
        oe.scoop_id,
        oe.qty::numeric,
        TRIM(oe.billno),
        'order_entries',
        oe.id
    FROM public.order_entries oe
    INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(oe.pgno)
    WHERE oe.qty IS NOT NULL AND oe.qty > 0
      AND (
            oe.scoop_id IS NOT NULL
         OR (oe.scoopin IS NOT NULL AND TRIM(oe.scoopin) <> '')
      )
),
move_out AS (
    SELECT
        TRIM(ioi.pgno) AS pgno,
        io.dt::date AS event_dt,
        TRIM(ioi.itemname) AS itemname,
        TRIM(ioi.scoop_out) AS scoop_name,
        ioi.scoop_id,
        ioi.qty::numeric AS scoop_qty,
        NULLIF(TRIM(CONCAT_WS(' ', io.issuedto, io.commontag)), '') AS ref,
        'inventory_out_items'::text AS source_table,
        ioi.id AS source_id
    FROM public.inventory_out_items ioi
    INNER JOIN public.inventory_out io ON io.id = ioi.inventory_out_id
    INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(ioi.pgno)
    WHERE ioi.qty IS NOT NULL AND ioi.qty > 0
      AND (
            ioi.scoop_id IS NOT NULL
         OR (ioi.scoop_out IS NOT NULL AND TRIM(ioi.scoop_out) <> '')
      )

    UNION ALL

    SELECT
        TRIM(oo."pgNo"),
        oo.dt::date,
        TRIM(oo.itemname),
        TRIM(oo.scoop_out),
        oo.scoop_id,
        oo.qty::numeric,
        TRIM(oo.category),
        'order_out',
        oo.id
    FROM public.order_out oo
    INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(oo."pgNo")
    WHERE oo.qty IS NOT NULL AND oo.qty > 0
      AND (
            oo.scoop_id IS NOT NULL
         OR (oo.scoop_out IS NOT NULL AND TRIM(oo.scoop_out) <> '')
      )
),
converted_in AS (
    SELECT
        m.pgno,
        m.event_dt,
        m.itemname,
        m.scoop_name,
        m.scoop_qty,
        m.ref,
        m.source_table,
        m.source_id,
        sc.wire AS scoop_wire,
        CASE im.destination_unit
            WHEN 'gm' THEN m.scoop_qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric)
            WHEN 'ml' THEN m.scoop_qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric)
            WHEN 'piece' THEN m.scoop_qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric)
        END AS dest_qty
    FROM move_in m
    INNER JOIN item_meta im ON im.pgno = m.pgno
    LEFT JOIN rm_in_lookup sc
        ON sc.pgno = m.pgno
       AND (
            (m.scoop_id IS NOT NULL AND sc.scoop_id = m.scoop_id)
         OR (m.scoop_id IS NULL AND sc.wire = LOWER(TRIM(m.scoop_name)))
       )
),
converted_out AS (
    SELECT
        m.pgno,
        m.event_dt,
        m.itemname,
        m.scoop_name,
        m.scoop_qty,
        m.ref,
        m.source_table,
        m.source_id,
        sc.wire AS scoop_wire,
        CASE im.destination_unit
            WHEN 'gm' THEN m.scoop_qty * COALESCE(sc.qty_in_grams, sc.factor, 1::numeric)
            WHEN 'ml' THEN m.scoop_qty * COALESCE(sc.qty_in_ml, sc.factor, 1::numeric)
            WHEN 'piece' THEN m.scoop_qty * COALESCE(sc.qty_in_piece, sc.factor, 1::numeric)
        END AS dest_qty
    FROM move_out m
    INNER JOIN item_meta im ON im.pgno = m.pgno
    LEFT JOIN rm_out_lookup sc
        ON sc.pgno = m.pgno
       AND (
            (m.scoop_id IS NOT NULL AND sc.scoop_id = m.scoop_id)
         OR (m.scoop_id IS NULL AND sc.wire = LOWER(TRIM(m.scoop_name)))
       )
),
events AS (
    SELECT
        im.pgno,
        b.baseline_date AS event_dt,
        'baseline'::text AS event_kind,
        1 AS sort_key,
        CASE im.destination_unit
            WHEN 'gm' THEN COALESCE(b.qty_gm, 0)
            WHEN 'ml' THEN COALESCE(b.qty_ml, 0)
            WHEN 'piece' THEN COALESCE(b.qty_piece, 0)
        END AS dest_qty_signed,
        CASE im.destination_unit
            WHEN 'gm' THEN COALESCE(b.qty_gm, 0)
            WHEN 'ml' THEN COALESCE(b.qty_ml, 0)
            WHEN 'piece' THEN COALESCE(b.qty_piece, 0)
        END AS dest_qty,
        NULL::numeric AS scoop_qty,
        NULL::text AS scoop_name,
        NULL::text AS scoop_wire,
        NULL::text AS itemname,
        b.status AS ref,
        'stock_baselines'::text AS source_table,
        b.id AS source_id,
        (b.id = im.active_baseline_id) AS counts_in_current,
        TRIM(CONCAT_WS(' ', b.verified_by, b.remarks)) AS notes
    FROM public.stock_baselines b
    INNER JOIN item_meta im ON TRIM(im.pgno) = TRIM(b.pgno)

    UNION ALL

    SELECT
        i.pgno,
        i.event_dt,
        'in',
        2,
        i.dest_qty,
        i.dest_qty,
        i.scoop_qty,
        i.scoop_name,
        i.scoop_wire,
        i.itemname,
        i.ref,
        i.source_table,
        i.source_id,
        (
            i.dest_qty IS NOT NULL
            AND (im.active_baseline_date IS NULL OR i.event_dt > im.active_baseline_date)
        ),
        NULL
    FROM converted_in i
    INNER JOIN item_meta im ON im.pgno = i.pgno

    UNION ALL

    SELECT
        o.pgno,
        o.event_dt,
        'out',
        3,
        -o.dest_qty,
        o.dest_qty,
        o.scoop_qty,
        o.scoop_name,
        o.scoop_wire,
        o.itemname,
        o.ref,
        o.source_table,
        o.source_id,
        (
            o.dest_qty IS NOT NULL
            AND (im.active_baseline_date IS NULL OR o.event_dt > im.active_baseline_date)
        ),
        NULL
    FROM converted_out o
    INNER JOIN item_meta im ON im.pgno = o.pgno
)
SELECT
    e.pgno AS "pgNo",
    im.itemnames,
    im.destination_unit,
    im.current_stock_dest,
    to_char(im.active_baseline_date, 'YYYY-MM-DD') AS active_baseline_date,
    to_char(e.event_dt, 'YYYY-MM-DD') AS event_dt,
    e.event_kind,
    e.counts_in_current,
    ROUND(e.scoop_qty::numeric, 4) AS scoop_qty,
    e.scoop_name,
    e.scoop_wire,
    e.itemname,
    e.ref,
    e.source_table,
    e.source_id,
    ROUND(e.dest_qty::numeric, 4) AS dest_qty,
    ROUND(e.dest_qty_signed::numeric, 4) AS dest_qty_signed,
    CASE
        WHEN e.event_kind = 'in'
             AND TRIM(COALESCE(e.ref, '')) <> ''
             AND LOWER(TRIM(e.ref)) NOT IN ('recipe', 'initail')
             AND e.event_dt IS NOT NULL
        THEN
            'index.html?tab=in&billNo='
            || replace(replace(replace(TRIM(e.ref), '%', '%25'), '&', '%26'), '+', '%2B')
            || '&dt=' || to_char(e.event_dt, 'YYYY-MM-DD')
            || '&pgNo=' || replace(replace(replace(TRIM(e.pgno), '%', '%25'), '&', '%26'), ' ', '%20')
        ELSE NULL
    END AS link,
    e.notes,
    ROUND(
        SUM(
            CASE
                WHEN e.event_kind = 'baseline' AND e.counts_in_current THEN e.dest_qty_signed
                WHEN e.event_kind <> 'baseline' AND e.counts_in_current THEN COALESCE(e.dest_qty_signed, 0)
                ELSE 0
            END
        ) OVER (
            ORDER BY e.event_dt NULLS LAST, e.sort_key, e.source_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )::numeric,
        4
    ) AS running_stock
FROM events e
INNER JOIN item_meta im ON im.pgno = e.pgno
ORDER BY e.event_dt NULLS LAST, e.sort_key, e.source_id;
