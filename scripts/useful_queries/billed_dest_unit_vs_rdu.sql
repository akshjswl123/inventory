-- Billed raw materials aggregated by pgNo + join raw_materials_destination_unit.
--
-- Step 1: build temp table (same psql session / Query tab — run this whole file once).
-- Step 2: use the SELECT examples at the bottom, or your own queries on tmp_billed_raw_materials_by_pgno.
--
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     < scripts/useful_queries/billed_dest_unit_vs_rdu.sql

DROP TABLE IF EXISTS tmp_billed_raw_materials_by_pgno;

CREATE TEMP TABLE tmp_billed_raw_materials_by_pgno AS
WITH scoop_ver AS (
  SELECT LOWER(TRIM(iv.item_code)) AS scoop_key, iv.version
  FROM public.item_versions iv
  WHERE iv.item_type = 'scoop_config'
),
scoop_active AS (
  SELECT TRIM(sc.scoop_item_id) AS pgno,
         LOWER(TRIM(sc.scoop_item_name)) AS item_key,
         sc.scoop_name,
         LOWER(TRIM(sc.destination_unit)) AS destination_unit
  FROM public.scoop_config sc
  INNER JOIN scoop_ver sv
    ON sv.scoop_key = LOWER(TRIM(sc.scoop_name)) AND sc.version = sv.version
  WHERE COALESCE(sc.unused, false) = false
),
bill_lines AS (
  SELECT TRIM(oi.pgno) AS pgno, TRIM(oi.itemname) AS bill_itemname, TRIM(oi.scoopin) AS scoopin
  FROM public.order_items oi
  WHERE oi.pgno IS NOT NULL AND TRIM(oi.pgno) <> ''
  UNION ALL
  SELECT TRIM(oe.pgno), TRIM(oe.itemname), TRIM(oe.scoopin)
  FROM public.order_entries oe
  WHERE oe.pgno IS NOT NULL AND TRIM(oe.pgno) <> ''
),
joined AS (
  SELECT DISTINCT
    bl.pgno,
    rm.itemname AS catalog_itemname,
    bl.scoopin,
    sa.destination_unit AS scoop_dest
  FROM bill_lines bl
  INNER JOIN public.raw_materials rm
    ON TRIM(rm."pgNo") = bl.pgno
   AND LOWER(TRIM(rm.itemname)) = LOWER(TRIM(bl.bill_itemname))
  LEFT JOIN scoop_active sa
    ON sa.scoop_name = bl.scoopin
   AND sa.pgno = bl.pgno
   AND sa.item_key = LOWER(TRIM(rm.itemname))
)
SELECT
  pgno,
  STRING_AGG(DISTINCT catalog_itemname, ', ' ORDER BY catalog_itemname) AS catalog_names,
  STRING_AGG(DISTINCT scoopin, ', ' ORDER BY scoopin) AS scoops_on_bills,
  STRING_AGG(DISTINCT scoop_dest, ', ' ORDER BY scoop_dest)
    FILTER (WHERE scoop_dest IS NOT NULL) AS dest_from_bill_scoops
FROM joined
GROUP BY pgno;

CREATE INDEX ON tmp_billed_raw_materials_by_pgno (pgno);

-- ---------------------------------------------------------------------------
-- Joined view (bills + RDU)
-- ---------------------------------------------------------------------------
SELECT
  b.pgno AS "pgNo",
  b.catalog_names,
  b.scoops_on_bills,
  b.dest_from_bill_scoops,
  LOWER(TRIM(rdu.destination_unit)) AS rdu_destination_unit,
  rdu.purchase_unit,
  rdu.scoop_factor,
  rdu.conversion_chain,
  CASE
    WHEN rdu.pg_no IS NULL THEN 'no_rdu_row'
    WHEN b.dest_from_bill_scoops IS NULL THEN 'scoop_join_failed'
    WHEN LOWER(TRIM(rdu.destination_unit)) <> ALL (
      SELECT LOWER(TRIM(x))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) THEN 'dest_mismatch'
    WHEN (
      SELECT COUNT(DISTINCT LOWER(TRIM(x)))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) > 1 THEN 'multiple_dest_on_bills'
    ELSE 'ok'
  END AS match_status
FROM tmp_billed_raw_materials_by_pgno b
LEFT JOIN public.raw_materials_destination_unit rdu
  ON TRIM(rdu.pg_no) = b.pgno
ORDER BY match_status, b.pgno;

-- ---------------------------------------------------------------------------
-- Summary counts
-- ---------------------------------------------------------------------------
SELECT
  COUNT(*) AS billed_unique_pgnos,
  COUNT(*) FILTER (WHERE match_status = 'ok') AS ok_count,
  COUNT(*) FILTER (WHERE match_status = 'dest_mismatch') AS dest_mismatch,
  COUNT(*) FILTER (WHERE match_status = 'no_rdu_row') AS missing_rdu_row,
  COUNT(*) FILTER (WHERE match_status = 'scoop_join_failed') AS scoop_join_failed,
  COUNT(*) FILTER (WHERE match_status = 'multiple_dest_on_bills') AS multiple_dest_on_bills
FROM (
  SELECT
    b.pgno,
    CASE
      WHEN rdu.pg_no IS NULL THEN 'no_rdu_row'
      WHEN b.dest_from_bill_scoops IS NULL THEN 'scoop_join_failed'
      WHEN LOWER(TRIM(rdu.destination_unit)) <> ALL (
        SELECT LOWER(TRIM(x))
        FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
        WHERE TRIM(x) <> ''
      ) THEN 'dest_mismatch'
      WHEN (
        SELECT COUNT(DISTINCT LOWER(TRIM(x)))
        FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
        WHERE TRIM(x) <> ''
      ) > 1 THEN 'multiple_dest_on_bills'
      ELSE 'ok'
    END AS match_status
  FROM tmp_billed_raw_materials_by_pgno b
  LEFT JOIN public.raw_materials_destination_unit rdu
    ON TRIM(rdu.pg_no) = b.pgno
) s;

-- ---------------------------------------------------------------------------
-- Problems only (re-run in same session after temp table exists):
--   SELECT ... FROM tmp_billed_raw_materials_by_pgno b
--   LEFT JOIN public.raw_materials_destination_unit rdu ON ...
--   WHERE match_status <> 'ok';
-- ---------------------------------------------------------------------------
SELECT
  b.pgno AS "pgNo",
  b.catalog_names,
  b.dest_from_bill_scoops,
  LOWER(TRIM(rdu.destination_unit)) AS rdu_destination_unit,
  b.scoops_on_bills,
  rdu.purchase_unit,
  CASE
    WHEN rdu.pg_no IS NULL THEN 'no_rdu_row'
    WHEN b.dest_from_bill_scoops IS NULL THEN 'scoop_join_failed'
    WHEN LOWER(TRIM(rdu.destination_unit)) <> ALL (
      SELECT LOWER(TRIM(x))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) THEN 'dest_mismatch'
    WHEN (
      SELECT COUNT(DISTINCT LOWER(TRIM(x)))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) > 1 THEN 'multiple_dest_on_bills'
    ELSE 'ok'
  END AS match_status
FROM tmp_billed_raw_materials_by_pgno b
LEFT JOIN public.raw_materials_destination_unit rdu
  ON TRIM(rdu.pg_no) = b.pgno
WHERE
  rdu.pg_no IS NULL
  OR b.dest_from_bill_scoops IS NULL
  OR LOWER(TRIM(rdu.destination_unit)) <> ALL (
    SELECT LOWER(TRIM(x))
    FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
    WHERE TRIM(x) <> ''
  )
  OR (
    SELECT COUNT(DISTINCT LOWER(TRIM(x)))
    FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
    WHERE TRIM(x) <> ''
  ) > 1
ORDER BY match_status, b.pgno;