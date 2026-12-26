-- =============================================================================
-- raw_materials_cost — purchase LINE detail (like Recipe Calculate cost breakdown)
-- =============================================================================
-- One row per bill line: bill, scoopin, factor, qty_in_*, units_per_scoop, base_qty, calc_rate.
-- Scoop resolve: raw_materials_scoop + raw_materials_in + raw_materials_destination_unit
--   (same wire + units as Bill In Save — see rmScoopBillIn.js / dbqueries upsertRawMaterialsCost).
-- Same math as bill Save + raw_materials_cost_latest.sql:
--   units_per_scoop = COALESCE(qty_in_grams|ml|piece, factor, 1)
--   calc_rate = itemtotal / (qty * units_per_scoop)
--
-- Column "Active": 'Active' on the purchase line that wins latest rate per pgNo + destination_unit
-- (recipe catalog / raw_materials_cost_latest — not necessarily stored_based_on_billno).
--
-- DEFAULT: all pgNos (export-friendly). Narrow with filter_params below.
-- Export: run on analysis.html (save as analysis) or Query tab → copy; CSV via analysis Export.
-- psql CSV: docker exec -i poc_db psql -U poc -d poc -A -F',' -f ... > rmc_lines.csv
--
-- EDIT filter_params ONLY (one of the patterns below):
--
--   All materials (DEFAULT — full export):
--     SELECT NULL::text, NULL::text, NULL::text, false
--
--   One pgNo (pgNo is the catalog id, e.g. '1', '73', 'V11'):
--     SELECT NULL::text, '1'::text, NULL::text, false
--
--   One item name (spelling must match bills / raw_materials, e.g. 'aata' NOT '1'):
--     SELECT NULL::text, NULL::text, 'aata'::text, false
--
--   One bill:
--     SELECT '7013'::text, NULL::text, NULL::text, false
--
--   Active lines only (one row per pgNo + gm/ml/piece — current catalog rate source):
--     SELECT NULL::text, NULL::text, NULL::text, true
--
-- WRONG: itemname = '1'  — '1' is pgNo for aata, not an item name → 0 rows.
--
-- Run: Query tab, rmc_bill_review.html (Other → Fix raw material cost by bill), or
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/raw_materials_cost_line_detail.sql
--
-- Fix bill in UI: Other → Fix raw material cost by bill → Fix bill link, or
--   index.html?tab=in&dt=YYYY-MM-DD&billNo=…&pgNo=…
-- =============================================================================

WITH filter_params AS (
    SELECT
        NULL::text AS billno,
        NULL::text AS pgno,
        NULL::text AS itemname,
        false AS active_only
),

catalog_names AS (
    SELECT
        TRIM(rm."pgNo") AS pgno,
        STRING_AGG(
            DISTINCT NULLIF(TRIM(rm.itemname), ''),
            ', ' ORDER BY NULLIF(TRIM(rm.itemname), '')
        ) AS catalog_names_agg
    FROM public.raw_materials rm
    CROSS JOIN filter_params f
    WHERE (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(rm."pgNo") = TRIM(f.pgno))
      AND (
          f.itemname IS NULL OR TRIM(f.itemname) = ''
          OR LOWER(TRIM(rm.itemname)) = LOWER(TRIM(f.itemname))
      )
    GROUP BY TRIM(rm."pgNo")
),

stored_rmc AS (
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        TRIM(r."pgNo") AS pgno,
        r.ratepergram,
        r.rateperml,
        r.rateperpiece,
        r.based_on_billno,
        r.comments AS stored_comments,
        r.version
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

purchases_all AS (
    SELECT
        'order_items'::text AS src,
        TRIM(oi.itemname) AS itemname,
        TRIM(oi.pgno) AS pgno,
        TRIM(oi.scoopin) AS scoopin,
        TRIM(o.billno) AS billno,
        o.vendor,
        o.dt AS purchase_dt,
        oi.qty::numeric AS qty,
        oi.rate::numeric AS line_rate,
        oi.itemtotal::numeric AS itemtotal,
        oi.created_at AS line_ts,
        oi.id::bigint AS line_id
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    WHERE oi.qty IS NOT NULL AND oi.qty > 0
      AND oi.itemtotal IS NOT NULL
      AND oi.scoopin IS NOT NULL AND TRIM(oi.scoopin) <> ''
      AND oi.itemname IS NOT NULL AND TRIM(oi.itemname) <> ''

    UNION ALL

    SELECT
        'order_entries',
        TRIM(oe.itemname),
        TRIM(oe.pgno),
        TRIM(oe.scoopin),
        TRIM(oe.billno),
        oe.vendor,
        oe.dt,
        oe.qty::numeric,
        oe.rate::numeric,
        oe.itemtotal::numeric,
        oe.created_at,
        oe.id::bigint
    FROM public.order_entries oe
    WHERE oe.qty IS NOT NULL AND oe.qty > 0
      AND oe.itemtotal IS NOT NULL
      AND oe.scoopin IS NOT NULL AND TRIM(oe.scoopin) <> ''
      AND oe.itemname IS NOT NULL AND TRIM(oe.itemname) <> ''
),

purchases AS (
    SELECT p.*
    FROM purchases_all p
    CROSS JOIN filter_params f
    WHERE (f.billno IS NULL OR TRIM(f.billno) = '' OR TRIM(p.billno) = TRIM(f.billno))
      AND (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(p.pgno) = TRIM(f.pgno))
      AND (
          f.itemname IS NULL OR TRIM(f.itemname) = ''
          OR LOWER(TRIM(p.itemname)) = LOWER(TRIM(f.itemname))
      )
),

lines AS (
    SELECT
        p.*,
        cn.catalog_names_agg,
        CASE
            WHEN rms.scoop_id IS NOT NULL THEN
                LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
                || '_' || LOWER(TRIM(rms.scoop_name))
                || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
            ELSE NULL
        END AS matched_scoop_name,
        LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
        rms.factor,
        rms.qty_in_grams,
        rms.qty_in_ml,
        rms.qty_in_piece,
        rms.version AS scoop_config_version,
        (
            rms.scoop_id IS NOT NULL
            AND rdu.destination_unit IS NOT NULL
            AND TRIM(rdu.destination_unit) <> ''
        ) AS scoop_join_ok
    FROM purchases p
    LEFT JOIN catalog_names cn ON cn.pgno = p.pgno
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = p.pgno
    LEFT JOIN public.raw_materials_in rmi
        ON TRIM(rmi.pg_no) = p.pgno
    LEFT JOIN public.raw_materials_scoop rms
        ON rms.scoop_id = rmi.scoop_id
       AND LOWER(TRIM(rms.status)) = 'active'
       AND LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
           || '_' || LOWER(TRIM(rms.scoop_name))
           || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
           = LOWER(TRIM(p.scoopin))
    LEFT JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = p.pgno
),

priced AS (
    SELECT
        l.*,
        CASE l.destination_unit
            WHEN 'gm' THEN COALESCE(l.qty_in_grams, l.factor, 1::numeric)
            WHEN 'ml' THEN COALESCE(l.qty_in_ml, l.factor, 1::numeric)
            WHEN 'piece' THEN COALESCE(l.qty_in_piece, l.factor, 1::numeric)
        END AS units_per_scoop
    FROM lines l
    WHERE l.scoop_join_ok
      AND l.destination_unit IN ('gm', 'ml', 'piece')
),

priced2 AS (
    SELECT
        p.*,
        (p.qty * p.units_per_scoop) AS base_qty,
        ROUND((p.itemtotal / NULLIF(p.qty * p.units_per_scoop, 0))::numeric, 4) AS calc_rate
    FROM priced p
    WHERE p.units_per_scoop IS NOT NULL AND p.units_per_scoop > 0
),

ranked AS (
    SELECT
        pr.*,
        ROW_NUMBER() OVER (
            PARTITION BY pr.pgno, pr.destination_unit
            ORDER BY pr.purchase_dt DESC NULLS LAST, pr.line_ts DESC NULLS LAST, pr.line_id DESC
        ) AS rn_dest
    FROM priced2 pr
),

priced_out AS (
    SELECT
        r.src,
        r.pgno AS "pgNo",
        r.catalog_names_agg,
        r.purchase_dt AS bill_dt,
        r.billno,
        r.vendor,
        r.itemname AS purchase_itemname,
        r.scoopin AS scoop_used_on_bill,
        r.qty,
        r.line_rate,
        r.itemtotal,
        r.scoop_join_ok,
        r.matched_scoop_name,
        r.destination_unit,
        r.factor,
        r.qty_in_grams,
        r.qty_in_ml,
        r.qty_in_piece,
        r.units_per_scoop,
        r.scoop_config_version,
        r.base_qty,
        CASE r.destination_unit
            WHEN 'gm' THEN 'ratepergram'
            WHEN 'ml' THEN 'rateperml'
            WHEN 'piece' THEN 'rateperpiece'
        END AS rate_column,
        r.calc_rate,
        (r.rn_dest = 1) AS is_latest_for_dest_unit,
        CASE WHEN r.rn_dest = 1 THEN 'Active' ELSE '' END AS "Active",
        sr.ratepergram AS stored_ratepergram,
        sr.rateperml AS stored_rateperml,
        sr.rateperpiece AS stored_rateperpiece,
        sr.based_on_billno AS stored_based_on_billno,
        sr.stored_comments
    FROM ranked r
    LEFT JOIN stored_rmc sr ON sr.pgno = r.pgno
),

unpriced_out AS (
    SELECT
        l.src,
        l.pgno AS "pgNo",
        l.catalog_names_agg,
        l.purchase_dt AS bill_dt,
        l.billno,
        l.vendor,
        l.itemname AS purchase_itemname,
        l.scoopin AS scoop_used_on_bill,
        l.qty,
        l.line_rate,
        l.itemtotal,
        l.scoop_join_ok,
        l.matched_scoop_name,
        l.destination_unit,
        l.factor,
        l.qty_in_grams,
        l.qty_in_ml,
        l.qty_in_piece,
        NULL::numeric AS units_per_scoop,
        l.scoop_config_version,
        NULL::numeric AS base_qty,
        NULL::text AS rate_column,
        NULL::numeric AS calc_rate,
        false AS is_latest_for_dest_unit,
        ''::text AS "Active",
        sr.ratepergram AS stored_ratepergram,
        sr.rateperml AS stored_rateperml,
        sr.rateperpiece AS stored_rateperpiece,
        sr.based_on_billno AS stored_based_on_billno,
        sr.stored_comments
    FROM lines l
    LEFT JOIN stored_rmc sr ON sr.pgno = l.pgno
    WHERE NOT l.scoop_join_ok
       OR l.destination_unit IS NULL
       OR l.destination_unit NOT IN ('gm', 'ml', 'piece')
),

all_rows AS (
    SELECT * FROM priced_out
    UNION ALL
    SELECT * FROM unpriced_out
)
SELECT a.*
FROM all_rows a
CROSS JOIN filter_params f
WHERE NOT COALESCE(f.active_only, false)
   OR TRIM(COALESCE(a."Active", '')) = 'Active'
ORDER BY a."pgNo", a.bill_dt DESC NULLS LAST, a.billno, a.scoop_used_on_bill;