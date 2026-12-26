-- =============================================================================
-- REMOVED: current_stock_by_pgno_as_of(date)
-- Live stock is public.current_stock_by_pgno_v2. Legacy current_stock_by_pgno sunset later.
-- Apply: psql -h localhost -p 5433 -U poc -d poc -f scripts/33_current_stock_by_pgno_as_of.sql
-- =============================================================================

DROP FUNCTION IF EXISTS public.current_stock_by_pgno_as_of(date);