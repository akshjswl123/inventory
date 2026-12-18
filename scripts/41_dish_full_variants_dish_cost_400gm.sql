-- Item report patch: (full) SKUs dish_cost from base per-gm rate × 400 g.
--
-- Per-gm comes from latest dish_cost_staging for each BASE dish (not a fixed 200 g half):
--   dish_total.dish_cost     = sum of line_cost on ingredient rows (published walk / staging)
--   base_recipe_gm           = SUM(line.qty) WHERE row_kind = 'line' AND destination_unit = 'gm'
--   rate_per_gm              = dish_total.dish_cost ÷ base_recipe_gm
--   full.dish_cost           = rate_per_gm × 400
--
-- Base row in dish_cost is still the normal POS portion cost (often portion/piece in staging totals).
-- This script scales -F items as if 400 g at the same ₹/gm implied by staging line items.
--
-- Applies to scripts/38_dish_full_variants_F.sql (D025-F … D037-F).
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/41_dish_full_variants_dish_cost_400gm.sql
--
-- Revert: restore from public.dish_cost_full_400gm_patch_backup (created on first run).
--
-- Reference snapshot (latest dish_cost_staging at authoring; re-run preview SELECT at bottom after costs change):
--   base_dish_cost = dish_total from staging | recipe_gm = SUM(line qty) where destination_unit = gm
--   rate_per_gm    = base_dish_cost ÷ recipe_gm | full_400 = rate_per_gm × 400 → written to dish_cost for *-F
--
--   base    | base_dish_cost | recipe_gm | rate_per_gm | full_400 dish_cost | -F SKU
--   --------+----------------+-----------+-------------+--------------------+--------
--   D025    |        30.3971 |       285 |    0.106656 |            42.6626 | D025-F
--   D027    |        34.8971 |       315 |    0.110784 |            44.3138 | D027-F
--   D031    |        40.8694 |       215 |    0.190090 |            76.0361 | D031-F
--   D034    |        37.4500 |       415 |    0.090241 |            36.0964 | D034-F
--   D035    |        34.2000 |       355 |    0.096338 |            38.5352 | D035-F
--   D036    |        39.2000 |       355 |    0.110423 |            44.1690 | D036-F
--   D037    |        56.0706 |       355 |    0.157945 |            63.1781 | D037-F

-- ---------------------------------------------------------------------------
-- Parameters
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE IF NOT EXISTS full_cost_params (full_portion_gm numeric NOT NULL);
TRUNCATE full_cost_params;
INSERT INTO full_cost_params (full_portion_gm) VALUES (400);

-- ---------------------------------------------------------------------------
-- One-time backup of current -F rows (keep first snapshot only)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.dish_cost_full_400gm_patch_backup
    (LIKE public.dish_cost INCLUDING ALL);

INSERT INTO public.dish_cost_full_400gm_patch_backup
OVERRIDING SYSTEM VALUE
SELECT d.*
FROM public.dish_cost d
WHERE UPPER(TRIM(d.dish_code)) IN (
    'D025-F', 'D027-F', 'D031-F', 'D034-F', 'D035-F', 'D036-F', 'D037-F'
)
  AND NOT EXISTS (
      SELECT 1
      FROM public.dish_cost_full_400gm_patch_backup b
      WHERE UPPER(TRIM(b.dish_code)) = UPPER(TRIM(d.dish_code))
  );

-- ---------------------------------------------------------------------------
-- Latest staging snapshot per base dish
-- ---------------------------------------------------------------------------
WITH params AS (
    SELECT full_portion_gm FROM full_cost_params
),
-- Per-row reference (see header table; values recomputed from staging at run time):
variants AS (
    SELECT *
    FROM (
        VALUES
            -- full_code   base   dishname                         -- ref: base_cost @ recipe_gm → ₹/gm → @400g
            ('D025-F', 'D025', 'CHILLY GARLIC NOODLES (FULL)'),  -- 30.3971 @ 285g → 0.106656/gm → 42.6626
            ('D027-F', 'D027', 'HAKKA NOODLES (FULL)'),         -- 34.8971 @ 315g → 0.110784/gm → 44.3138
            ('D031-F', 'D031', 'MANCHURIAN NOODLES (FULL)'),    -- 40.8694 @ 215g → 0.190090/gm → 76.0361
            ('D034-F', 'D034', 'VEG FRIED RICE (FULL)'),         -- 37.4500 @ 415g → 0.090241/gm → 36.0964
            ('D035-F', 'D035', 'SCHEZWAN FRIED RICE (FULL)'),    -- 34.2000 @ 355g → 0.096338/gm → 38.5352
            ('D036-F', 'D036', 'PANEER FRIED RICE (FULL)'),      -- 39.2000 @ 355g → 0.110423/gm → 44.1690
            ('D037-F', 'D037', 'MANCHURIAN FRIED RICE (FULL)')   -- 56.0706 @ 355g → 0.157945/gm → 63.1781
    ) AS t(full_code, base_code, dishname)
),
latest_staging_version AS (
    SELECT DISTINCT ON (UPPER(TRIM(s.dish_code)))
        UPPER(TRIM(s.dish_code)) AS base_code,
        s.dish_cost_version::integer AS staging_version
    FROM public.dish_cost_staging s
    INNER JOIN variants v ON v.base_code = UPPER(TRIM(s.dish_code))
    WHERE LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'dish_total'
      AND TRIM(COALESCE(s.dish_code, '')) <> ''
    ORDER BY
        UPPER(TRIM(s.dish_code)),
        s.dish_cost_version::integer DESC NULLS LAST,
        s.ctid DESC
),
staging_total AS (
    SELECT
        l.base_code,
        l.staging_version,
        NULLIF(TRIM(t.dish_cost), '')::numeric AS base_dish_cost
    FROM latest_staging_version l
    INNER JOIN public.dish_cost_staging t
        ON UPPER(TRIM(t.dish_code)) = l.base_code
       AND t.dish_cost_version::integer = l.staging_version
       AND LOWER(TRIM(COALESCE(t.row_kind, ''))) = 'dish_total'
),
staging_line_gm AS (
    SELECT
        l.base_code,
        l.staging_version,
        SUM(NULLIF(TRIM(s.qty), '')::numeric) AS base_recipe_gm,
        SUM(NULLIF(TRIM(s.line_cost), '')::numeric) AS sum_line_cost
    FROM latest_staging_version l
    INNER JOIN public.dish_cost_staging s
        ON UPPER(TRIM(s.dish_code)) = l.base_code
       AND s.dish_cost_version::integer = l.staging_version
    WHERE LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND LOWER(TRIM(COALESCE(s.destination_unit, ''))) = 'gm'
      AND NULLIF(TRIM(s.qty), '')::numeric IS NOT NULL
      AND NULLIF(TRIM(s.qty), '')::numeric > 0
    GROUP BY l.base_code, l.staging_version
),
calc AS (
    SELECT
        v.full_code,
        v.base_code,
        v.dishname,
        t.staging_version,
        t.base_dish_cost,
        g.base_recipe_gm,
        g.sum_line_cost,
        p.full_portion_gm,
        ROUND(t.base_dish_cost / NULLIF(g.base_recipe_gm, 0), 6) AS rate_per_gm,
        ROUND(
            (t.base_dish_cost / NULLIF(g.base_recipe_gm, 0)) * p.full_portion_gm,
            4
        ) AS full_dish_cost
    FROM variants v
    CROSS JOIN params p
    INNER JOIN staging_total t ON t.base_code = v.base_code
    INNER JOIN staging_line_gm g
        ON g.base_code = v.base_code
       AND g.staging_version = t.staging_version
    WHERE t.base_dish_cost IS NOT NULL
      AND t.base_dish_cost > 0
      AND g.base_recipe_gm IS NOT NULL
      AND g.base_recipe_gm > 0
),
to_upsert AS (
    SELECT
        c.*,
        format(
            'PATCH_ITEM_REPORT_400GM | staging v%s %s dish_cost %s ÷ recipe_gm %s = %s/gm × %s g = %s (sum_line_cost %s)',
            c.staging_version,
            c.base_code,
            c.base_dish_cost,
            c.base_recipe_gm,
            c.rate_per_gm,
            c.full_portion_gm,
            c.full_dish_cost,
            c.sum_line_cost
        ) AS cost_calculation
    FROM calc c
)
INSERT INTO public.dish_cost (
    row_kind,
    dish_code,
    dishname,
    destination_unit,
    out_unit,
    qty,
    dish_cost,
    rate_per_destination_unit,
    incomplete,
    cost_calculation
)
SELECT
    'dish_total',
    t.full_code,
    t.dishname,
    'gm',
    'gm',
    t.full_portion_gm,
    t.full_dish_cost,
    t.rate_per_gm,
    false,
    t.cost_calculation
FROM to_upsert t
ON CONFLICT (dish_code) DO UPDATE SET
    row_kind = EXCLUDED.row_kind,
    dishname = EXCLUDED.dishname,
    destination_unit = EXCLUDED.destination_unit,
    out_unit = EXCLUDED.out_unit,
    qty = EXCLUDED.qty,
    dish_cost = EXCLUDED.dish_cost,
    rate_per_destination_unit = EXCLUDED.rate_per_destination_unit,
    incomplete = EXCLUDED.incomplete,
    cost_calculation = EXCLUDED.cost_calculation,
    last_updated_at = CURRENT_TIMESTAMP;

-- ---------------------------------------------------------------------------
-- Preview (staging basis vs published -F)
-- ---------------------------------------------------------------------------
WITH params AS (SELECT 400::numeric AS full_portion_gm),
variants AS (
    SELECT * FROM (VALUES
        ('D025-F', 'D025'),
        ('D027-F', 'D027'),
        ('D031-F', 'D031'),
        ('D034-F', 'D034'),
        ('D035-F', 'D035'),
        ('D036-F', 'D036'),
        ('D037-F', 'D037')
    ) AS t(full_code, base_code)
),
latest_staging_version AS (
    SELECT DISTINCT ON (UPPER(TRIM(s.dish_code)))
        UPPER(TRIM(s.dish_code)) AS base_code,
        s.dish_cost_version::integer AS staging_version
    FROM public.dish_cost_staging s
    INNER JOIN variants v ON v.base_code = UPPER(TRIM(s.dish_code))
    WHERE LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'dish_total'
    ORDER BY UPPER(TRIM(s.dish_code)), s.dish_cost_version::integer DESC NULLS LAST, s.ctid DESC
),
staging_total AS (
    SELECT l.base_code, NULLIF(TRIM(t.dish_cost), '')::numeric AS base_dish_cost
    FROM latest_staging_version l
    JOIN public.dish_cost_staging t
      ON UPPER(TRIM(t.dish_code)) = l.base_code
     AND t.dish_cost_version::integer = l.staging_version
     AND LOWER(TRIM(COALESCE(t.row_kind, ''))) = 'dish_total'
),
staging_line_gm AS (
    SELECT l.base_code,
           SUM(NULLIF(TRIM(s.qty), '')::numeric) AS base_recipe_gm
    FROM latest_staging_version l
    JOIN public.dish_cost_staging s
      ON UPPER(TRIM(s.dish_code)) = l.base_code
     AND s.dish_cost_version::integer = l.staging_version
    WHERE LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND LOWER(TRIM(COALESCE(s.destination_unit, ''))) = 'gm'
    GROUP BY l.base_code
)
SELECT
    v.full_code,
    v.base_code,
    st.base_dish_cost AS base_staging_dish_cost,
    sg.base_recipe_gm,
    ROUND(st.base_dish_cost / NULLIF(sg.base_recipe_gm, 0), 6) AS rate_per_gm,
    f.dish_cost AS full_dish_cost_published,
    f.cost_calculation
FROM variants v
JOIN staging_total st ON st.base_code = v.base_code
JOIN staging_line_gm sg ON sg.base_code = v.base_code
LEFT JOIN public.dish_cost f ON UPPER(TRIM(f.dish_code)) = v.full_code
ORDER BY v.full_code;

-- ---------------------------------------------------------------------------
-- Revert (manual): uncomment and run if needed
-- ---------------------------------------------------------------------------
-- INSERT INTO public.dish_cost (
--     row_kind, dish_code, dishname, dish_case, line_kind, itemname,
--     "pgNo_or_dishCode", receipescoop, qty, destination_unit, scoop_factor,
--     rate, line_cost, is_usable_in_other_dish, out_scoop, qty_of_scoops,
--     out_unit, out_factor, dish_cost, cost_of_one_scoop, rate_per_destination_unit,
--     incomplete, cost_calculation, created_at, last_updated_at
-- )
-- OVERRIDING SYSTEM VALUE
-- SELECT
--     row_kind, dish_code, dishname, dish_case, line_kind, itemname,
--     "pgNo_or_dishCode", receipescoop, qty, destination_unit, scoop_factor,
--     rate, line_cost, is_usable_in_other_dish, out_scoop, qty_of_scoops,
--     out_unit, out_factor, dish_cost, cost_of_one_scoop, rate_per_destination_unit,
--     incomplete, cost_calculation, created_at, last_updated_at
-- FROM public.dish_cost_full_400gm_patch_backup
-- ON CONFLICT (dish_code) DO UPDATE SET
--     row_kind = EXCLUDED.row_kind,
--     dishname = EXCLUDED.dishname,
--     dish_case = EXCLUDED.dish_case,
--     line_kind = EXCLUDED.line_kind,
--     itemname = EXCLUDED.itemname,
--     "pgNo_or_dishCode" = EXCLUDED."pgNo_or_dishCode",
--     receipescoop = EXCLUDED.receipescoop,
--     qty = EXCLUDED.qty,
--     destination_unit = EXCLUDED.destination_unit,
--     scoop_factor = EXCLUDED.scoop_factor,
--     rate = EXCLUDED.rate,
--     line_cost = EXCLUDED.line_cost,
--     is_usable_in_other_dish = EXCLUDED.is_usable_in_other_dish,
--     out_scoop = EXCLUDED.out_scoop,
--     qty_of_scoops = EXCLUDED.qty_of_scoops,
--     out_unit = EXCLUDED.out_unit,
--     out_factor = EXCLUDED.out_factor,
--     dish_cost = EXCLUDED.dish_cost,
--     cost_of_one_scoop = EXCLUDED.cost_of_one_scoop,
--     rate_per_destination_unit = EXCLUDED.rate_per_destination_unit,
--     incomplete = EXCLUDED.incomplete,
--     cost_calculation = EXCLUDED.cost_calculation,
--     last_updated_at = CURRENT_TIMESTAMP;