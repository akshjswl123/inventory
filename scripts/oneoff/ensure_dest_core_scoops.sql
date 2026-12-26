-- Dest-unit cores on raw_materials_scoop: gm / ml / piece matching
-- raw_materials_destination_unit only. Pack cores (pkt, tin, …) stay.
-- Lookups: _in, _out, _reciepe. Then rewrite latest recipe dest-unit wires + scoop_id.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/ensure_dest_core_scoops.sql

INSERT INTO public.raw_materials_scoop (
    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
    qty_in_grams, qty_in_ml, qty_in_piece, comments
)
SELECT
    TRIM(d.pg_no),
    COALESCE(
        NULLIF(TRIM(rss.selected_scoop_name), ''),
        (
            SELECT TRIM(rm.itemname)
            FROM public.raw_materials rm
            WHERE TRIM(rm."pgNo") = TRIM(d.pg_no)
            ORDER BY rm.itemname
            LIMIT 1
        )
    ),
    LOWER(TRIM(d.destination_unit)),
    1,
    1,
    'active',
    CASE WHEN LOWER(TRIM(d.destination_unit)) = 'gm' THEN 1 ELSE NULL END,
    CASE WHEN LOWER(TRIM(d.destination_unit)) = 'ml' THEN 1 ELSE NULL END,
    CASE WHEN LOWER(TRIM(d.destination_unit)) = 'piece' THEN 1 ELSE NULL END,
    'dest ' || LOWER(TRIM(d.destination_unit)) || ' core (ensure_dest_core_scoops)'
FROM public.raw_materials_destination_unit d
LEFT JOIN public.raw_material_selected_scoop rss
    ON TRIM(rss.pg_no_or_dishcode) = TRIM(d.pg_no)
WHERE LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
  AND NOT EXISTS (
      SELECT 1
      FROM public.raw_materials_scoop s
      WHERE TRIM(s.scoop_item_id) = TRIM(d.pg_no)
        AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(d.destination_unit))
        AND LOWER(TRIM(s.status)) = 'active'
  )
  AND COALESCE(
        NULLIF(TRIM(rss.selected_scoop_name), ''),
        (
            SELECT TRIM(rm.itemname)
            FROM public.raw_materials rm
            WHERE TRIM(rm."pgNo") = TRIM(d.pg_no)
            ORDER BY rm.itemname
            LIMIT 1
        )
      ) IS NOT NULL
ON CONFLICT (scoop_item_id, scoop_name, version) DO NOTHING;

INSERT INTO public.raw_materials_in (pg_no, scoop_id, suffix)
SELECT TRIM(s.scoop_item_id), s.scoop_id, '_in'
FROM public.raw_materials_scoop s
INNER JOIN public.raw_materials_destination_unit d
    ON TRIM(d.pg_no) = TRIM(s.scoop_item_id)
WHERE LOWER(TRIM(s.status)) = 'active'
  AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(d.destination_unit))
  AND LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
ON CONFLICT (pg_no, scoop_id) DO NOTHING;

INSERT INTO public.raw_materials_out (pg_no, scoop_id, suffix)
SELECT TRIM(s.scoop_item_id), s.scoop_id, '_out'
FROM public.raw_materials_scoop s
INNER JOIN public.raw_materials_destination_unit d
    ON TRIM(d.pg_no) = TRIM(s.scoop_item_id)
WHERE LOWER(TRIM(s.status)) = 'active'
  AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(d.destination_unit))
  AND LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
ON CONFLICT (pg_no, scoop_id) DO NOTHING;

INSERT INTO public.raw_materials_reciepe (pg_no, scoop_id, suffix)
SELECT TRIM(s.scoop_item_id), s.scoop_id, '_reciepe'
FROM public.raw_materials_scoop s
INNER JOIN public.raw_materials_destination_unit d
    ON TRIM(d.pg_no) = TRIM(s.scoop_item_id)
WHERE LOWER(TRIM(s.status)) = 'active'
  AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(d.destination_unit))
  AND LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
ON CONFLICT (pg_no, scoop_id) DO NOTHING;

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
    INNER JOIN public.raw_materials_reciepe rmr ON rmr.scoop_id = s.scoop_id
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(s.scoop_item_id)
    WHERE LOWER(TRIM(s.status)) = 'active'
      AND LOWER(TRIM(d.destination_unit)) IN ('gm', 'ml', 'piece')
)
UPDATE public.recipe_entries re
SET
    scoop_id = w.scoop_id,
    receipescoop = w.wire
FROM dest_wire w
WHERE TRIM(re."pgNo") = w.pgno
  AND TRIM(re.receipescoop) ~* ('_' || w.dest_core || '_reciepe$')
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
  );
