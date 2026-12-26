-- =============================================================================
-- tmp_billed_raw_materials_by_pgno — create, populate, query
-- =============================================================================
-- Aggregates every pgNo that appears on purchase bills (order_items + order_entries)
-- joined to raw_materials (pgNo + item name), with destination units from the
-- scoop used on each bill line (active versioned scoop_config).
--
-- Run entire file in one psql session (Query tab or docker exec -i):
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     < scripts/useful_queries/billed_raw_materials_by_pgno_temp.sql
-- =============================================================================

-- 1) CREATE + POPULATE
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

CREATE INDEX tmp_billed_raw_materials_by_pgno_pgno_idx
  ON tmp_billed_raw_materials_by_pgno (pgno);

-- 2) ROW COUNT (after populate)
SELECT COUNT(*) AS rows_in_temp_table FROM tmp_billed_raw_materials_by_pgno;

-- 3) JOIN raw_materials_destination_unit (full list)
SELECT
  b.pgno AS "pgNo",
  b.catalog_names,
  b.scoops_on_bills,
  b.dest_from_bill_scoops,
  LOWER(TRIM(rdu.destination_unit)) AS rdu_destination_unit,
  rdu.purchase_unit,
  rdu.scoop_factor,
  rdu.conversion_chain
FROM tmp_billed_raw_materials_by_pgno b
LEFT JOIN public.raw_materials_destination_unit rdu
  ON TRIM(rdu.pg_no) = b.pgno
ORDER BY b.pgno;

-- 4) JOIN + match status (problems only: change WHERE to see all)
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
ORDER BY match_status, b.pgno;

-- 5) Same columns as full join — only rows where RDU dest <> bill scoop dest(s)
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
    WHEN rdu.pg_no IS NULL THEN 'missing_rdu'
    WHEN b.dest_from_bill_scoops IS NULL THEN 'missing_bill_scoop_dest'
    WHEN LOWER(TRIM(rdu.destination_unit)) <> ALL (
      SELECT LOWER(TRIM(x))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) THEN 'unit_mismatch'
    WHEN (
      SELECT COUNT(DISTINCT LOWER(TRIM(x)))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    ) > 1 THEN 'multiple_dest_on_bills'
    ELSE 'ok'
  END AS diff_reason
FROM tmp_billed_raw_materials_by_pgno b
LEFT JOIN public.raw_materials_destination_unit rdu
  ON TRIM(rdu.pg_no) = b.pgno
WHERE
  rdu.pg_no IS NULL
  OR b.dest_from_bill_scoops IS NULL
  OR (
    rdu.pg_no IS NOT NULL
    AND b.dest_from_bill_scoops IS NOT NULL
    AND LOWER(TRIM(rdu.destination_unit)) <> ALL (
      SELECT LOWER(TRIM(x))
      FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
      WHERE TRIM(x) <> ''
    )
  )
  OR (
    SELECT COUNT(DISTINCT LOWER(TRIM(x)))
    FROM unnest(string_to_array(b.dest_from_bill_scoops, ',')) AS x
    WHERE TRIM(x) <> ''
  ) > 1
ORDER BY diff_reason, b.pgno;