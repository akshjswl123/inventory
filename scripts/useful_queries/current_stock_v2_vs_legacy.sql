-- Assert current_stock_by_pgno_v2 qty equals legacy current_stock_by_pgno.
-- Expected: 0 rows (same baseline + in/out window; only scoop table source changed).
--
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/current_stock_v2_vs_legacy.sql

WITH o AS (
    SELECT TRIM("pgNo") AS pgno,
           current_stock_gm AS gm,
           current_stock_ml AS ml,
           current_stock_piece AS piece
    FROM public.current_stock_by_pgno
),
n AS (
    SELECT TRIM("pgNo") AS pgno,
           current_stock_gm AS gm,
           current_stock_ml AS ml,
           current_stock_piece AS piece
    FROM public.current_stock_by_pgno_v2
)
SELECT
    COALESCE(o.pgno, n.pgno) AS pgno,
    o.gm AS legacy_gm,
    n.gm AS v2_gm,
    ROUND((COALESCE(n.gm, 0) - COALESCE(o.gm, 0))::numeric, 4) AS d_gm,
    o.ml AS legacy_ml,
    n.ml AS v2_ml,
    ROUND((COALESCE(n.ml, 0) - COALESCE(o.ml, 0))::numeric, 4) AS d_ml,
    o.piece AS legacy_piece,
    n.piece AS v2_piece,
    ROUND((COALESCE(n.piece, 0) - COALESCE(o.piece, 0))::numeric, 4) AS d_piece
FROM o
FULL OUTER JOIN n ON o.pgno = n.pgno
WHERE COALESCE(o.gm, 0) IS DISTINCT FROM COALESCE(n.gm, 0)
   OR COALESCE(o.ml, 0) IS DISTINCT FROM COALESCE(n.ml, 0)
   OR COALESCE(o.piece, 0) IS DISTINCT FROM COALESCE(n.piece, 0)
ORDER BY ABS(COALESCE(n.gm, 0) - COALESCE(o.gm, 0)) DESC, pgno;
