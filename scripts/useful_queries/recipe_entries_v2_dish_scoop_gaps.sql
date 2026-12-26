-- =============================================================================
-- recipe_entries (dish / processed lines) vs dishes_scoop + dishes_reciepe / dishes_out
-- =============================================================================
-- Latest recipe version per dishcode. Raw-material pgNo rows are excluded
-- (those stay on raw_material_scoop_fix_recipe_scoop.html).
-- Includes processed ingredients (pgNo = dish_code) and dish_out rows.
-- dish_out with is_usable_in_other_dish: scoop is usable_processed_scoop
-- (else receipescoop) and must have dishes_out (Recipe Maker “Usable in other dish”).
--
-- UI: dish_scoop_fix_recipe_scoop.html (Fix recipe → Recipe Maker tab)
--   index.html?tab=recipe&dishCode=…&dishName=…&pgNo=…
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/recipe_entries_v2_dish_scoop_gaps.sql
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
        COALESCE(
            CASE
                WHEN LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                    THEN NULLIF(TRIM(r.usable_processed_scoop), '')
                ELSE NULL
            END,
            NULLIF(TRIM(r.receipescoop), '')
        ) AS scoop_used_on_recipe,
        COALESCE(r.is_usable_in_other_dish, false) AS is_usable_in_other_dish,
        TRIM(r.usable_processed_scoop) AS usable_processed_scoop,
        CASE
            WHEN LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                 AND COALESCE(r.is_usable_in_other_dish, false)
                THEN 'dish_out_usable_processed'
            WHEN LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                THEN 'dish_out'
            ELSE 'processed_ingredient'
        END AS line_kind,
        r.qty,
        r.qty_of_scoops,
        r.version AS recipe_version,
        CASE
            WHEN LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                THEN TRIM(r.dishcode)
            ELSE TRIM(r."pgNo")
        END AS ingredient_dish_code
    FROM public.recipe_entries r
    CROSS JOIN filter_params f
    WHERE (
            TRIM(COALESCE(
                CASE
                    WHEN LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                        THEN NULLIF(TRIM(r.usable_processed_scoop), '')
                    ELSE NULL
                END,
                r.receipescoop,
                ''
            )) <> ''
            OR (
                LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
                AND COALESCE(r.is_usable_in_other_dish, false)
            )
          )
      AND LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) NOT IN (
          'totalingredientsqty', 'totalprocessedqty'
      )
      AND (
            LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
            OR EXISTS (
                SELECT 1
                FROM public.dishes d
                WHERE TRIM(d.dish_code) = TRIM(r."pgNo")
            )
          )
      AND NOT EXISTS (
          SELECT 1
          FROM public.raw_materials rm
          WHERE TRIM(rm."pgNo") = TRIM(r."pgNo")
            AND LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) <> 'dish_out'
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
      AND (
          f.pgno IS NULL OR TRIM(f.pgno) = ''
          OR TRIM(r."pgNo") = TRIM(f.pgno)
          OR (
              LOWER(TRIM(COALESCE(r.reciepeitemname, ''))) = 'dish_out'
              AND TRIM(r.dishcode) = TRIM(f.pgno)
          )
      )
),

enriched AS (
    SELECT
        l.*,
        COALESCE(
            NULLIF(TRIM(ddu.selected_scoop_name), ''),
            (SELECT TRIM(d.dish_name)
             FROM public.dishes d
             WHERE TRIM(d.dish_code) = l.ingredient_dish_code
             ORDER BY d.last_updated_at DESC NULLS LAST, d.id DESC
             LIMIT 1)
        ) AS scoop_catalog_name,
        public.scoop_wire_core_key(
            COALESCE(
                NULLIF(TRIM(ddu.selected_scoop_name), ''),
                (SELECT TRIM(d.dish_name)
                 FROM public.dishes d
                 WHERE TRIM(d.dish_code) = l.ingredient_dish_code
                 ORDER BY d.last_updated_at DESC NULLS LAST, d.id DESC
                 LIMIT 1)
            ),
            l.scoop_used_on_recipe
        ) AS parsed_core_key,
        (
            SELECT string_agg(TRIM(s.scoop_name), ', ' ORDER BY TRIM(s.scoop_name))
            FROM public.dishes_scoop s
            WHERE TRIM(s.scoop_item_id) = l.ingredient_dish_code
              AND LOWER(TRIM(s.status)) = 'active'
        ) AS v2_active_core_keys,
        s.scoop_id AS v2_scoop_id,
        CASE
            WHEN l.line_kind = 'dish_out_usable_processed' THEN EXISTS (
                SELECT 1 FROM public.dishes_out dout
                WHERE dout.scoop_id = s.scoop_id
                  AND TRIM(dout.dish_code) = l.ingredient_dish_code
            )
            WHEN l.scoop_used_on_recipe ~* '_reciepe(\_|$)' THEN EXISTS (
                SELECT 1 FROM public.dishes_reciepe dr
                WHERE dr.scoop_id = s.scoop_id
                  AND TRIM(dr.dish_code) = l.ingredient_dish_code
            )
            ELSE EXISTS (
                SELECT 1 FROM public.dishes_out dout
                WHERE dout.scoop_id = s.scoop_id
                  AND TRIM(dout.dish_code) = l.ingredient_dish_code
            )
        END AS has_dish_context_lookup
    FROM lines l
    LEFT JOIN public.dishes_default_scoop_destination_unit ddu
        ON TRIM(ddu.dish_code) = l.ingredient_dish_code
    LEFT JOIN public.dishes_scoop s
        ON TRIM(s.scoop_item_id) = l.ingredient_dish_code
       AND TRIM(s.scoop_name) = public.scoop_wire_core_key(
            COALESCE(
                NULLIF(TRIM(ddu.selected_scoop_name), ''),
                (SELECT TRIM(d.dish_name)
                 FROM public.dishes d
                 WHERE TRIM(d.dish_code) = l.ingredient_dish_code
                 ORDER BY d.last_updated_at DESC NULLS LAST, d.id DESC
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
            WHEN e.line_kind = 'dish_out_usable_processed'
                 AND (e.scoop_used_on_recipe IS NULL OR TRIM(e.scoop_used_on_recipe) = '')
                THEN 'missing_usable_processed_scoop'
            WHEN e.ingredient_dish_code IS NULL OR TRIM(e.ingredient_dish_code) = ''
                THEN 'missing_dish_code'
            WHEN NOT EXISTS (
                SELECT 1 FROM public.dishes_default_scoop_destination_unit ddu2
                WHERE TRIM(ddu2.dish_code) = e.ingredient_dish_code
            ) THEN 'missing_dishes_default_scoop'
            WHEN e.parsed_core_key IS NULL THEN 'cannot_parse_core_key'
            WHEN e.v2_scoop_id IS NULL THEN 'no_active_v2_scoop_for_core'
            WHEN NOT e.has_dish_context_lookup
                 AND e.line_kind = 'dish_out_usable_processed'
                THEN 'missing_dishes_out'
            WHEN NOT e.has_dish_context_lookup THEN 'missing_dishes_reciepe_or_out'
            ELSE NULL
        END AS gap_reason
    FROM enriched e
)

SELECT
    f.dishname,
    f.dishcode,
    f.pgno AS "pgNo",
    f.ingredient_dish_code,
    f.ingredient_itemname,
    f.line_kind,
    f.is_usable_in_other_dish,
    f.usable_processed_scoop,
    f.scoop_catalog_name,
    f.scoop_used_on_recipe,
    f.parsed_core_key,
    f.v2_active_core_keys,
    f.v2_scoop_id,
    f.has_dish_context_lookup,
    f.gap_reason,
    f.qty,
    f.qty_of_scoops,
    f.recipe_version,
    f.recipe_entry_id
FROM flagged f
CROSS JOIN filter_params fp
WHERE (
    NOT fp.problems_only
    OR f.gap_reason IS NOT NULL
)
ORDER BY f.dishname NULLS LAST, f.dishcode, f.pgno, f.recipe_entry_id;
