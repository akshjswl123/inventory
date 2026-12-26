-- ONE-OFF (optional): set raw_materials_scoop.scoop_item_name from raw_material_selected_scoop
-- per pgNo. Bill In/Out pickers already use selected_scoop at fetch time (rmScoopBillIn.js).
-- Run only if you want v2 scoop master rows to match selected name in raw_materials_scoop.html.
--
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/align_raw_materials_scoop_item_name_from_selected_scoop.sql

BEGIN;

UPDATE public.raw_materials_scoop s
SET scoop_item_name = TRIM(rss.selected_scoop_name),
    last_updated_at = CURRENT_TIMESTAMP
FROM public.raw_material_selected_scoop rss
WHERE TRIM(rss.pg_no_or_dishcode) = TRIM(s.scoop_item_id)
  AND NULLIF(TRIM(rss.selected_scoop_name), '') IS NOT NULL
  AND TRIM(s.scoop_item_name) IS DISTINCT FROM TRIM(rss.selected_scoop_name);

COMMIT;