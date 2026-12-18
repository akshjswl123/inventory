-- =============================================================================
-- raw_materials — rate delta: latest RMC vs recipe CSV vs staging (±0.001)
-- =============================================================================
-- One row per catalog pgNo + unit (gm | ml | piece) when RMC and/or recipe has a rate.
-- latest RMC = raw_materials_cost row at item_versions version (same as line_detail.sql).
-- recipe = initail_raw_materail_cost_billno_reciepe (kg,L ÷ 1000 → gm/ml).
-- staging_rate = one sample rate from latest dish_cost_staging per dish run (min rate if varies).
--
-- filter_params:
--   diff_only true  → |recipe − rmc| > 0.001 OR |staging − rmc| > 0.001 OR |staging − recipe| > 0.001
--   diff_only false → all unit rows (still omits rows with no rates on either side)
--
-- Run: Query tab or
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/raw_materials_rate_diff_recipe_vs_rmc.sql
-- =============================================================================

WITH filter_params AS (
    SELECT
        NULL::text AS pgno,
        true AS diff_only
),

catalog AS (
    SELECT
        TRIM(rm."pgNo") AS pgno,
        STRING_AGG(
            DISTINCT NULLIF(TRIM(rm.itemname), ''),
            ' | ' ORDER BY NULLIF(TRIM(rm.itemname), '')
        ) AS catalog_names
    FROM public.raw_materials rm
    CROSS JOIN filter_params f
    WHERE TRIM(COALESCE(rm."pgNo", '')) <> ''
      AND (f.pgno IS NULL OR TRIM(f.pgno) = '' OR TRIM(rm."pgNo") = TRIM(f.pgno))
    GROUP BY TRIM(rm."pgNo")
),

latest_rmc AS (
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        TRIM(r."pgNo") AS pgno,
        r.ratepergram,
        r.rateperml,
        r.rateperpiece,
        r.version AS rmc_version,
        r.based_on_billno AS rmc_billno
    FROM public.raw_materials_cost r
    WHERE r.version = COALESCE(
        (
            SELECT iv.version
            FROM public.item_versions iv
            WHERE iv.item_type = 'raw_materials_cost'
              AND iv.item_code = UPPER(TRIM(r."pgNo"))
            LIMIT 1
        ),
        1
    )
    ORDER BY UPPER(TRIM(r."pgNo")), r.last_updated_at DESC NULLS LAST, r.id DESC
),

recipe AS (
    SELECT
        TRIM(i."pgNo") AS pgno,
        MAX(NULLIF(i.rateperkg, 0) / 1000.0) AS ratepergram,
        MAX(NULLIF(i.rateperlitre, 0) / 1000.0) AS rateperml,
        MAX(NULLIF(i.rateperpiece, 0)) AS rateperpiece
    FROM public.initail_raw_materail_cost_billno_reciepe i
    GROUP BY TRIM(i."pgNo")
),

staging_sample AS (
    SELECT DISTINCT ON (UPPER(TRIM(s."pgNo_or_dishCode")), LOWER(TRIM(s.destination_unit)))
        TRIM(s."pgNo_or_dishCode") AS pgno,
        LOWER(TRIM(s.destination_unit)) AS unit,
        NULLIF(TRIM(s.rate), '')::numeric AS staging_rate
    FROM public.dish_cost_staging s
    INNER JOIN (
        SELECT dish_code, MAX(NULLIF(TRIM(dish_cost_version), '')::int) AS max_ver
        FROM public.dish_cost_staging
        GROUP BY dish_code
    ) lv
        ON lv.dish_code = s.dish_code
       AND NULLIF(TRIM(s.dish_cost_version), '')::int = lv.max_ver
    WHERE s.row_kind = 'line'
      AND s.line_kind = 'raw'
      AND NULLIF(TRIM(s.rate), '') IS NOT NULL
      AND TRIM(COALESCE(s."pgNo_or_dishCode", '')) <> ''
    ORDER BY
        UPPER(TRIM(s."pgNo_or_dishCode")),
        LOWER(TRIM(s.destination_unit)),
        NULLIF(TRIM(s.rate), '')::numeric
),

unit_rows AS (
    SELECT
        c.pgno,
        c.catalog_names,
        u.unit,
        CASE u.unit
            WHEN 'gm' THEN lr.ratepergram
            WHEN 'ml' THEN lr.rateperml
            WHEN 'piece' THEN lr.rateperpiece
        END AS rmc_rate,
        lr.rmc_version,
        lr.rmc_billno,
        CASE u.unit
            WHEN 'gm' THEN rc.ratepergram
            WHEN 'ml' THEN rc.rateperml
            WHEN 'piece' THEN rc.rateperpiece
        END AS recipe_rate,
        st.staging_rate
    FROM catalog c
    CROSS JOIN (VALUES ('gm'), ('ml'), ('piece')) AS u(unit)
    LEFT JOIN latest_rmc lr ON UPPER(lr.pgno) = UPPER(c.pgno)
    LEFT JOIN recipe rc ON UPPER(rc.pgno) = UPPER(c.pgno)
    LEFT JOIN staging_sample st
        ON UPPER(st.pgno) = UPPER(c.pgno)
       AND st.unit = u.unit
),

with_delta AS (
    SELECT
        ur.*,
        ROUND((ur.recipe_rate - ur.rmc_rate)::numeric, 6) AS delta_recipe_minus_rmc,
        ROUND((ur.staging_rate - ur.rmc_rate)::numeric, 6) AS delta_staging_minus_rmc,
        ROUND((ur.staging_rate - ur.recipe_rate)::numeric, 6) AS delta_staging_minus_recipe,
        (ur.rmc_rate IS NOT NULL AND ur.recipe_rate IS NOT NULL
            AND ABS(ur.recipe_rate - ur.rmc_rate) <= 0.001) AS recipe_rmc_ok_0001,
        (ur.rmc_rate IS NOT NULL AND ur.staging_rate IS NOT NULL
            AND ABS(ur.staging_rate - ur.rmc_rate) <= 0.001) AS staging_rmc_ok_0001,
        (ur.recipe_rate IS NOT NULL AND ur.staging_rate IS NOT NULL
            AND ABS(ur.staging_rate - ur.recipe_rate) <= 0.001) AS staging_recipe_ok_0001
    FROM unit_rows ur
    WHERE ur.rmc_rate IS NOT NULL
       OR ur.recipe_rate IS NOT NULL
       OR ur.staging_rate IS NOT NULL
)

SELECT
    wd.pgno,
    wd.catalog_names,
    wd.unit,
    wd.rmc_rate AS latest_rmc_rate,
    wd.rmc_version,
    wd.rmc_billno,
    wd.recipe_rate,
    wd.staging_rate,
    wd.delta_recipe_minus_rmc,
    wd.delta_staging_minus_rmc,
    wd.delta_staging_minus_recipe,
    wd.recipe_rmc_ok_0001,
    wd.staging_rmc_ok_0001,
    wd.staging_recipe_ok_0001
FROM with_delta wd
CROSS JOIN filter_params f
WHERE (
    NOT f.diff_only
    OR (wd.rmc_rate IS NOT NULL AND wd.recipe_rate IS NOT NULL AND ABS(wd.recipe_rate - wd.rmc_rate) > 0.001)
    OR (wd.rmc_rate IS NOT NULL AND wd.staging_rate IS NOT NULL AND ABS(wd.staging_rate - wd.rmc_rate) > 0.001)
    OR (wd.recipe_rate IS NOT NULL AND wd.staging_rate IS NOT NULL AND ABS(wd.staging_rate - wd.recipe_rate) > 0.001)
    OR (wd.rmc_rate IS NULL AND (wd.recipe_rate IS NOT NULL OR wd.staging_rate IS NOT NULL))
    OR (wd.recipe_rate IS NULL AND (wd.rmc_rate IS NOT NULL OR wd.staging_rate IS NOT NULL))
)
ORDER BY wd.pgno, wd.unit;