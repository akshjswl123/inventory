-- Kitchen baseline VALUE for a date (or latest ACTIVE if baseline_date is NULL).
-- Qty: kitchen_stock_baselines (not store stock_baselines / v2).
-- Rate: RMC dest rate else initail.
-- Edit params: SELECT DATE '2026-12-14'  or  NULL::date
-- Saved analysis: kitchen_baseline_with_cost

WITH params AS (
    SELECT DATE '2026-12-14' AS baseline_date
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
picked AS (
    SELECT DISTINCT ON (TRIM(ksb.pgno))
        ksb.id AS baseline_id,
        TRIM(ksb.pgno) AS pgno,
        ksb.baseline_date,
        ksb.status,
        COALESCE(ksb.qty_gm, 0)::numeric AS gm,
        COALESCE(ksb.qty_ml, 0)::numeric AS ml,
        COALESCE(ksb.qty_piece, 0)::numeric AS piece,
        ksb.verified_by,
        ksb.remarks
    FROM public.kitchen_stock_baselines ksb
    CROSS JOIN params p
    WHERE (
            p.baseline_date IS NULL
            AND LOWER(TRIM(ksb.status)) = 'active'
          )
       OR (
            p.baseline_date IS NOT NULL
            AND ksb.baseline_date = p.baseline_date
          )
    ORDER BY TRIM(ksb.pgno), ksb.created_at DESC, ksb.id DESC
),
stock AS (
    SELECT
        b.pgno,
        b.baseline_id,
        b.baseline_date,
        b.status,
        STRING_AGG(
            DISTINCT NULLIF(TRIM(rm.itemname), ''),
            ', ' ORDER BY NULLIF(TRIM(rm.itemname), '')
        ) AS itemnames,
        COALESCE(NULLIF(LOWER(TRIM(rdu.destination_unit)), ''), 'gm') AS destination_unit,
        b.gm,
        b.ml,
        b.piece,
        b.verified_by,
        b.remarks
    FROM picked b
    LEFT JOIN public.raw_materials rm ON TRIM(rm."pgNo") = b.pgno
    LEFT JOIN public.raw_materials_destination_unit rdu ON TRIM(rdu.pg_no) = b.pgno
    GROUP BY
        b.pgno, b.baseline_id, b.baseline_date, b.status,
        b.gm, b.ml, b.piece, b.verified_by, b.remarks,
        rdu.destination_unit
)
SELECT
    s.pgno AS "pgNo",
    s.itemnames,
    s.baseline_id,
    to_char(s.baseline_date, 'YYYY-MM-DD') AS baseline_date,
    s.status,
    s.destination_unit,
    CASE LOWER(s.destination_unit)
        WHEN 'gm' THEN s.gm
        WHEN 'ml' THEN s.ml
        WHEN 'piece' THEN s.piece
    END AS qty_in_dest_unit,
    CASE LOWER(s.destination_unit)
        WHEN 'gm' THEN COALESCE(c.ratepergram, i.ratepergram)
        WHEN 'ml' THEN COALESCE(c.rateperml, i.rateperml)
        WHEN 'piece' THEN COALESCE(c.rateperpiece, i.rateperpiece)
    END AS rate_per_unit,
    CASE
        WHEN LOWER(s.destination_unit) = 'gm' AND c.ratepergram IS NOT NULL THEN c.based_on_billno
        WHEN LOWER(s.destination_unit) = 'ml' AND c.rateperml IS NOT NULL THEN c.based_on_billno
        WHEN LOWER(s.destination_unit) = 'piece' AND c.rateperpiece IS NOT NULL THEN c.based_on_billno
        ELSE i.based_on_billno
    END AS billno,
    CASE
        WHEN LOWER(s.destination_unit) = 'gm' AND c.ratepergram IS NOT NULL THEN 'raw_materials_cost'
        WHEN LOWER(s.destination_unit) = 'ml' AND c.rateperml IS NOT NULL THEN 'raw_materials_cost'
        WHEN LOWER(s.destination_unit) = 'piece' AND c.rateperpiece IS NOT NULL THEN 'raw_materials_cost'
        WHEN i.pgno IS NOT NULL THEN 'initail_raw_materail_cost_billno_reciepe'
        ELSE NULL
    END AS rate_source,
    ROUND(
        (
            CASE LOWER(s.destination_unit)
                WHEN 'gm' THEN COALESCE(s.gm, 0) * COALESCE(c.ratepergram, i.ratepergram, 0)
                WHEN 'ml' THEN COALESCE(s.ml, 0) * COALESCE(c.rateperml, i.rateperml, 0)
                WHEN 'piece' THEN COALESCE(s.piece, 0) * COALESCE(c.rateperpiece, i.rateperpiece, 0)
                ELSE 0
            END
        )::numeric,
        2
    ) AS line_value_inr,
    s.verified_by,
    s.remarks
FROM stock s
LEFT JOIN latest_rmc c ON TRIM(c.pgno) = TRIM(s.pgno)
LEFT JOIN initail_rate i ON UPPER(TRIM(i.pgno)) = UPPER(TRIM(s.pgno))
ORDER BY
    line_value_inr DESC NULLS LAST,
    LOWER(regexp_replace(TRIM(s.pgno), '[0-9].*$', '', 'g')),
    COALESCE(NULLIF(substring(TRIM(s.pgno) FROM '([0-9]+)'), '')::bigint, 0),
    LOWER(regexp_replace(TRIM(s.pgno), '^[^0-9]*[0-9]+', '', 'g')),
    LOWER(TRIM(s.pgno));
