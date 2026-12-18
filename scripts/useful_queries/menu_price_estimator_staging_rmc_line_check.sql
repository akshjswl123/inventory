-- =============================================================================
-- menu_price_estimator_shared_to_zomato → latest dish_cost_staging → RMC line check
-- =============================================================================
-- Staging rows come from recipe_entries via dish_cost_cases.sql (Recipe Maker
-- "Calculate cost" / calculate-all-to-staging). Processed child dishes roll up
-- recursively; raw lines use public.raw_materials_cost.
--
-- Analysis rules (this script only — no app change):
--   • Latest staging per dish = dish_total with max dish_cost_version (per dish_code).
--   • Ingredient lines use the same dish_code + dish_cost_version as that total.
--   • Raw recipe lines → rate from raw_materials_cost (pgNo @ line cost_version):
--       gm  → COALESCE(ratepergram, rateperml)
--       ml  → COALESCE(rateperml, ratepergram)   (1 gm = 1 ml for comparison)
--       piece → rateperpiece
--   • Processed lines (ingredient is another dish) → child rate per gm/ml from
--       dish_cost_staging dish_total for child dish_code in the SAME dish_cost_version
--       run (rate_per_destination_unit / rate), not raw_materials_cost.
--
-- TEMP tables (one psql session):
--   menu_price_estimator_matched
--   staging_latest_total
--   staging_latest_lines_rmc_check
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc \
--     -f scripts/useful_queries/menu_price_estimator_staging_rmc_line_check.sql
-- =============================================================================

CREATE OR REPLACE FUNCTION pg_temp.norm_name(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(trim(regexp_replace(upper(coalesce(t,'')), '\s+', ' ', 'g')), '');
$$;

CREATE OR REPLACE FUNCTION pg_temp.strip_paren(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT pg_temp.norm_name(regexp_replace(coalesce(t,''), '\s*\([^)]*\)', '', 'g'));
$$;

CREATE OR REPLACE FUNCTION pg_temp.rmc_rate_for_unit(
  unit text, ratepergram numeric, rateperml numeric, rateperpiece numeric
) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE lower(trim(coalesce(unit, '')))
    WHEN 'gm' THEN coalesce(nullif(ratepergram, 0), nullif(rateperml, 0))
    WHEN 'ml' THEN coalesce(nullif(rateperml, 0), nullif(ratepergram, 0))
    WHEN 'piece' THEN rateperpiece
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.units_compatible(a text, b text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT
    lower(trim(coalesce(a, ''))) = lower(trim(coalesce(b, '')))
    OR (
      lower(trim(coalesce(a, ''))) IN ('gm', 'ml')
      AND lower(trim(coalesce(b, ''))) IN ('gm', 'ml')
    );
$$;

-- ---------------------------------------------------------------------------
-- 1) Sheet rows → dish_code (dish_cost published = reference for linkage)
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS menu_price_estimator_matched;
CREATE TEMP TABLE menu_price_estimator_matched AS
WITH sheet AS (
  SELECT m.*, pg_temp.norm_name(m.item_name) AS n, pg_temp.strip_paren(m.item_name) AS n2
  FROM menu_price_estimator_shared_to_zomato m
),
by_code AS (
  SELECT s.petpooja_item_id, dc.dish_code, dc.dishname, dc.dish_cost AS published_dish_cost, 'dish_code'::text AS match_how
  FROM sheet s
  JOIN dish_cost dc ON dc.dish_code = s.dish_code
  WHERE s.dish_code IS NOT NULL AND trim(s.dish_code) <> ''
),
by_name AS (
  SELECT DISTINCT ON (s.petpooja_item_id)
    s.petpooja_item_id, dc.dish_code, dc.dishname, dc.dish_cost, 'dish_cost_name'::text
  FROM sheet s
  JOIN dish_cost dc ON pg_temp.norm_name(dc.dishname) IN (s.n, s.n2) OR pg_temp.strip_paren(dc.dishname) IN (s.n, s.n2)
  WHERE NOT EXISTS (SELECT 1 FROM by_code b WHERE b.petpooja_item_id = s.petpooja_item_id)
  ORDER BY s.petpooja_item_id, dc.dish_code
),
via_dishes AS (
  SELECT DISTINCT ON (s.petpooja_item_id)
    s.petpooja_item_id, dc.dish_code, dc.dishname, dc.dish_cost, 'dishes_name'::text
  FROM sheet s
  JOIN dishes d ON pg_temp.norm_name(d.dish_name) IN (s.n, s.n2) OR pg_temp.strip_paren(d.dish_name) IN (s.n, s.n2)
  JOIN dish_cost dc ON dc.dish_code = d.dish_code
  WHERE NOT EXISTS (SELECT 1 FROM by_code b WHERE b.petpooja_item_id = s.petpooja_item_id)
    AND NOT EXISTS (SELECT 1 FROM by_name b WHERE b.petpooja_item_id = s.petpooja_item_id)
  ORDER BY s.petpooja_item_id, dc.dish_code
),
u AS (
  SELECT * FROM by_code
  UNION ALL SELECT * FROM by_name
  UNION ALL SELECT * FROM via_dishes
),
pick AS (
  SELECT DISTINCT ON (petpooja_item_id)
    petpooja_item_id, dish_code, dishname, published_dish_cost, match_how
  FROM u
  ORDER BY petpooja_item_id, dish_code
)
SELECT
  p.petpooja_item_id,
  upper(trim(p.dish_code)) AS dish_code,
  p.dishname,
  p.published_dish_cost,
  p.match_how,
  s.item_name AS sheet_item_name,
  s.cost AS sheet_cost
FROM pick p
JOIN menu_price_estimator_shared_to_zomato s ON s.petpooja_item_id = p.petpooja_item_id;

CREATE INDEX ON menu_price_estimator_matched (dish_code);

-- ---------------------------------------------------------------------------
-- 2) Latest dish_cost_staging dish_total per matched dish_code
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS staging_latest_total;
CREATE TEMP TABLE staging_latest_total AS
WITH totals AS (
  SELECT
    upper(trim(st.dish_code)) AS dish_code,
    trim(st.dishname) AS dishname,
    st.dish_cost_version::integer AS staging_run_version,
    nullif(trim(st.dish_cost), '')::numeric AS staging_dish_cost,
    nullif(trim(st.line_cost), '')::numeric AS staging_line_total,
    CASE
      WHEN upper(trim(coalesce(st.incomplete, ''))) IN ('TRUE', 'T', '1', 'YES') THEN true
      ELSE false
    END AS incomplete,
    trim(st.cost_calculation) AS cost_calculation
  FROM dish_cost_staging st
  WHERE lower(trim(coalesce(st.row_kind, ''))) = 'dish_total'
    AND trim(coalesce(st.dish_code, '')) <> ''
),
latest AS (
  SELECT DISTINCT ON (dish_code)
    t.*
  FROM totals t
  INNER JOIN menu_price_estimator_matched m ON m.dish_code = t.dish_code
  ORDER BY dish_code, staging_run_version DESC, staging_line_total DESC NULLS LAST
)
SELECT * FROM latest;

CREATE INDEX ON staging_latest_total (dish_code);

-- ---------------------------------------------------------------------------
-- 3) Line audit: raw → RMC; processed → child dish_total in same staging run
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS staging_latest_lines_rmc_check;
CREATE TEMP TABLE staging_latest_lines_rmc_check AS
WITH staging_dish_totals AS (
  SELECT
    upper(trim(st.dish_code)) AS dish_code,
    st.dish_cost_version::integer AS staging_run_version,
    nullif(trim(st.dish_cost), '')::numeric AS child_dish_cost,
    coalesce(
      nullif(trim(st.rate_per_destination_unit), '')::numeric,
      nullif(trim(st.rate), '')::numeric
    ) AS child_rate_per_unit,
    coalesce(
      nullif(trim(st.destination_unit), ''),
      nullif(trim(st.out_unit), '')
    ) AS child_rate_unit
  FROM dish_cost_staging st
  WHERE lower(trim(coalesce(st.row_kind, ''))) = 'dish_total'
    AND trim(coalesce(st.dish_code, '')) <> ''
),
lines AS (
  SELECT
    lt.dish_code,
    lt.staging_run_version,
    coalesce(nullif(trim(st.cost_version), '')::integer, 1) AS cost_version,
    coalesce(nullif(trim(st.recipe_version), '')::integer, 1) AS recipe_version,
    st.row_kind,
    st.line_kind,
    trim(st.itemname) AS itemname,
    trim(st."pgNo_or_dishCode") AS pgno_or_dishcode,
    nullif(trim(st.qty), '')::numeric AS qty,
    nullif(trim(st.scoop_factor), '')::numeric AS scoop_factor,
    trim(st.destination_unit) AS destination_unit,
    nullif(trim(st.rate), '')::numeric AS staging_rate,
    nullif(trim(st.line_cost), '')::numeric AS staging_line_cost,
    trim(st.cost_calculation) AS cost_calculation,
    CASE
      WHEN upper(trim(coalesce(st.incomplete, ''))) IN ('TRUE', 'T', '1', 'YES') THEN true
      ELSE false
    END AS line_incomplete
  FROM staging_latest_total lt
  JOIN dish_cost_staging st
    ON upper(trim(st.dish_code)) = lt.dish_code
   AND st.dish_cost_version::integer = lt.staging_run_version
  WHERE lower(trim(coalesce(st.row_kind, ''))) = 'line'
),
enriched AS (
  SELECT
    l.*,
    m.sheet_item_name,
    m.sheet_cost,
    lt.staging_line_total AS dish_staging_total,
    CASE
      WHEN lower(trim(coalesce(l.line_kind, ''))) = 'raw' THEN 'raw'
      WHEN lower(trim(coalesce(l.line_kind, ''))) = 'processed' THEN 'processed'
      ELSE 'other'
    END AS line_class,
    r.ratepergram,
    r.rateperml,
    r.rateperpiece,
    r.based_on_billno AS rmc_billno,
    r.version AS rmc_version,
    pg_temp.rmc_rate_for_unit(l.destination_unit, r.ratepergram, r.rateperml, r.rateperpiece) AS rmc_effective_rate,
    round(
      (
        pg_temp.rmc_rate_for_unit(l.destination_unit, r.ratepergram, r.rateperml, r.rateperpiece)
        * coalesce(l.scoop_factor, 1)
        * coalesce(l.qty, 0)
      )::numeric,
      4
    ) AS rmc_expected_line_cost,
    ct.child_dish_cost,
    ct.child_rate_per_unit,
    ct.child_rate_unit,
    round(
      (
        ct.child_rate_per_unit
        * coalesce(l.scoop_factor, 1)
        * coalesce(l.qty, 0)
      )::numeric,
      4
    ) AS child_expected_line_cost,
    CASE
      WHEN lower(trim(coalesce(l.line_kind, ''))) = 'raw' THEN 'raw_materials_cost'
      WHEN lower(trim(coalesce(l.line_kind, ''))) = 'processed' THEN 'child_dish_staging'
      ELSE 'other'
    END AS rate_source
  FROM lines l
  INNER JOIN menu_price_estimator_matched m ON m.dish_code = l.dish_code
  INNER JOIN staging_latest_total lt ON lt.dish_code = l.dish_code
  LEFT JOIN raw_materials_cost r
    ON upper(trim(r."pgNo")) = upper(trim(l.pgno_or_dishcode))
   AND r.version = l.cost_version
   AND lower(trim(coalesce(l.line_kind, ''))) = 'raw'
  LEFT JOIN staging_dish_totals ct
    ON upper(trim(l.pgno_or_dishcode)) = ct.dish_code
   AND ct.staging_run_version = l.staging_run_version
   AND lower(trim(coalesce(l.line_kind, ''))) = 'processed'
),
scored AS (
  SELECT
    e.*,
    CASE
      WHEN e.line_class = 'raw' THEN e.rmc_effective_rate
      WHEN e.line_class = 'processed' THEN e.child_rate_per_unit
      ELSE NULL
    END AS reference_rate,
    CASE
      WHEN e.line_class = 'raw' THEN e.rmc_expected_line_cost
      WHEN e.line_class = 'processed' THEN e.child_expected_line_cost
      ELSE NULL
    END AS reference_expected_line_cost
  FROM enriched e
)
SELECT
  s.*,
  CASE
    WHEN s.line_class = 'other' THEN 'n/a'
    WHEN s.line_class = 'processed' AND s.child_rate_per_unit IS NULL THEN 'child_staging_missing'
    WHEN s.line_class = 'processed'
     AND NOT pg_temp.units_compatible(s.destination_unit, s.child_rate_unit) THEN 'child_unit_mismatch'
    WHEN s.line_class = 'raw' AND s.rmc_effective_rate IS NULL THEN 'rmc_rate_missing'
    WHEN s.staging_rate IS NULL AND s.reference_rate IS NULL THEN 'both_rates_null'
    WHEN s.staging_rate IS NULL THEN 'staging_rate_missing'
    WHEN s.reference_rate IS NULL THEN 'reference_rate_missing'
    WHEN abs(s.staging_rate - s.reference_rate) <= 0.0001 THEN 'rate_ok'
    ELSE 'rate_mismatch'
  END AS rate_check,
  CASE
    WHEN s.line_class = 'other' THEN 'n/a'
    WHEN s.line_class = 'processed' AND s.child_rate_per_unit IS NULL THEN 'child_staging_missing'
    WHEN s.staging_line_cost IS NULL AND s.reference_expected_line_cost IS NULL THEN 'both_null'
    WHEN s.staging_line_cost IS NULL OR s.reference_expected_line_cost IS NULL THEN 'line_cost_missing'
    WHEN abs(coalesce(s.staging_line_cost, 0) - coalesce(s.reference_expected_line_cost, 0)) <= 0.01 THEN 'line_cost_ok'
    ELSE 'line_cost_mismatch'
  END AS line_cost_check
FROM scored s;

\echo '=== A) Matched sheet vs latest staging dish_total ==='
SELECT
  count(DISTINCT m.dish_code) AS matched_dish_codes,
  count(*) AS matched_sheet_rows,
  count(DISTINCT lt.dish_code) AS has_latest_staging_total,
  count(DISTINCT m.dish_code) FILTER (WHERE lt.dish_code IS NULL) AS no_staging_total,
  count(DISTINCT m.dish_code) FILTER (
    WHERE lt.staging_line_total IS NOT NULL AND abs(m.sheet_cost - lt.staging_line_total) <= 0.01
  ) AS sheet_equals_staging,
  count(DISTINCT m.dish_code) FILTER (
    WHERE lt.staging_line_total IS NOT NULL AND abs(m.sheet_cost - lt.staging_line_total) > 1
  ) AS sheet_staging_delta_gt_1
FROM menu_price_estimator_matched m
LEFT JOIN staging_latest_total lt ON lt.dish_code = m.dish_code;

\echo '=== B) Line rate/cost vs reference (raw=RMC, processed=child dish staging) ==='
SELECT
  line_class,
  rate_source,
  rate_check,
  line_cost_check,
  count(*) AS lines
FROM staging_latest_lines_rmc_check
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;

\echo '=== C) Sheet vs staging |delta| > 1 ==='
SELECT
  m.dish_code,
  m.sheet_item_name,
  m.sheet_cost,
  lt.staging_line_total,
  lt.staging_run_version,
  round((m.sheet_cost - lt.staging_line_total)::numeric, 4) AS delta,
  lt.incomplete
FROM menu_price_estimator_matched m
JOIN staging_latest_total lt ON lt.dish_code = m.dish_code
WHERE lt.staging_line_total IS NOT NULL
  AND abs(m.sheet_cost - lt.staging_line_total) > 1
ORDER BY abs(m.sheet_cost - lt.staging_line_total) DESC;

\echo '=== D) Raw line issues vs RMC @ cost_version ==='
SELECT
  dish_code,
  staging_run_version,
  itemname,
  pgno_or_dishcode,
  destination_unit,
  cost_version,
  staging_rate,
  reference_rate AS rmc_rate,
  staging_line_cost,
  reference_expected_line_cost AS expected_line_cost,
  rate_check,
  line_cost_check,
  rmc_billno,
  cost_calculation
FROM staging_latest_lines_rmc_check
WHERE line_class = 'raw'
  AND (rate_check NOT IN ('rate_ok', 'n/a')
    OR line_cost_check NOT IN ('line_cost_ok', 'n/a', 'both_null'))
ORDER BY dish_code, itemname;

\echo '=== F) Processed line issues vs child dish_total (same dish_cost_version) ==='
SELECT
  dish_code,
  staging_run_version,
  itemname,
  pgno_or_dishcode AS child_dish_code,
  destination_unit,
  child_rate_unit,
  staging_rate,
  child_rate_per_unit AS child_staging_rate_per_unit,
  child_dish_cost AS child_staging_dish_cost,
  staging_line_cost,
  reference_expected_line_cost AS expected_line_cost,
  rate_check,
  line_cost_check,
  cost_calculation
FROM staging_latest_lines_rmc_check
WHERE line_class = 'processed'
  AND (rate_check NOT IN ('rate_ok', 'n/a')
    OR line_cost_check NOT IN ('line_cost_ok', 'n/a', 'both_null'))
ORDER BY dish_code, itemname;

\echo '=== E) Matched dishes with no staging at all ==='
SELECT m.dish_code, m.sheet_item_name, m.sheet_cost, m.match_how
FROM menu_price_estimator_matched m
LEFT JOIN staging_latest_total lt ON lt.dish_code = m.dish_code
WHERE lt.dish_code IS NULL
ORDER BY m.dish_code;