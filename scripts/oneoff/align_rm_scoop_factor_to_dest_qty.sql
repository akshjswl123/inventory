-- ONE-OFF: kg cores only — set factor = dest qty (qty_in_grams for dest gm = 1000).
-- Import from scoop_config left kg factor=1 with qty_in_grams=1000.
--
-- TODO: pkt factor vs dest qty (often factor=1, qty_in_grams=500) — fix manually.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/align_rm_scoop_factor_to_dest_qty.sql

BEGIN;

UPDATE public.raw_materials_scoop s
SET
    factor = CASE LOWER(TRIM(d.destination_unit))
        WHEN 'gm' THEN s.qty_in_grams
        WHEN 'ml' THEN s.qty_in_ml
        WHEN 'piece' THEN s.qty_in_piece
    END,
    last_updated_at = CURRENT_TIMESTAMP
FROM public.raw_materials_destination_unit d
WHERE TRIM(d.pg_no) = TRIM(s.scoop_item_id)
  AND LOWER(TRIM(s.status)) = 'active'
  AND LOWER(TRIM(s.scoop_name)) = 'kg'
  AND CASE LOWER(TRIM(d.destination_unit))
        WHEN 'gm' THEN s.qty_in_grams
        WHEN 'ml' THEN s.qty_in_ml
        WHEN 'piece' THEN s.qty_in_piece
      END IS NOT NULL
  AND s.factor IS DISTINCT FROM CASE LOWER(TRIM(d.destination_unit))
        WHEN 'gm' THEN s.qty_in_grams
        WHEN 'ml' THEN s.qty_in_ml
        WHEN 'piece' THEN s.qty_in_piece
      END;

COMMIT;
