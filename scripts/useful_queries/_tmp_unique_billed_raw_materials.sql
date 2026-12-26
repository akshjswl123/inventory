-- Requires tmp_billed_raw_materials_by_pgno — run billed_raw_materials_by_pgno_temp.sql first
-- (or run only the CREATE TEMP TABLE block from that file).
--
-- Unique counts:
SELECT
  COUNT(*) AS unique_pgnos,
  (
    SELECT COUNT(*)
    FROM (
      SELECT DISTINCT bl.pgno, rm.itemname
      FROM (
        SELECT TRIM(oi.pgno) AS pgno, TRIM(oi.itemname) AS bill_itemname
        FROM public.order_items oi
        WHERE oi.pgno IS NOT NULL AND TRIM(oi.pgno) <> ''
        UNION ALL
        SELECT TRIM(oe.pgno), TRIM(oe.itemname)
        FROM public.order_entries oe
        WHERE oe.pgno IS NOT NULL AND TRIM(oe.pgno) <> ''
      ) bl
      INNER JOIN public.raw_materials rm
        ON TRIM(rm."pgNo") = bl.pgno
       AND LOWER(TRIM(rm.itemname)) = LOWER(TRIM(bl.bill_itemname))
    ) p
  ) AS unique_pgno_and_name_pairs
FROM tmp_billed_raw_materials_by_pgno;

-- Full list from temp table + RDU:
SELECT
  b.pgno AS "pgNo",
  b.catalog_names,
  b.scoops_on_bills,
  b.dest_from_bill_scoops,
  LOWER(TRIM(rdu.destination_unit)) AS rdu_destination_unit,
  rdu.purchase_unit
FROM tmp_billed_raw_materials_by_pgno b
LEFT JOIN public.raw_materials_destination_unit rdu
  ON TRIM(rdu.pg_no) = b.pgno
ORDER BY b.pgno;