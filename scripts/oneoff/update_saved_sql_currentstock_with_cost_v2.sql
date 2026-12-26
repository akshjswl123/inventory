-- Rewrite saved analysis currentstock_with_cost to current_stock_by_pgno_v2
-- + RMC else initail + Fix bill link column (same as current_stock_with_cost.sql).
-- Apply: docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--   -f scripts/oneoff/update_saved_sql_currentstock_with_cost_v2.sql

UPDATE public.saved_sql_analyses
SET
    analysis_description = COALESCE(analysis_description, '')
        || CASE
            WHEN analysis_description ILIKE '%Fix bill%' THEN ''
            ELSE E'\nlink column: Fix bill → Inventory In (index.html?tab=in&billNo=&dt=&pgNo=).'
           END
        || CASE
            WHEN analysis_description ILIKE '%current_stock_by_pgno_v2%' THEN ''
            ELSE E'\nLive qty: current_stock_by_pgno_v2 (inventory/in/out scoops). Rate: raw_materials_cost else initail. Legacy current_stock_by_pgno sunset later.'
           END,
    sql_query = $sql$
WITH latest_rmc AS (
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
stock AS (
    SELECT
        TRIM(rm."pgNo") AS pgno,
        STRING_AGG(
            DISTINCT NULLIF(TRIM(rm.itemname), ''),
            ', ' ORDER BY NULLIF(TRIM(rm.itemname), '')
        ) AS itemnames,
        COALESCE(
            NULLIF(LOWER(TRIM(rdu.destination_unit)), ''),
            NULLIF(LOWER(TRIM(cs.inventory_destination_unit)), ''),
            'gm'
        ) AS destination_unit,
        cs.current_stock_gm AS gm,
        cs.current_stock_ml AS ml,
        cs.current_stock_piece AS piece,
        cs.inventory_scoop_wire
    FROM public.raw_materials rm
    LEFT JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = TRIM(rm."pgNo")
    LEFT JOIN public.current_stock_by_pgno_v2 cs
        ON TRIM(cs."pgNo") = TRIM(rm."pgNo")
    WHERE TRIM(rm."pgNo") IS NOT NULL AND TRIM(rm."pgNo") <> ''
    GROUP BY TRIM(rm."pgNo"), rdu.destination_unit,
             cs.inventory_destination_unit,
             cs.current_stock_gm, cs.current_stock_ml, cs.current_stock_piece,
             cs.inventory_scoop_wire
),
priced AS (
    SELECT
        s.pgno,
        s.itemnames,
        s.destination_unit,
        s.inventory_scoop_wire,
        s.gm,
        s.ml,
        s.piece,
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
        ) AS line_value_inr
    FROM stock s
    LEFT JOIN latest_rmc c ON TRIM(c.pgno) = TRIM(s.pgno)
    LEFT JOIN initail_rate i ON UPPER(TRIM(i.pgno)) = UPPER(TRIM(s.pgno))
)
SELECT
    CASE
        WHEN x.bill_dt IS NULL THEN NULL
        WHEN TRIM(COALESCE(x.billno, '')) = '' THEN NULL
        WHEN LOWER(TRIM(x.billno)) IN ('recipe', 'initail') THEN NULL
        ELSE
            'index.html?tab=in&billNo='
            || replace(replace(replace(TRIM(x.billno), '%', '%25'), '&', '%26'), '+', '%2B')
            || '&dt=' || to_char(x.bill_dt::timestamp, 'YYYY-MM-DD')
            || CASE
                WHEN TRIM(COALESCE(x."pgNo", '')) = '' THEN ''
                ELSE
                    '&pgNo='
                    || replace(replace(replace(TRIM(x."pgNo"), '%', '%25'), '&', '%26'), ' ', '%20')
               END
    END AS link,
    x."pgNo",
    x.itemnames,
    x.destination_unit,
    x.inventory_scoop_wire,
    x.qty_in_dest_unit,
    x.current_stock_gm,
    x.current_stock_ml,
    x.current_stock_piece,
    x.rate_per_unit,
    x.rate_source,
    x.billno,
    x.bill_dt,
    x.line_value_inr
FROM (
    SELECT
        p.pgno AS "pgNo",
        p.itemnames,
        p.destination_unit,
        p.inventory_scoop_wire,
        p.qty_in_dest_unit,
        p.gm AS current_stock_gm,
        p.ml AS current_stock_ml,
        p.piece AS current_stock_piece,
        p.rate_per_unit,
        p.rate_source,
        p.billno,
        (
            SELECT o.dt
            FROM public.orders o
            WHERE TRIM(o.billno) = TRIM(p.billno)
              AND TRIM(COALESCE(p.billno, '')) <> ''
              AND LOWER(TRIM(COALESCE(p.billno, ''))) NOT IN ('recipe', 'initail')
            ORDER BY o.dt DESC NULLS LAST, o.id DESC
            LIMIT 1
        ) AS bill_dt,
        p.line_value_inr
    FROM priced p
) x
ORDER BY
    x.line_value_inr DESC NULLS LAST,
    LOWER(regexp_replace(TRIM(x."pgNo"), '[0-9].*$', '', 'g')),
    COALESCE(NULLIF(substring(TRIM(x."pgNo") FROM '([0-9]+)'), '')::bigint, 0),
    LOWER(regexp_replace(TRIM(x."pgNo"), '^[^0-9]*[0-9]+', '', 'g')),
    LOWER(TRIM(x."pgNo"));
$sql$
WHERE analysis_name = 'currentstock_with_cost';
