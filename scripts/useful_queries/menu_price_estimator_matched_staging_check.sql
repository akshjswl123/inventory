-- =============================================================================
-- menu_price_estimator_shared_to_zomato — matched to dish_cost vs staging line total
-- =============================================================================
-- Superseded for full analysis by menu_price_estimator_staging_rmc_line_check.sql
-- (latest dish_cost_version per dish + raw_materials_cost line audit).
--
-- Staging total: max dish_cost_version per dish_code, row_kind = dish_total.
--
-- Run:
--   docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/menu_price_estimator_matched_staging_check.sql
-- =============================================================================

CREATE OR REPLACE FUNCTION pg_temp.norm_name(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(trim(regexp_replace(upper(coalesce(t,'')), '\s+', ' ', 'g')), '');
$$;

CREATE OR REPLACE FUNCTION pg_temp.strip_paren(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT pg_temp.norm_name(regexp_replace(coalesce(t,''), '\s*\([^)]*\)', '', 'g'));
$$;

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
  p.dish_code,
  p.dishname,
  p.published_dish_cost,
  p.match_how,
  s.item_name AS sheet_item_name,
  s.cost AS sheet_cost
FROM pick p
JOIN menu_price_estimator_shared_to_zomato s ON s.petpooja_item_id = p.petpooja_item_id;

CREATE INDEX ON menu_price_estimator_matched (dish_code);

DROP TABLE IF EXISTS menu_price_estimator_matched_staging;
CREATE TEMP TABLE menu_price_estimator_matched_staging AS
WITH staging_rows AS (
  SELECT
    upper(trim(st.dish_code)) AS dish_code,
    st.dish_cost_version::integer AS staging_version,
    nullif(st.line_cost, '')::numeric AS staging_line_total,
    nullif(st.dish_cost, '')::numeric AS staging_dish_cost_col
  FROM dish_cost_staging st
  WHERE lower(trim(coalesce(st.row_kind, ''))) = 'dish_total'
    AND trim(coalesce(st.dish_code, '')) <> ''
),
picked_staging AS (
  SELECT DISTINCT ON (sr.dish_code)
    sr.dish_code,
    sr.staging_version,
    sr.staging_line_total,
    sr.staging_dish_cost_col
  FROM staging_rows sr
  ORDER BY sr.dish_code, sr.staging_version DESC
)
SELECT
  m.*,
  p.staging_version,
  NULL::integer AS item_versions_staging_version,
  p.staging_line_total,
  p.staging_dish_cost_col,
  CASE WHEN p.staging_line_total IS NULL THEN NULL ELSE m.sheet_cost - p.staging_line_total END AS sheet_minus_staging,
  CASE WHEN p.staging_line_total IS NULL THEN NULL ELSE m.published_dish_cost - p.staging_line_total END AS published_minus_staging
FROM menu_price_estimator_matched m
LEFT JOIN picked_staging p ON p.dish_code = m.dish_code;

\echo '--- Summary ---'
SELECT
  count(*) AS matched_rows,
  count(*) FILTER (WHERE staging_line_total IS NOT NULL) AS has_staging_line_total,
  count(*) FILTER (WHERE staging_line_total IS NULL) AS no_staging_dish_total_row,
  count(*) FILTER (
    WHERE staging_line_total IS NOT NULL AND abs(sheet_cost - staging_line_total) > 1
  ) AS sheet_vs_staging_delta_gt_1
FROM menu_price_estimator_matched_staging;

\echo '--- |sheet_cost - staging line_total| > 1 ---'
SELECT
  dish_code,
  sheet_item_name,
  sheet_cost,
  published_dish_cost,
  staging_line_total,
  staging_version,
  item_versions_staging_version,
  round((sheet_cost - staging_line_total)::numeric, 4) AS delta
FROM menu_price_estimator_matched_staging
WHERE staging_line_total IS NOT NULL
  AND abs(sheet_cost - staging_line_total) > 1
ORDER BY abs(sheet_cost - staging_line_total) DESC;

\echo '--- Matched but no dish_total in dish_cost_staging ---'
SELECT dish_code, sheet_item_name, sheet_cost, published_dish_cost, match_how
FROM menu_price_estimator_matched_staging
WHERE staging_line_total IS NULL
ORDER BY dish_code;