-- =============================================================================
-- inventory_out_items (_out wires) vs raw_materials_scoop + raw_materials_out (v2)
-- =============================================================================
-- Lists issuance lines whose scoop_out does not resolve to an active v2 core key
-- with a raw_materials_out lookup row.
--
-- UI: raw_material_scoop_fix_out_scoop.html (Fix out → Inventory Out tab)
--   index.html?tab=out&outId=…&dt=YYYY-MM-DD&category=…&pgNo=…
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/inventory_out_v2_scoop_out_gaps.sql
-- =============================================================================

WITH filter_params AS (
    SELECT
        NULL::date AS dt,
        NULL::text AS category,
        NULL::text AS pgno,
        NULL::bigint AS inventory_out_id,
        true AS problems_only
),

lines AS (
    SELECT
        io.id AS inventory_out_id,
        io.dt AS out_dt,
        io.tm AS out_tm,
        io.category,
        ioi.id AS inventory_out_item_id,
        TRIM(ioi.pgno) AS pgno,
        TRIM(ioi.itemname) AS itemname,
        TRIM(ioi.scoop_out) AS scoop_used_on_out,
        ioi.qty
    FROM public.inventory_out_items ioi
    INNER JOIN public.inventory_out io ON io.id = ioi.inventory_out_id
    CROSS JOIN filter_params f
    WHERE TRIM(COALESCE(ioi.scoop_out, '')) <> ''
      AND TRIM(ioi.scoop_out) ~* '_out(\_|$)'
      AND (f.dt IS NULL OR io.dt = f.dt)
      AND (f.category IS NULL OR TRIM(f.category) = '' OR TRIM(io.category) = TRIM(f.category))
      AND (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(ioi.pgno) = TRIM(f.pgno))
      AND (f.inventory_out_id IS NULL OR io.id = f.inventory_out_id)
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
            l.scoop_used_on_out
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
            FROM public.raw_materials_out o
            WHERE o.pg_no = l.pgno
              AND o.scoop_id = s.scoop_id
        ) AS has_raw_materials_out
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
            l.scoop_used_on_out
        )
       AND LOWER(TRIM(s.status)) = 'active'
),

flagged AS (
    SELECT
        e.*,
        CASE
            WHEN e.parsed_core_key IS NULL THEN 'cannot_parse_core_key'
            WHEN e.v2_scoop_id IS NULL THEN 'no_active_v2_scoop_for_core'
            WHEN NOT e.has_raw_materials_out THEN 'missing_raw_materials_out'
            ELSE NULL
        END AS gap_reason
    FROM enriched e
)

SELECT
    f.inventory_out_id,
    f.out_dt,
    f.out_tm,
    f.category,
    f.pgno AS "pgNo",
    f.itemname,
    f.scoop_catalog_name,
    f.scoop_used_on_out,
    f.parsed_core_key,
    f.v2_active_core_keys,
    f.v2_scoop_id,
    f.has_raw_materials_out,
    f.gap_reason,
    f.qty,
    f.inventory_out_item_id
FROM flagged f
CROSS JOIN filter_params fp
WHERE (
    NOT fp.problems_only
    OR f.gap_reason IS NOT NULL
)
ORDER BY f.out_dt DESC NULLS LAST, f.inventory_out_id, f.pgno, f.inventory_out_item_id;