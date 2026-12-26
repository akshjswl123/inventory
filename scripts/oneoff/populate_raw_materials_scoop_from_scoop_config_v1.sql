-- ONE-OFF: seed raw_materials_scoop (version = 1) + lookups from latest active scoop_config.
-- Prereq: scripts/51_raw_materials_scoop.sql applied.
--
-- scoop_name in raw_materials_scoop = core key only (sachet, bag, kg, …).
-- scoop_item_name = raw_material_selected_scoop.selected_scoop_name per pg (not legacy wire prefix).
-- One row per (pgNo, scoop_name, version); in/out/reciepe wires share the same scoop_id.
--
-- Source: scoop_config row matching item_versions (scoop_config) per wire name; unused = false.
-- Scope: pgNo in raw_materials_destination_unit; scoop_config dest must match RDU (import filter only).
--
-- Run once (re-run truncates v2 scoop tables and re-imports):
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/populate_raw_materials_scoop_from_scoop_config_v1.sql

BEGIN;

TRUNCATE TABLE
    public.raw_materials_in,
    public.raw_materials_out,
    public.raw_materials_reciepe,
    public.raw_materials_inventory,
    public.raw_materials_scoop
RESTART IDENTITY CASCADE;

CREATE TEMP TABLE _wires AS
WITH scoop_ver AS (
    SELECT LOWER(TRIM(iv.item_code)) AS scoop_key, iv.version
    FROM public.item_versions iv
    WHERE iv.item_type = 'scoop_config'
)
SELECT
    rdu.pg_no AS scoop_item_id,
    TRIM(sc.scoop_item_name) AS scoop_item_name,
    TRIM(sc.scoop_name) AS wire_name,
    public.scoop_wire_core_key(TRIM(sc.scoop_item_name), TRIM(sc.scoop_name)) AS scoop_name,
    sc.factor,
    sc.qty_in_grams,
    sc.qty_in_ml,
    sc.qty_in_piece,
    sc.conversion_chain
FROM public.scoop_config sc
INNER JOIN scoop_ver sv
    ON sv.scoop_key = LOWER(TRIM(sc.scoop_name))
   AND sc.version = sv.version
INNER JOIN public.raw_materials_destination_unit rdu
    ON TRIM(rdu.pg_no) = TRIM(sc.scoop_item_id)
   AND LOWER(TRIM(rdu.destination_unit)) = LOWER(TRIM(sc.destination_unit))
WHERE COALESCE(sc.unused, false) = false
  AND sc.scoop_item_id IS NOT NULL
  AND TRIM(sc.scoop_item_id) <> ''
  AND sc.scoop_item_name IS NOT NULL
  AND TRIM(sc.scoop_item_name) <> ''
  AND sc.scoop_name IS NOT NULL
  AND TRIM(sc.scoop_name) <> ''
  AND public.scoop_wire_core_key(TRIM(sc.scoop_item_name), TRIM(sc.scoop_name)) IS NOT NULL;

WITH ranked AS (
    SELECT
        w.*,
        ROW_NUMBER() OVER (
            PARTITION BY w.scoop_item_id, w.scoop_name
            ORDER BY
                CASE
                    WHEN w.wire_name ~* '_reciepe' THEN 1
                    WHEN w.wire_name ~* '_inventory' THEN 2
                    WHEN w.wire_name ~* '_in' THEN 3
                    WHEN w.wire_name ~* '_out' THEN 4
                    ELSE 5
                END,
                COALESCE(w.factor, 0) DESC,
                w.wire_name
        ) AS pick_rn
    FROM _wires w
)
INSERT INTO public.raw_materials_scoop (
    scoop_item_id,
    scoop_item_name,
    scoop_name,
    factor,
    version,
    status,
    qty_in_grams,
    qty_in_ml,
    qty_in_piece,
    comments
)
SELECT
    r.scoop_item_id,
    COALESCE(
        NULLIF(TRIM(rss.selected_scoop_name), ''),
        (
            SELECT TRIM(rm.itemname)
            FROM public.raw_materials rm
            WHERE TRIM(rm."pgNo") = TRIM(r.scoop_item_id)
            ORDER BY rm.itemname
            LIMIT 1
        ),
        r.scoop_item_name
    ) AS scoop_item_name,
    r.scoop_name,
    r.factor,
    1,
    'active',
    r.qty_in_grams,
    r.qty_in_ml,
    r.qty_in_piece,
    CASE
        WHEN r.conversion_chain IS NOT NULL AND TRIM(r.conversion_chain) <> ''
            THEN 'imported from scoop_config; wire=' || r.wire_name || '; ' || TRIM(r.conversion_chain)
        ELSE 'imported from scoop_config; wire=' || r.wire_name
    END
FROM ranked r
LEFT JOIN public.raw_material_selected_scoop rss
    ON TRIM(rss.pg_no_or_dishcode) = TRIM(r.scoop_item_id)
WHERE r.pick_rn = 1;

CREATE TEMP TABLE _scoop_import ON COMMIT DROP AS
SELECT
    s.scoop_id,
    w.scoop_item_id AS pg_no,
    TRIM(w.wire_name) AS wire_name,
    -- Context only (wire = selected_scoop_name || '_' || scoop_name || suffix)
    CASE
        WHEN TRIM(w.wire_name) ~* '_reciepe(\_|$)' THEN '_reciepe'
        WHEN TRIM(w.wire_name) ~* '_inventory(\_|$)' THEN '_inventory'
        WHEN TRIM(w.wire_name) ~* '_out(\_|$)' THEN '_out'
        WHEN TRIM(w.wire_name) ~* '_in(\_|$)' THEN '_in'
        ELSE NULL
    END AS suffix
FROM _wires w
INNER JOIN public.raw_materials_scoop s
    ON s.scoop_item_id = w.scoop_item_id
   AND s.scoop_name = w.scoop_name
   AND s.version = 1;

INSERT INTO public.raw_materials_in (pg_no, scoop_id, suffix)
SELECT DISTINCT pg_no, scoop_id, suffix
FROM _scoop_import
WHERE wire_name NOT ILIKE '%\_reciepe%' ESCAPE '\'
  AND wire_name NOT ILIKE '%\_out%' ESCAPE '\'
  AND wire_name NOT ILIKE '%\_inventory%' ESCAPE '\'
  AND (
      wire_name ILIKE '%\_in' ESCAPE '\'
      OR wire_name LIKE '%\_in\_%' ESCAPE '\'
  );

INSERT INTO public.raw_materials_out (pg_no, scoop_id, suffix)
SELECT DISTINCT pg_no, scoop_id, suffix
FROM _scoop_import
WHERE wire_name ILIKE '%\_out%' ESCAPE '\'
  AND wire_name NOT ILIKE '%\_reciepe%' ESCAPE '\';

INSERT INTO public.raw_materials_reciepe (pg_no, scoop_id, suffix)
SELECT DISTINCT pg_no, scoop_id, suffix
FROM _scoop_import
WHERE wire_name ILIKE '%\_reciepe%' ESCAPE '\';

INSERT INTO public.raw_materials_inventory (pg_no, scoop_id, suffix)
SELECT DISTINCT pg_no, scoop_id, suffix
FROM _scoop_import
WHERE wire_name ILIKE '%\_inventory%' ESCAPE '\';

COMMIT;

SELECT
    (SELECT COUNT(*) FROM public.raw_materials_scoop) AS scoop_rows,
    (SELECT COUNT(*) FROM public.raw_materials_in) AS in_rows,
    (SELECT COUNT(*) FROM public.raw_materials_out) AS out_rows,
    (SELECT COUNT(*) FROM public.raw_materials_reciepe) AS reciepe_rows,
    (SELECT COUNT(*) FROM public.raw_materials_inventory) AS inventory_rows;