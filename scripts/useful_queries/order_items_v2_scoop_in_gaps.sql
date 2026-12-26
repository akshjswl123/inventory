-- =============================================================================
-- order_items (_in wires) vs raw_materials_scoop + raw_materials_in (v2)
-- =============================================================================
-- Lists purchase bill lines whose scoopin does not resolve to an active v2
-- core key with a raw_materials_in lookup row.
--
-- UI: raw_material_scoop_fix_bill_scoop.html (Fix bill → Inventory In tab)
--   index.html?tab=in&billNo=…&dt=YYYY-MM-DD&pgNo=…
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/order_items_v2_scoop_in_gaps.sql
-- =============================================================================

WITH filter_params AS (
    SELECT
        NULL::text AS billno,
        NULL::text AS pgno,
        true AS problems_only
),

lines AS (
    SELECT
        o.billno,
        o.dt AS bill_dt,
        o.vendor,
        oi.id AS order_item_id,
        TRIM(oi.pgno) AS pgno,
        TRIM(oi.itemname) AS purchase_itemname,
        TRIM(oi.scoopin) AS scoop_used_on_bill,
        oi.qty,
        oi.itemtotal
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    CROSS JOIN filter_params f
    WHERE TRIM(COALESCE(oi.scoopin, '')) <> ''
      AND TRIM(oi.scoopin) ~* '_in(\_|$)'
      AND (f.billno IS NULL OR TRIM(f.billno) = '' OR TRIM(o.billno) = TRIM(f.billno))
      AND (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(oi.pgno) = TRIM(f.pgno))
),

enriched AS (
    SELECT
        l.*,
        COALESCE(
            NULLIF(TRIM(rss.selected_scoop_name), ''),
            (SELECT TRIM(rm.itemname)
             FROM public.raw_materials rm
             WHERE TRIM(rm."pgNo") = l.pgno
             ORDER BY rm.itemname
             LIMIT 1)
        ) AS scoop_catalog_name,
        public.scoop_wire_core_key(
            COALESCE(
                NULLIF(TRIM(rss.selected_scoop_name), ''),
                (SELECT TRIM(rm.itemname)
                 FROM public.raw_materials rm
                 WHERE TRIM(rm."pgNo") = l.pgno
                 ORDER BY rm.itemname
                 LIMIT 1)
            ),
            l.scoop_used_on_bill
        ) AS parsed_core_key,
        (
            SELECT STRING_AGG(DISTINCT TRIM(s.scoop_name), ', ' ORDER BY TRIM(s.scoop_name))
            FROM public.raw_materials_scoop s
            WHERE TRIM(s.scoop_item_id) = l.pgno
              AND LOWER(TRIM(s.status)) = 'active'
        ) AS v2_active_core_keys,
        s.scoop_id AS v2_scoop_id,
        EXISTS (
            SELECT 1
            FROM public.raw_materials_in i
            WHERE i.pg_no = l.pgno
              AND i.scoop_id = s.scoop_id
        ) AS has_raw_materials_in
    FROM lines l
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = l.pgno
    LEFT JOIN public.raw_materials_scoop s
        ON TRIM(s.scoop_item_id) = l.pgno
       AND TRIM(s.scoop_name) = public.scoop_wire_core_key(
            COALESCE(
                NULLIF(TRIM(rss.selected_scoop_name), ''),
                (SELECT TRIM(rm.itemname)
                 FROM public.raw_materials rm
                 WHERE TRIM(rm."pgNo") = l.pgno
                 ORDER BY rm.itemname
                 LIMIT 1)
            ),
            l.scoop_used_on_bill
        )
       AND LOWER(TRIM(s.status)) = 'active'
),

flagged AS (
    SELECT
        e.*,
        CASE
            WHEN e.parsed_core_key IS NULL THEN 'cannot_parse_core_key'
            WHEN e.v2_scoop_id IS NULL THEN 'no_active_v2_scoop_for_core'
            WHEN NOT e.has_raw_materials_in THEN 'missing_raw_materials_in'
            ELSE NULL
        END AS gap_reason
    FROM enriched e
)

SELECT
    f.billno,
    f.bill_dt,
    f.vendor,
    f.pgno AS "pgNo",
    f.purchase_itemname,
    f.scoop_catalog_name,
    f.scoop_used_on_bill,
    f.parsed_core_key,
    f.v2_active_core_keys,
    f.v2_scoop_id,
    f.has_raw_materials_in,
    f.gap_reason,
    f.qty,
    f.itemtotal,
    f.order_item_id
FROM flagged f
CROSS JOIN filter_params fp
WHERE (
    NOT fp.problems_only
    OR f.gap_reason IS NOT NULL
)
ORDER BY f.bill_dt DESC NULLS LAST, f.billno, f.pgno, f.order_item_id;