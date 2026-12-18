-- 30-Nov (or any) physical baseline stock VALUE at latest raw_materials_cost.
-- NOT bill movements after that date — only verified qty on stock_baselines row.
--
-- pgAdmin: edit one line in params, run all. Sum column baseline_value for grand total.
-- POC: 115 ACTIVE rows on 2026-11-30 in stock_baselines.

WITH params AS (
    SELECT '2026-11-30'::date AS baseline_date   -- <<< YYYY-MM-DD
),
baseline AS (
    SELECT DISTINCT ON (TRIM(sb.pgno))
        TRIM(sb.pgno) AS pgno,
        sb.baseline_date,
        COALESCE(sb.qty_gm, 0)::numeric AS qty_gm,
        COALESCE(sb.qty_ml, 0)::numeric AS qty_ml,
        COALESCE(sb.qty_piece, 0)::numeric AS qty_piece
    FROM public.stock_baselines sb
    CROSS JOIN params p
    WHERE LOWER(TRIM(sb.status)) = 'active'
      AND sb.baseline_date = p.baseline_date
    ORDER BY TRIM(sb.pgno), sb.created_at DESC, sb.id DESC
),
rmc_latest AS (
    SELECT DISTINCT ON (TRIM("pgNo"))
        TRIM("pgNo") AS pgno,
        ratepergram,
        rateperml,
        rateperpiece,
        based_on_billno,
        version
    FROM public.raw_materials_cost
    ORDER BY TRIM("pgNo"), version DESC, last_updated_at DESC, id DESC
),
catalog_names AS (
    SELECT TRIM(rm."pgNo") AS pgno, MIN(TRIM(rm.itemname)) AS catalog_name
    FROM public.raw_materials rm
    WHERE rm."pgNo" IS NOT NULL AND TRIM(rm."pgNo") <> ''
    GROUP BY TRIM(rm."pgNo")
),
valued AS (
    SELECT
        b.pgno,
        cn.catalog_name,
        b.baseline_date,
        du.destination_unit,
        b.qty_gm,
        b.qty_ml,
        b.qty_piece,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN b.qty_gm
            WHEN 'ml' THEN b.qty_ml
            WHEN 'piece' THEN b.qty_piece
        END AS baseline_qty,
        CASE LOWER(TRIM(du.destination_unit))
            WHEN 'gm' THEN r.ratepergram
            WHEN 'ml' THEN r.rateperml
            WHEN 'piece' THEN r.rateperpiece
        END AS rate_per_unit,
        r.based_on_billno,
        ROUND(
            CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN b.qty_gm * COALESCE(r.ratepergram, 0)
                WHEN 'ml' THEN b.qty_ml * COALESCE(r.rateperml, 0)
                WHEN 'piece' THEN b.qty_piece * COALESCE(r.rateperpiece, 0)
                ELSE 0
            END::numeric,
            2
        ) AS baseline_value
    FROM baseline b
    LEFT JOIN catalog_names cn ON cn.pgno = b.pgno
    LEFT JOIN public.raw_materials_destination_unit du ON TRIM(du.pg_no) = b.pgno
    LEFT JOIN rmc_latest r ON r.pgno = b.pgno
    WHERE COALESCE(b.qty_gm, 0) <> 0
       OR COALESCE(b.qty_ml, 0) <> 0
       OR COALESCE(b.qty_piece, 0) <> 0
)
SELECT v.*, (SELECT baseline_date FROM params) AS priced_as_of_baseline
FROM valued v
ORDER BY baseline_value DESC NULLS LAST, pgno;