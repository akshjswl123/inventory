-- ONE-OFF: latest recipes whose _reciepe core is gm/ml/piece but dest unit is
-- a different gm/ml/piece. Rewrite wire + scoop_id onto the dest core.
-- Example: oil tin_gm_reciepe → oil tin_ml_reciepe (dest = ml).
--
-- Does not touch kg / ltr / pkt / tin / bottle (user fix). Qty unchanged.
-- Pack cores are not created or deleted.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/rewrite_recipe_dest_unit_gm_ml_piece.sql

BEGIN;

WITH dest_wire AS (
    SELECT
        TRIM(s.scoop_item_id) AS pgno,
        LOWER(TRIM(s.scoop_name)) AS dest_core,
        s.scoop_id,
        LOWER(TRIM(
            COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), s.scoop_item_name)
            || '_' || LOWER(TRIM(s.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe')
        )) AS wire
    FROM public.raw_materials_scoop s
    INNER JOIN public.raw_materials_destination_unit d
        ON TRIM(d.pg_no) = TRIM(s.scoop_item_id)
       AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(d.destination_unit))
    INNER JOIN public.raw_materials_reciepe rmr
        ON rmr.scoop_id = s.scoop_id
       AND TRIM(rmr.pg_no) = TRIM(s.scoop_item_id)
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(s.scoop_item_id)
    WHERE LOWER(TRIM(s.status)) = 'active'
      AND LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
      AND NULLIF(
            TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), s.scoop_item_name)),
            ''
          ) IS NOT NULL
),
updated AS (
    UPDATE public.recipe_entries re
    SET
        scoop_id = w.scoop_id,
        receipescoop = w.wire
    FROM dest_wire w
    WHERE TRIM(re."pgNo") = w.pgno
      AND EXISTS (
          SELECT 1
          FROM public.raw_materials rm
          WHERE TRIM(rm."pgNo") = TRIM(re."pgNo")
      )
      AND LOWER(TRIM(COALESCE(re.reciepeitemname, ''))) NOT IN (
          'dish_out', 'totalingredientsqty', 'totalprocessedqty'
      )
      AND LOWER(TRIM(re.receipescoop)) ~ '_(gm|ml|piece)_reciepe$'
      AND LOWER(TRIM(re.receipescoop)) !~ ('_' || w.dest_core || '_reciepe$')
      AND re.version = COALESCE(
          (
              SELECT iv.version
              FROM public.item_versions iv
              WHERE iv.item_type = 'dishes'
                AND iv.item_code = UPPER(TRIM(re.dishcode))
              LIMIT 1
          ),
          (
              SELECT MAX(sub.version)
              FROM public.recipe_entries sub
              WHERE UPPER(TRIM(sub.dishcode)) = UPPER(TRIM(re.dishcode))
          ),
          1
      )
    RETURNING re.id, TRIM(re."pgNo") AS pgno, re.receipescoop
)
SELECT COUNT(*) AS rows_rewritten, COUNT(DISTINCT pgno) AS pgs
FROM updated;

COMMIT;
