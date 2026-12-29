-- Material consumption between two baseline dates (store + kitchen physical counts).
-- Same logic as Neon function refresh_material_consumption_report (standalone — no table write).
-- Rates: latest_rmc + initail_rate CTEs (see baseline_stock_value.sql).
--
-- Analysis creator: paste the block below. Change start_date / end_date in params only.
-- Default window: 2026-12-06 → 2026-12-14
-- link column: same URL as currentstock_with_cost / rmc_bill_review.html
--   → index.html?tab=in&billNo=…&dt=YYYY-MM-DD&pgNo=… (analysis.html renders as clickable "Fix bill")

WITH params AS (
    SELECT
        DATE '2026-12-06' AS start_date,
        DATE '2026-12-14' AS end_date
),
latest_rmc AS (
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        TRIM(r."pgNo") AS pgno,
        r.ratepergram,
        r.rateperml,
        r.rateperpiece,
        r.based_on_billno
    FROM public.raw_materials_cost r
    WHERE r.version = COALESCE(
        (
            SELECT iv.version
            FROM public.item_versions iv
            WHERE iv.item_type = 'raw_materials_cost'
              AND iv.item_code = UPPER(TRIM(r."pgNo"))
            LIMIT 1
        ),
        1
    )
    ORDER BY UPPER(TRIM(r."pgNo")), r.last_updated_at DESC NULLS LAST, r.id DESC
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
snapshot_requests AS (
    SELECT 'initial'::text AS snapshot, p.start_date AS snapshot_date
    FROM params p
    UNION ALL
    SELECT 'final', p.end_date FROM params p
),
baseline_rows AS (
    SELECT
        'stock'::text AS source,
        TRIM(sb.pgno) AS pgno,
        sb.baseline_date,
        sb.id,
        COALESCE(sb.qty_gm, 0)::numeric AS qty_gm,
        COALESCE(sb.qty_ml, 0)::numeric AS qty_ml,
        COALESCE(sb.qty_piece, 0)::numeric AS qty_piece
    FROM public.stock_baselines sb
    UNION ALL
    SELECT
        'kitchen',
        TRIM(kb.pgno),
        kb.baseline_date,
        kb.id,
        COALESCE(kb.qty_gm, 0)::numeric,
        COALESCE(kb.qty_ml, 0)::numeric,
        COALESCE(kb.qty_piece, 0)::numeric
    FROM public.kitchen_stock_baselines kb
),
ranked_baselines AS (
    SELECT
        sr.snapshot,
        br.pgno,
        br.qty_gm,
        br.qty_ml,
        br.qty_piece,
        ROW_NUMBER() OVER (
            PARTITION BY sr.snapshot, br.source, br.pgno
            ORDER BY br.baseline_date DESC, br.id DESC
        ) AS rn
    FROM snapshot_requests sr
    JOIN baseline_rows br ON br.baseline_date <= sr.snapshot_date
),
baseline_totals AS (
    SELECT
        rb.pgno,
        SUM(rb.qty_gm) FILTER (WHERE rb.snapshot = 'initial') AS initial_gm,
        SUM(rb.qty_ml) FILTER (WHERE rb.snapshot = 'initial') AS initial_ml,
        SUM(rb.qty_piece) FILTER (WHERE rb.snapshot = 'initial') AS initial_piece,
        SUM(rb.qty_gm) FILTER (WHERE rb.snapshot = 'final') AS final_gm,
        SUM(rb.qty_ml) FILTER (WHERE rb.snapshot = 'final') AS final_ml,
        SUM(rb.qty_piece) FILTER (WHERE rb.snapshot = 'final') AS final_piece
    FROM ranked_baselines rb
    WHERE rb.rn = 1
    GROUP BY rb.pgno
),
purchase_totals AS (
    SELECT
        TRIM(oi.pgno) AS pgno,
        SUM(
            oi.qty::numeric * CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN COALESCE(rs.qty_in_grams, rs.factor)
                WHEN 'ml' THEN COALESCE(rs.qty_in_ml, rs.factor)
                WHEN 'piece' THEN COALESCE(rs.qty_in_piece, rs.factor)
            END
        ) AS purchased_qty
    FROM public.order_items oi
    JOIN public.orders o ON o.id = oi.order_id
    JOIN public.raw_materials_destination_unit du
        ON TRIM(du.pg_no) = TRIM(oi.pgno)
    LEFT JOIN LATERAL (
        SELECT s.qty_in_grams, s.qty_in_ml, s.qty_in_piece, s.factor
        FROM public.raw_materials_scoop s
        WHERE TRIM(s.scoop_item_id) = TRIM(oi.pgno)
          AND (
                oi.scoop_id = s.scoop_id
                OR (
                    oi.scoop_id IS NULL
                    AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(oi.scoopin))
                )
          )
        ORDER BY
            CASE WHEN s.scoop_id = oi.scoop_id THEN 0 ELSE 1 END,
            s.version DESC NULLS LAST,
            s.scoop_id DESC
        LIMIT 1
    ) rs ON TRUE
    CROSS JOIN params p
    WHERE o.dt::date >= p.start_date
      AND o.dt::date <= p.end_date
      AND TRIM(COALESCE(oi.pgno, '')) <> ''
      AND oi.qty IS NOT NULL AND oi.qty > 0
      AND LOWER(TRIM(COALESCE(o.billno, ''))) NOT IN ('recipe', 'initail')
    GROUP BY TRIM(oi.pgno)
),
material_lines AS (
    SELECT
        p.start_date,
        p.end_date,
        STRING_AGG(DISTINCT NULLIF(TRIM(rm.itemname), ''), ', ' ORDER BY NULLIF(TRIM(rm.itemname), '')) AS itemnames,
        TRIM(rm."pgNo") AS pgno,
        LOWER(TRIM(du.destination_unit)) AS destination_unit,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN COALESCE(b.initial_gm, 0)
            WHEN 'ml' THEN COALESCE(b.initial_ml, 0)
            WHEN 'piece' THEN COALESCE(b.initial_piece, 0)
        END AS initial_stock,
        COALESCE(pt.purchased_qty, 0) AS purchases,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN COALESCE(b.final_gm, 0)
            WHEN 'ml' THEN COALESCE(b.final_ml, 0)
            WHEN 'piece' THEN COALESCE(b.final_piece, 0)
        END AS final_stock,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN COALESCE(c.ratepergram, i.ratepergram)
            WHEN 'ml' THEN COALESCE(c.rateperml, i.rateperml)
            WHEN 'piece' THEN COALESCE(c.rateperpiece, i.rateperpiece)
        END AS rate_per_unit,
        CASE
            WHEN LOWER(TRIM(du.destination_unit)) = 'gm' AND c.ratepergram IS NOT NULL THEN c.based_on_billno
            WHEN LOWER(TRIM(du.destination_unit)) = 'ml' AND c.rateperml IS NOT NULL THEN c.based_on_billno
            WHEN LOWER(TRIM(du.destination_unit)) = 'piece' AND c.rateperpiece IS NOT NULL THEN c.based_on_billno
            ELSE i.based_on_billno
        END AS billno,
        CASE
            WHEN LOWER(TRIM(du.destination_unit)) = 'gm' AND c.ratepergram IS NOT NULL THEN 'raw_materials_cost'
            WHEN LOWER(TRIM(du.destination_unit)) = 'ml' AND c.rateperml IS NOT NULL THEN 'raw_materials_cost'
            WHEN LOWER(TRIM(du.destination_unit)) = 'piece' AND c.rateperpiece IS NOT NULL THEN 'raw_materials_cost'
            WHEN COALESCE(i.ratepergram, i.rateperml, i.rateperpiece) IS NOT NULL
                AND NOT (
                    (LOWER(TRIM(du.destination_unit)) = 'gm' AND c.ratepergram IS NOT NULL)
                    OR (LOWER(TRIM(du.destination_unit)) = 'ml' AND c.rateperml IS NOT NULL)
                    OR (LOWER(TRIM(du.destination_unit)) = 'piece' AND c.rateperpiece IS NOT NULL)
                )
                THEN 'initail_raw_materail_cost_billno_reciepe'
            ELSE NULL
        END AS rate_source
    FROM public.raw_materials rm
    JOIN public.raw_materials_destination_unit du
        ON TRIM(du.pg_no) = TRIM(rm."pgNo")
    CROSS JOIN params p
    LEFT JOIN baseline_totals b ON UPPER(b.pgno) = UPPER(TRIM(rm."pgNo"))
    LEFT JOIN purchase_totals pt ON UPPER(pt.pgno) = UPPER(TRIM(rm."pgNo"))
    LEFT JOIN latest_rmc c ON UPPER(c.pgno) = UPPER(TRIM(rm."pgNo"))
    LEFT JOIN initail_rate i ON UPPER(i.pgno) = UPPER(TRIM(rm."pgNo"))
    GROUP BY
        p.start_date, p.end_date, TRIM(rm."pgNo"), LOWER(TRIM(du.destination_unit)),
        b.initial_gm, b.initial_ml, b.initial_piece,
        b.final_gm, b.final_ml, b.final_piece,
        pt.purchased_qty,
        c.ratepergram, c.rateperml, c.rateperpiece, c.based_on_billno,
        i.ratepergram, i.rateperml, i.rateperpiece, i.based_on_billno
),
consumption AS (
    SELECT
        m.start_date,
        m.end_date,
        m.itemnames,
        m.pgno,
        m.destination_unit,
        ROUND(m.initial_stock, 3) AS initial_stock,
        ROUND(m.purchases, 3) AS purchases,
        ROUND(m.final_stock, 3) AS final_stock,
        ROUND(m.initial_stock + m.purchases - m.final_stock, 3) AS consumed_qty,
        ROUND(m.rate_per_unit::numeric, 4) AS rate_per_unit,
        ROUND(
            (m.initial_stock + m.purchases - m.final_stock) * COALESCE(m.rate_per_unit, 0),
            2
        ) AS consumed_value,
        m.billno,
        m.rate_source,
        (
            SELECT o.dt::date
            FROM public.orders o
            WHERE TRIM(o.billno) = TRIM(m.billno)
              AND TRIM(COALESCE(m.billno, '')) <> ''
              AND LOWER(TRIM(COALESCE(m.billno, ''))) NOT IN ('recipe', 'initail')
            ORDER BY o.dt DESC NULLS LAST, o.id DESC
            LIMIT 1
        ) AS bill_dt
    FROM material_lines m
)
SELECT
    CASE
        WHEN c.bill_dt IS NULL THEN NULL
        WHEN TRIM(COALESCE(c.billno, '')) = '' THEN NULL
        WHEN LOWER(TRIM(c.billno)) IN ('recipe', 'initail') THEN NULL
        ELSE
            'index.html?tab=in&billNo='
            || replace(replace(replace(TRIM(c.billno), '%', '%25'), '&', '%26'), '+', '%2B')
            || '&dt=' || to_char(c.bill_dt::timestamp, 'YYYY-MM-DD')
            || CASE
                WHEN TRIM(COALESCE(c.pgno, '')) = '' THEN ''
                ELSE
                    '&pgNo='
                    || replace(replace(replace(TRIM(c.pgno), '%', '%25'), '&', '%26'), ' ', '%20')
               END
    END AS link,
    to_char(c.start_date, 'YYYY-MM-DD') AS startdate,
    to_char(c.end_date, 'YYYY-MM-DD') AS enddate,
    c.itemnames AS itemname,
    c.pgno AS "pgNo",
    c.destination_unit,
    c.initial_stock,
    c.purchases,
    c.final_stock,
    c.consumed_qty,
    c.rate_per_unit,
    c.consumed_value,
    c.billno,
    c.bill_dt,
    c.rate_source
FROM consumption c
WHERE ABS(c.consumed_qty) > 0.001
   OR c.purchases > 0.001
   OR c.initial_stock > 0.001
   OR c.final_stock > 0.001
ORDER BY c.consumed_value DESC NULLS LAST, c.pgno;