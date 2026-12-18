-- =============================================================================
-- Item report derived dish costs — PREVIEW ONLY (SELECT queries, no writes)
-- =============================================================================
-- For Zomato / item-report gaps: D9002, D9007, D9019, D108, D078, D133, D055,
-- D9023, D028, D168, D065.
--
-- Run (mcp_reader or poc):
--   cat scripts/useful_queries/item_report_derived_dish_cost_calculations.sql \
--     | docker exec -i -e PGPASSWORD='…' poc_db psql -h localhost -U mcp_reader -d poc -f -
--
-- Apply when approved:
--   scripts/43_item_report_derived_dish_cost_apply.sql  (not run by default)
-- =============================================================================

\pset null '(missing)'

-- -----------------------------------------------------------------------------
-- 0) Palak Paneer present? (D9019 / D9007 dependency)
-- -----------------------------------------------------------------------------
SELECT
    'D9019 Palak Paneer' AS check_item,
    EXISTS (
        SELECT 1 FROM public.dish_cost
        WHERE UPPER(TRIM(dish_code)) = 'D9019'
          AND COALESCE(dish_cost, 0) > 0
    ) AS has_dish_cost_row,
    (
        SELECT dish_cost FROM public.dish_cost
        WHERE UPPER(TRIM(dish_code)) = 'D9019'
        LIMIT 1
    ) AS published_dish_cost,
    EXISTS (
        SELECT 1 FROM public.recipe_entries
        WHERE UPPER(TRIM(dishcode)) = 'D9019'
    ) AS has_recipe;

-- -----------------------------------------------------------------------------
-- 1) Shared rates from dish_cost + latest staging ingredient lines
-- -----------------------------------------------------------------------------
WITH latest_line_version AS (
    SELECT
        UPPER(TRIM(dish_code)) AS dish_code,
        MAX(NULLIF(TRIM(dish_cost_version), '')::integer) AS v
    FROM public.dish_cost_staging
    WHERE LOWER(TRIM(COALESCE(row_kind, ''))) = 'line'
      AND UPPER(TRIM(dish_code)) IN ('D045', 'D076')
    GROUP BY UPPER(TRIM(dish_code))
),
staging_rates AS (
    SELECT
        UPPER(TRIM(s.dish_code)) AS dish_code,
        LOWER(TRIM(s.itemname)) AS itemname,
        NULLIF(TRIM(s.rate), '')::numeric AS rate_per_unit,
        LOWER(TRIM(COALESCE(s.destination_unit, ''))) AS destination_unit
    FROM public.dish_cost_staging s
    INNER JOIN latest_line_version lv
        ON lv.dish_code = UPPER(TRIM(s.dish_code))
       AND s.dish_cost_version::integer = lv.v
    WHERE LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND NULLIF(TRIM(s.rate), '')::numeric IS NOT NULL
)
SELECT * FROM staging_rates
WHERE itemname IN ('butter', 'paneer', 'amul butter')
   OR itemname LIKE '%paneer%'
ORDER BY dish_code, itemname;

-- -----------------------------------------------------------------------------
-- 2) Base dish_cost components (from public.dish_cost)
-- -----------------------------------------------------------------------------
SELECT
    dish_code,
    dishname,
    dish_cost,
    destination_unit,
    rate_per_destination_unit
FROM public.dish_cost
WHERE UPPER(TRIM(dish_code)) IN (
    'D001', 'D095', 'D085', 'D086',
    'D076', 'D079', 'D059', 'D063', 'D091',
    'D027', 'D045', 'D054', 'D191',
    'D9002', 'D9019', 'D055', 'D133'
)
ORDER BY dish_code;

-- -----------------------------------------------------------------------------
-- 3) Recipe batch gm (inGm) for per-gm scaling — mix veg, dal (D108)
-- -----------------------------------------------------------------------------
SELECT
    dishcode,
    SUM("inGm") AS recipe_gm_inGm
FROM public.recipe_entries
WHERE UPPER(TRIM(dishcode)) IN ('D059', 'D063', 'D045', 'D091')
  AND "inGm" IS NOT NULL
GROUP BY dishcode
ORDER BY dishcode;

-- -----------------------------------------------------------------------------
-- 4) All derived costs in one result (matches apply script logic)
-- -----------------------------------------------------------------------------
WITH
const AS (
    SELECT
        435::numeric  AS punjabi_batch_gm,
        217.5::numeric AS punjabi_bowl_gm,
        275::numeric  AS steam_rice_batch_gm,
        200::numeric  AS steam_rice_bowl_gm,
        100::numeric  AS thali_side_gm,
        5::numeric    AS butter_add_gm,
        5::numeric    AS paneer_add_gm,
        8::numeric    AS roasted_papad_fixed
),
published AS (
    SELECT
        UPPER(TRIM(dish_code)) AS dish_code,
        dish_cost
    FROM public.dish_cost
    WHERE dish_cost IS NOT NULL
),
staging_butter AS (
    SELECT NULLIF(TRIM(s.rate), '')::numeric AS rate_per_gm
    FROM public.dish_cost_staging s
    WHERE UPPER(TRIM(s.dish_code)) = 'D045'
      AND LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND LOWER(TRIM(s.itemname)) = 'butter'
      AND LOWER(TRIM(COALESCE(s.destination_unit, ''))) = 'gm'
    ORDER BY NULLIF(TRIM(s.dish_cost_version), '')::integer DESC
    LIMIT 1
),
staging_paneer AS (
    SELECT NULLIF(TRIM(s.rate), '')::numeric AS rate_per_gm
    FROM public.dish_cost_staging s
    WHERE UPPER(TRIM(s.dish_code)) = 'D045'
      AND LOWER(TRIM(COALESCE(s.row_kind, ''))) = 'line'
      AND LOWER(TRIM(s.itemname)) = 'paneer'
      AND LOWER(TRIM(COALESCE(s.destination_unit, ''))) = 'gm'
    ORDER BY NULLIF(TRIM(s.dish_cost_version), '')::integer DESC
    LIMIT 1
),
recipe_gm AS (
    SELECT
        UPPER(TRIM(dishcode)) AS dish_code,
        NULLIF(SUM("inGm"), 0)::numeric AS batch_gm
    FROM public.recipe_entries
    WHERE UPPER(TRIM(dishcode)) IN ('D059', 'D063')
      AND "inGm" IS NOT NULL
    GROUP BY UPPER(TRIM(dishcode))
),
calc AS (
    SELECT
        x.sku,
        x.item_name,
        x.formula,
        x.computed_dish_cost,
        x.blocked_reason
    FROM (
        -- D9002: sum components (see scripts/42_…sql)
        SELECT
            'D9002'::text AS sku,
            'Chole Kulche + Tawa Pulao + Raita'::text AS item_name,
            'D001 + D095 + D085 (Mix Raita)'::text AS formula,
            ROUND(
                COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D001'), 0)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D095'), 0)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D085'), 0),
                4
            ) AS computed_dish_cost,
            NULL::text AS blocked_reason

        UNION ALL
        SELECT
            'D9007',
            'Corn Palak',
            '= D046 LEHSUNI PANEERPALAK PANEER (Lehsuni paneer)',
            (SELECT dish_cost FROM published WHERE dish_code = 'D046'),
            CASE
                WHEN NOT EXISTS (
                    SELECT 1 FROM published WHERE dish_code = 'D046' AND dish_cost > 0
                ) THEN 'No D046 Lehsuni paneer dish_cost'
            END

        UNION ALL
        SELECT
            'D9019',
            'Palak Paneer',
            '= D046 LEHSUNI PANEERPALAK PANEER (Lehsuni paneer)',
            (SELECT dish_cost FROM published WHERE dish_code = 'D046'),
            CASE
                WHEN NOT EXISTS (
                    SELECT 1 FROM published WHERE dish_code = 'D046' AND dish_cost > 0
                ) THEN 'No D046 Lehsuni paneer dish_cost'
            END

        UNION ALL
        -- D108: naan + lachha + mix veg 100g + dal 100g + steam rice 100g
        SELECT
            'D108',
            'Fast Track Mini Meal',
            'D076 + D079 + D059*(100/batch_gm) + D063*(100/batch_gm) + D091*(100/275)',
            ROUND(
                COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D076'), 0)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D079'), 0)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D059'), 0)
                  / NULLIF((SELECT batch_gm FROM recipe_gm WHERE dish_code = 'D059'), 0)
                  * (SELECT thali_side_gm FROM const)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D063'), 0)
                  / NULLIF((SELECT batch_gm FROM recipe_gm WHERE dish_code = 'D063'), 0)
                  * (SELECT thali_side_gm FROM const)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D091'), 0)
                  / (SELECT steam_rice_batch_gm FROM const)
                  * (SELECT thali_side_gm FROM const),
                4
            ),
            CASE
                WHEN (SELECT batch_gm FROM recipe_gm WHERE dish_code = 'D059') IS NULL
                  OR (SELECT batch_gm FROM recipe_gm WHERE dish_code = 'D063') IS NULL
                THEN 'Missing recipe inGm batch for D059 or D063'
            END

        UNION ALL
        -- D078: butter naan + 5g butter @ staging D045 butter line rate
        SELECT
            'D078',
            'Garlic Butter Naan',
            'D076 + 5g × staging(D045 butter rate/gm)',
            ROUND(
                COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D076'), 0)
                + (SELECT butter_add_gm FROM const)
                  * COALESCE((SELECT rate_per_gm FROM staging_butter), 0),
                4
            ),
            CASE
                WHEN (SELECT rate_per_gm FROM staging_butter) IS NULL
                THEN 'No butter rate on D045 staging line'
            END

        UNION ALL
        -- D133: menu D133 → costing dish D191 in DB
        SELECT
            'D133',
            'Kit Kat Shake',
            'copy D191 KITKAT SHAKE dish_cost',
            (SELECT dish_cost FROM published WHERE dish_code = 'D191'),
            CASE
                WHEN (SELECT dish_cost FROM published WHERE dish_code = 'D191') IS NULL
                THEN 'D191 not in dish_cost'
            END

        UNION ALL
        SELECT
            'D055',
            'Mushroom Masala',
            'recipe cost on D055 (catalog: MUSHROOM DO PYAZA)',
            (SELECT dish_cost FROM published WHERE dish_code = 'D055'),
            CASE
                WHEN NOT EXISTS (SELECT 1 FROM recipe_entries WHERE UPPER(TRIM(dishcode)) = 'D055')
                THEN 'No recipe on D055 — run Recipe Cost first'
                WHEN (SELECT dish_cost FROM published WHERE dish_code = 'D055') IS NULL
                THEN 'No dish_cost on D055'
            END

        UNION ALL
        SELECT
            'D9023',
            'Paneer Kofta',
            'proxy: VEG KOFTA D054 until D9023 published',
            (SELECT dish_cost FROM published WHERE dish_code = 'D054'),
            NULL

        UNION ALL
        SELECT
            'D028',
            'Paneer Noodles',
            'D027 noodles + 5g × staging(D045 PANEER rate/gm)',
            ROUND(
                COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D027'), 0)
                + (SELECT paneer_add_gm FROM const)
                  * COALESCE((SELECT rate_per_gm FROM staging_paneer), 0),
                4
            ),
            CASE
                WHEN (SELECT rate_per_gm FROM staging_paneer) IS NULL
                THEN 'No PANEER rate on D045 staging line'
            END

        UNION ALL
        -- D168: 217.5g Paneer Punjabi @ 75.2904/435 + 200g steam rice @ 15.6/275
        SELECT
            'D168',
            'Paneer Punjabi Rice Bowl',
            'punjabi 217.5g @ D045/435 + rice 200g @ D091/275',
            ROUND(
                COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D045'), 0)
                    / (SELECT punjabi_batch_gm FROM const)
                    * (SELECT punjabi_bowl_gm FROM const)
                + COALESCE((SELECT dish_cost FROM published WHERE dish_code = 'D091'), 0)
                    / (SELECT steam_rice_batch_gm FROM const)
                    * (SELECT steam_rice_bowl_gm FROM const),
                4
            ),
            NULL

        UNION ALL
        SELECT
            'D065',
            'Roasted Papad',
            'fixed 8 (manual)',
            (SELECT roasted_papad_fixed FROM const),
            NULL
    ) AS x
)
SELECT
    sku AS dish_code,
    item_name,
    computed_dish_cost,
    formula,
    blocked_reason
FROM calc
ORDER BY dish_code;

-- -----------------------------------------------------------------------------
-- 5) D168 / D045 / D091 — per-gm breakdown (for comments in apply script)
-- -----------------------------------------------------------------------------
WITH const AS (
    SELECT
        75.2904::numeric AS d045_cost,
        435::numeric AS punjabi_gm,
        217.5::numeric AS punjabi_portion_gm,
        15.6::numeric AS d091_cost,
        275::numeric AS rice_batch_gm,
        200::numeric AS rice_portion_gm
)
SELECT
    'D045 Paneer Punjabi' AS line,
    d045_cost AS dish_cost,
    punjabi_gm AS batch_gm,
    ROUND(d045_cost / punjabi_gm, 6) AS rate_per_gm,
    punjabi_portion_gm AS portion_gm,
    ROUND(d045_cost / punjabi_gm * punjabi_portion_gm, 4) AS portion_cost
FROM const
UNION ALL
SELECT
    'D091 Steam Rice',
    d091_cost,
    rice_batch_gm,
    ROUND(d091_cost / rice_batch_gm, 6),
    rice_portion_gm,
    ROUND(d091_cost / rice_batch_gm * rice_portion_gm, 4)
FROM const
UNION ALL
SELECT
    'D168 bowl total',
    NULL,
    NULL,
    NULL,
    NULL,
    ROUND(
        (SELECT d045_cost / punjabi_gm * punjabi_portion_gm FROM const)
        + (SELECT d091_cost / rice_batch_gm * rice_portion_gm FROM const),
        4
    );