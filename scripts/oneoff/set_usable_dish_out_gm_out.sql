-- ONE-OFF: usable-in-other-dish (current recipe version) dish_out → <name>_gm_out
-- Only when dishes_default_scoop_destination_unit is gm and a gm_out wire exists.
-- Dest not gm, or no gm_out wire: do not rewrite scoops; flag recipe_entries.comments.
-- Does not rewrite dish_cost_lines — run Calculate cost after.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/set_usable_dish_out_gm_out.sql

BEGIN;

CREATE TEMP TABLE _usable_dish_out ON COMMIT DROP AS
SELECT
    re.id AS recipe_entry_id,
    UPPER(TRIM(re.dishcode)) AS dish_code,
    TRIM(re.dishname) AS dishname,
    LOWER(TRIM(COALESCE(NULLIF(TRIM(ddu.destination_unit), ''), 'gm'))) AS dest_unit,
    w.wire AS gm_out_wire,
    w.scoop_id AS gm_out_scoop_id
FROM public.recipe_entries re
INNER JOIN public.item_versions iv
    ON iv.item_type = 'dishes'
   AND UPPER(TRIM(iv.item_code)) = UPPER(TRIM(re.dishcode))
   AND re.version = iv.version
LEFT JOIN public.dishes_default_scoop_destination_unit ddu
    ON UPPER(TRIM(ddu.dish_code)) = UPPER(TRIM(re.dishcode))
LEFT JOIN LATERAL (
    SELECT DISTINCT ON (UPPER(TRIM(vw.dish_code)))
        vw.wire,
        vw.scoop_id
    FROM public.v_dishes_scoop_lookup_wires vw
    WHERE UPPER(TRIM(vw.dish_code)) = UPPER(TRIM(re.dishcode))
      AND vw.lookup_key = 'out'
      AND LOWER(TRIM(vw.scoop_core)) = 'gm'
      AND LOWER(TRIM(COALESCE(vw.status, 'active'))) = 'active'
      AND NULLIF(TRIM(vw.wire), '') IS NOT NULL
    ORDER BY UPPER(TRIM(vw.dish_code)), vw.version DESC NULLS LAST, vw.scoop_id DESC
) w ON true
WHERE LOWER(TRIM(re.reciepeitemname)) = 'dish_out'
  AND COALESCE(re.is_usable_in_other_dish, false) = true;

UPDATE public.recipe_entries re
SET
    comments = CASE
        WHEN re.comments ~* '\\[DEST_UNIT' THEN re.comments
        ELSE NULLIF(
            CONCAT_WS(
                ' | ',
                NULLIF(TRIM(re.comments), ''),
                CASE
                    WHEN u.dest_unit IS DISTINCT FROM 'gm'
                        THEN '[DEST_UNIT dest=' || COALESCE(u.dest_unit, '?') || ' — skipped gm_out]'
                    WHEN u.gm_out_wire IS NULL
                        THEN '[DEST_UNIT dest=gm — no gm_out wire]'
                    ELSE NULL
                END
            ),
            ''
        )
    END,
    last_updated_at = CURRENT_TIMESTAMP
FROM _usable_dish_out u
WHERE re.id = u.recipe_entry_id
  AND (
        u.dest_unit IS DISTINCT FROM 'gm'
     OR u.gm_out_wire IS NULL
  );

UPDATE public.recipe_entries re
SET
    receipescoop = u.gm_out_wire,
    usable_processed_scoop = u.gm_out_wire,
    scoop_id = u.gm_out_scoop_id,
    last_updated_at = CURRENT_TIMESTAMP
FROM _usable_dish_out u
WHERE re.id = u.recipe_entry_id
  AND u.dest_unit = 'gm'
  AND u.gm_out_wire IS NOT NULL
  AND (
        re.receipescoop IS DISTINCT FROM u.gm_out_wire
     OR re.usable_processed_scoop IS DISTINCT FROM u.gm_out_wire
     OR re.scoop_id IS DISTINCT FROM u.gm_out_scoop_id
  );

SELECT
    'flagged'::text AS kind,
    u.dish_code,
    u.dishname,
    u.dest_unit,
    u.gm_out_wire,
    TRIM(re.comments) AS comments
FROM _usable_dish_out u
INNER JOIN public.recipe_entries re ON re.id = u.recipe_entry_id
WHERE u.dest_unit IS DISTINCT FROM 'gm'
   OR u.gm_out_wire IS NULL
ORDER BY u.dish_code;

SELECT
    'updated_or_ok'::text AS kind,
    u.dish_code,
    u.dishname,
    u.dest_unit,
    TRIM(re.receipescoop) AS receipescoop,
    TRIM(re.usable_processed_scoop) AS usable_processed_scoop,
    re.scoop_id
FROM _usable_dish_out u
INNER JOIN public.recipe_entries re ON re.id = u.recipe_entry_id
WHERE u.dest_unit = 'gm'
  AND u.gm_out_wire IS NOT NULL
ORDER BY u.dish_code;

COMMIT;
