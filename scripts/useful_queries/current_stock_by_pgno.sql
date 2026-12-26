-- =============================================================================
-- SELECT current stock by pgNo (preview)
-- =============================================================================
-- Live: public.current_stock_by_pgno_v2 (scripts/56_current_stock_by_pgno_v2.sql).
-- Legacy scoop_config view public.current_stock_by_pgno is sunset later
-- (scripts/32_current_stock_by_pgno.sql).
-- Apply: psql ... -f scripts/56_current_stock_by_pgno_v2.sql
-- API: GET /api/current-stock/by-pgno[?pgNo=...]
-- =============================================================================

SELECT *
FROM public.current_stock_by_pgno_v2
ORDER BY "pgNo";
