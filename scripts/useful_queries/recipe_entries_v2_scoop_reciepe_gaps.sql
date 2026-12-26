-- =============================================================================
-- recipe_entries (_reciepe wires, raw-material rows) vs raw_materials_scoop + reciepe
-- =============================================================================
-- Latest recipe version per dishcode only. Excludes meta rows (dish_out, totals)
-- and processed-only lines (pgNo not on raw_materials). Dish scoops stay on scoop_config.
--
-- UI: raw_material_scoop_fix_recipe_scoop.html (Fix recipe → Recipe Maker tab)
--   index.html?tab=recipe&dishCode=…&dishName=…&pgNo=…
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/recipe_entries_v2_scoop_reciepe_gaps.sql
-- =============================================================================

WITH filter_params AS (
    SELECT
        NULL::text AS dishname,
        NULL::text AS dishcode,
        NULL::text AS pgno,
        true AS problems_only
),

lines AS (
    SELECT
        r.id AS recipe_entry_id,
        TRIM(r.dishname) AS dishname,
        TRIM(r.dishcode) AS dishcode,
        TRIM(r.reciepeitemname) AS ingredient_itemname,
        TRIM(r."pgNo") AS pgno,
        TRIM(r.receipescoop) AS scoop_used_on_recipe,
        r.qty,
        r.version AS recipe_version
    FROM public.recipe_entries r
    CROSS JOIN filter_params f
    WHERE TRIM(COALESCE(r.receipescoop, '')) <> ''
      AND TRIM(r.receipescoop) ~* '_reciepe(\_|$)'
      AND LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) NOT IN (
          'dish_out', 'totalingredientsqty', 'totalprocessedqty'
      )
      AND EXISTS (
          SELECT 1
          FROM public.raw_materials rm
          WHERE TRIM(rm."pgNo") = TRIM(r."pgNo")
      )
      AND r.version = COALESCE(
          (
              SELECT iv.version
              FROM public.item_versions iv
              WHERE iv.item_type = 'dishes'
                AND iv.item_code = UPPER(TRIM(r.dishcode))
              LIMIT 1
          ),
          (
              SELECT MAX(sub.version)
              FROM public.recipe_entries sub
              WHERE UPPER(TRIM(sub.dishcode)) = UPPER(TRIM(r.dishcode))
          ),
          1
      )
      AND (f.dishname IS NULL OR TRIM(f.dishname) = '' OR TRIM(r.dishname) = TRIM(f.dishname))
      AND (f.dishcode IS NULL OR TRIM(f.dishcode) = '' OR UPPER(TRIM(r.dishcode)) = UPPER(TRIM(f.dishcode)))
      AND (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(r."pgNo") = TRIM(f.pgno))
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
            l.scoop_used_on_recipe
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
            FROM public.raw_materials_reciepe rec
            WHERE rec.pg_no = l.pgno
              AND rec.scoop_id = s.scoop_id
        ) AS has_raw_materials_reciepe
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
            l.scoop_used_on_recipe
        )
       AND LOWER(TRIM(s.status)) = 'active'
),

flagged AS (
    SELECT
        e.*,
        CASE
            WHEN e.parsed_core_key IS NULL THEN 'cannot_parse_core_key'
            WHEN e.v2_scoop_id IS NULL THEN 'no_active_v2_scoop_for_core'
            WHEN NOT e.has_raw_materials_reciepe THEN 'missing_raw_materials_reciepe'
            ELSE NULL
        END AS gap_reason
    FROM enriched e
)

SELECT
    f.dishname,
    f.dishcode,
    f.pgno AS "pgNo",
    f.ingredient_itemname,
    f.scoop_catalog_name,
    f.scoop_used_on_recipe,
    f.parsed_core_key,
    f.v2_active_core_keys,
    f.v2_scoop_id,
    f.has_raw_materials_reciepe,
    f.gap_reason,
    f.qty,
    f.recipe_version,
    f.recipe_entry_id
FROM flagged f
CROSS JOIN filter_params fp
WHERE (
    NOT fp.problems_only
    OR f.gap_reason IS NOT NULL
)
ORDER BY f.dishname NULLS LAST, f.dishcode, f.pgno, f.recipe_entry_id;