-- ONE-OFF: seed dishes_default_scoop_destination_unit + dishes_scoop (version 1) + lookups.
-- Prereq: scripts/52_dishes_scoop.sql
--
-- selected_scoop_name / scoop_item_name = current dishes.dish_name (not legacy scoop_config prefix).
-- destination_unit = gm for every dish.
-- scoop_name = core key via scoop_wire_core_key(selected name, wire).
--
-- Re-run truncates v2 dish scoop tables and re-imports:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/populate_dishes_scoop_from_scoop_config_v1.sql

BEGIN;

TRUNCATE TABLE
    public.dishes_in,
    public.dishes_out,
    public.dishes_reciepe,
    public.dishes_inventory,
    public.dishes_scoop,
    public.dishes_default_scoop_destination_unit
RESTART IDENTITY CASCADE;

INSERT INTO public.dishes_default_scoop_destination_unit (
    dish_code,
    destination_unit,
    selected_scoop_name,
    scoop_name,
    factor,
    source
)
SELECT DISTINCT ON (TRIM(d.dish_code))
    TRIM(d.dish_code),
    'gm',
    TRIM(d.dish_name),
    'gm',
    1,
    'dishes'
FROM public.dishes d
WHERE d.dish_code IS NOT NULL
  AND TRIM(d.dish_code) <> ''
  AND d.dish_name IS NOT NULL
  AND TRIM(d.dish_name) <> ''
ORDER BY TRIM(d.dish_code), d.last_updated_at DESC NULLS LAST, d.id DESC;

CREATE TEMP TABLE _dish_wires ON COMMIT DROP AS
WITH scoop_ver AS (
    SELECT LOWER(TRIM(iv.item_code)) AS scoop_key, iv.version
    FROM public.item_versions iv
    WHERE iv.item_type = 'scoop_config'
)
SELECT
    ddu.dish_code AS scoop_item_id,
    TRIM(ddu.selected_scoop_name) AS selected_name,
    TRIM(sc.scoop_name) AS wire_name,
    public.scoop_wire_core_key(TRIM(ddu.selected_scoop_name), TRIM(sc.scoop_name)) AS scoop_name,
    sc.factor,
    sc.qty_in_grams,
    sc.qty_in_ml,
    sc.qty_in_piece,
    sc.conversion_chain
FROM public.scoop_config sc
INNER JOIN public.dishes_default_scoop_destination_unit ddu
    ON TRIM(ddu.dish_code) = TRIM(sc.scoop_item_id)
    OR (
        LOWER(TRIM(ddu.selected_scoop_name)) = LOWER(TRIM(sc.scoop_item_name))
        AND (
            LOWER(TRIM(sc.scoop_item_id)) = LOWER(TRIM(ddu.dish_code))
            OR LOWER(TRIM(sc.scoop_item_id)) = LOWER(TRIM(ddu.selected_scoop_name))
        )
    )
LEFT JOIN scoop_ver sv
    ON sv.scoop_key = LOWER(TRIM(sc.scoop_name))
WHERE COALESCE(sc.unused, false) = false
  AND sc.scoop_name IS NOT NULL
  AND TRIM(sc.scoop_name) <> ''
  AND (sv.scoop_key IS NULL OR sc.version = sv.version)
  AND public.scoop_wire_core_key(TRIM(ddu.selected_scoop_name), TRIM(sc.scoop_name)) IS NOT NULL;

WITH ranked AS (
    SELECT
        w.*,
        ROW_NUMBER() OVER (
            PARTITION BY w.scoop_item_id, w.scoop_name
            ORDER BY
                CASE
                    WHEN w.wire_name ~* '_reciepe' THEN 1
                    WHEN w.wire_name ~* '_1_portion' THEN 2
                    WHEN w.wire_name ~* '_inventory' THEN 3
                    WHEN w.wire_name ~* '_in' THEN 4
                    WHEN w.wire_name ~* '_out' THEN 5
                    ELSE 6
                END,
                COALESCE(w.factor, 0) DESC,
                w.wire_name
        ) AS pick_rn
    FROM _dish_wires w
)
INSERT INTO public.dishes_scoop (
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
    r.selected_name,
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
WHERE r.pick_rn = 1;

-- Dishes with no imported cores: gm (recipe) + 1_portion (dish out)
INSERT INTO public.dishes_scoop (
    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
    qty_in_grams, qty_in_ml, qty_in_piece, comments
)
SELECT
    ddu.dish_code,
    ddu.selected_scoop_name,
    'gm',
    1,
    1,
    'active',
    1,
    NULL,
    NULL,
    'seeded default gm (no scoop_config core)'
FROM public.dishes_default_scoop_destination_unit ddu
WHERE NOT EXISTS (
    SELECT 1
    FROM public.dishes_scoop s
    WHERE s.scoop_item_id = ddu.dish_code
      AND LOWER(TRIM(s.scoop_name)) = 'gm'
      AND s.version = 1
);

INSERT INTO public.dishes_scoop (
    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
    qty_in_grams, qty_in_ml, qty_in_piece, comments
)
SELECT
    ddu.dish_code,
    ddu.selected_scoop_name,
    '1_portion',
    250,
    1,
    'active',
    250,
    NULL,
    NULL,
    'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)'
FROM public.dishes_default_scoop_destination_unit ddu
WHERE NOT EXISTS (
    SELECT 1
    FROM public.dishes_scoop s
    WHERE s.scoop_item_id = ddu.dish_code
      AND LOWER(TRIM(s.scoop_name)) = '1_portion'
      AND s.version = 1
);

CREATE TEMP TABLE _dish_scoop_import ON COMMIT DROP AS
SELECT
    s.scoop_id,
    w.scoop_item_id AS dish_code,
    TRIM(w.wire_name) AS wire_name,
    CASE
        WHEN TRIM(w.wire_name) ~* '_reciepe(\_|$)' THEN '_reciepe'
        WHEN TRIM(w.wire_name) ~* '_inventory(\_|$)' THEN '_inventory'
        WHEN TRIM(w.wire_name) ~* '_1_portion(\_|$)' THEN NULL
        WHEN TRIM(w.wire_name) ~* '_out(\_|$)' THEN '_out'
        WHEN TRIM(w.wire_name) ~* '_in(\_|$)' THEN '_in'
        ELSE NULL
    END AS suffix
FROM _dish_wires w
INNER JOIN public.dishes_scoop s
    ON s.scoop_item_id = w.scoop_item_id
   AND s.scoop_name = w.scoop_name
   AND s.version = 1;

INSERT INTO public.dishes_in (dish_code, scoop_id, suffix)
SELECT DISTINCT dish_code, scoop_id, suffix
FROM _dish_scoop_import
WHERE suffix = '_in';

INSERT INTO public.dishes_out (dish_code, scoop_id, suffix)
SELECT DISTINCT dish_code, scoop_id, suffix
FROM _dish_scoop_import
WHERE suffix = '_out'
   OR (suffix IS NULL AND wire_name ~* '_1_portion(\_|$)');

INSERT INTO public.dishes_reciepe (dish_code, scoop_id, suffix)
SELECT DISTINCT dish_code, scoop_id, suffix
FROM _dish_scoop_import
WHERE suffix = '_reciepe';

INSERT INTO public.dishes_inventory (dish_code, scoop_id, suffix)
SELECT DISTINCT dish_code, scoop_id, suffix
FROM _dish_scoop_import
WHERE suffix = '_inventory';

-- Lookups for seeded defaults
INSERT INTO public.dishes_reciepe (dish_code, scoop_id, suffix)
SELECT s.scoop_item_id, s.scoop_id, '_reciepe'
FROM public.dishes_scoop s
WHERE LOWER(TRIM(s.scoop_name)) = 'gm'
  AND s.version = 1
ON CONFLICT DO NOTHING;

INSERT INTO public.dishes_out (dish_code, scoop_id, suffix)
SELECT s.scoop_item_id, s.scoop_id, NULL
FROM public.dishes_scoop s
WHERE LOWER(TRIM(s.scoop_name)) = '1_portion'
  AND s.version = 1
ON CONFLICT DO NOTHING;

-- Imported 1_portion often had factor 1 / empty grams. Temporary default until per-dish size.
UPDATE public.dishes_scoop s
SET
    factor = 250,
    qty_in_grams = 250,
    qty_in_piece = NULL,
    comments = CASE
        WHEN COALESCE(s.comments, '') ILIKE '%250 gm = 1 portion%' THEN s.comments
        WHEN s.comments IS NULL OR TRIM(s.comments) = '' THEN
            'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)'
        ELSE TRIM(s.comments) || '; temp default: factor 250 gm = 1 portion'
    END
WHERE LOWER(TRIM(s.scoop_name)) = '1_portion'
  AND (s.qty_in_grams IS NULL OR s.qty_in_grams <= 1);

COMMIT;

SELECT
    (SELECT COUNT(*) FROM public.dishes_default_scoop_destination_unit) AS default_rows,
    (SELECT COUNT(*) FROM public.dishes_scoop) AS scoop_rows,
    (SELECT COUNT(*) FROM public.dishes_in) AS in_rows,
    (SELECT COUNT(*) FROM public.dishes_out) AS out_rows,
    (SELECT COUNT(*) FROM public.dishes_reciepe) AS reciepe_rows,
    (SELECT COUNT(*) FROM public.dishes_inventory) AS inventory_rows;
