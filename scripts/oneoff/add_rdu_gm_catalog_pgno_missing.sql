-- ONE-OFF: insert raw_materials_destination_unit rows (destination_unit = gm) for catalog
-- pgNos that exist in raw_materials but have no RDU row.
--
-- Does not modify scoop_config or raw_materials.
-- Re-run safe: only inserts missing pg_no (ON CONFLICT DO NOTHING).
--
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/add_rdu_gm_catalog_pgno_missing.sql

BEGIN;

WITH scoop_ver AS (
    SELECT LOWER(TRIM(iv.item_code)) AS scoop_key, iv.version
    FROM public.item_versions iv
    WHERE iv.item_type = 'scoop_config'
),
gm_scoop AS (
    SELECT
        TRIM(sc.scoop_item_id) AS pg_no_trim,
        sc.factor,
        sc.conversion_chain,
        ROW_NUMBER() OVER (
            PARTITION BY TRIM(sc.scoop_item_id)
            ORDER BY COALESCE(sc.factor, 0) DESC, sc.id DESC
        ) AS rn
    FROM public.scoop_config sc
    INNER JOIN scoop_ver sv
        ON sv.scoop_key = LOWER(TRIM(sc.scoop_name))
       AND sc.version = sv.version
    WHERE COALESCE(sc.unused, false) = false
      AND sc.scoop_item_id IS NOT NULL
      AND TRIM(sc.scoop_item_id) <> ''
      AND LOWER(TRIM(sc.destination_unit)) = 'gm'
),
catalog_missing AS (
    SELECT DISTINCT ON (TRIM(rm."pgNo"))
        rm."pgNo" AS pg_no,
        TRIM(rm."pgNo") AS pg_no_trim
    FROM public.raw_materials rm
    WHERE rm."pgNo" IS NOT NULL
      AND TRIM(rm."pgNo") <> ''
      AND NOT EXISTS (
          SELECT 1
          FROM public.raw_materials_destination_unit rdu
          WHERE TRIM(rdu.pg_no) = TRIM(rm."pgNo")
      )
    ORDER BY TRIM(rm."pgNo"), rm.itemname
),
to_insert AS (
    SELECT
        c.pg_no,
        'gm'::text AS destination_unit,
        CASE
            WHEN gs.conversion_chain IS NOT NULL
                 AND TRIM(gs.conversion_chain) <> ''
                 AND POSITION(':' IN TRIM(gs.conversion_chain)) > 0
                THEN LOWER(SPLIT_PART(TRIM(gs.conversion_chain), ':', 1))
            ELSE NULL
        END AS purchase_unit,
        NULLIF(gs.factor, 0) AS scoop_factor,
        NULLIF(TRIM(gs.conversion_chain), '') AS conversion_chain
    FROM catalog_missing c
    LEFT JOIN gm_scoop gs
        ON gs.pg_no_trim = c.pg_no_trim
       AND gs.rn = 1
)
INSERT INTO public.raw_materials_destination_unit (
    pg_no,
    destination_unit,
    purchase_unit,
    scoop_factor,
    conversion_chain,
    source
)
SELECT
    t.pg_no,
    t.destination_unit,
    t.purchase_unit,
    t.scoop_factor,
    t.conversion_chain,
    'oneoff:add_rdu_gm_catalog_pgno_missing.sql'
FROM to_insert t
ON CONFLICT (pg_no) DO NOTHING;

-- RDU rows 114 / 118 / 71C (no raw_materials pgNo): force destination_unit = gm if not already
UPDATE public.raw_materials_destination_unit
SET destination_unit = 'gm'
WHERE TRIM(pg_no) IN ('114', '118', '71C')
  AND LOWER(TRIM(destination_unit)) IS DISTINCT FROM 'gm';

COMMIT;

SELECT pg_no, destination_unit, purchase_unit, scoop_factor, conversion_chain, source
FROM public.raw_materials_destination_unit
WHERE source = 'oneoff:add_rdu_gm_catalog_pgno_missing.sql'
   OR TRIM(pg_no) IN ('114', '118', '71C')
ORDER BY pg_no;