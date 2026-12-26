-- Inventory (_inventory) scoop per pgNo for store / kitchen raw baselines.
-- Gaps: catalog or ACTIVE stock_baselines with no raw_materials_inventory row.
--
-- Run: docker exec -i poc_db psql -U poc -d poc -f scripts/useful_queries/stock_baselines_inventory_scoops.sql

WITH inventory_scoop AS (
    SELECT DISTINCT ON (TRIM(rmi.pg_no))
        TRIM(rmi.pg_no) AS pgno,
        rms.scoop_id,
        LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_inventory') AS inventory_scoop_wire,
        TRIM(rms.scoop_name) AS inventory_scoop_core,
        LOWER(TRIM(COALESCE(rdu.destination_unit, 'gm'))) AS destination_unit,
        CASE LOWER(TRIM(COALESCE(rdu.destination_unit, 'gm')))
            WHEN 'gm' THEN COALESCE(rms.qty_in_grams, rms.factor, 1)
            WHEN 'ml' THEN COALESCE(rms.qty_in_ml, rms.factor, 1)
            WHEN 'piece' THEN COALESCE(rms.qty_in_piece, rms.factor, 1)
            ELSE COALESCE(rms.factor, 1)
        END AS inventory_factor
    FROM public.raw_materials_inventory rmi
    INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
    LEFT JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = TRIM(rmi.pg_no)
    WHERE LOWER(TRIM(rms.status)) = 'active'
    ORDER BY TRIM(rmi.pg_no), rms.version DESC, rms.scoop_id DESC
),
catalog AS (
    SELECT TRIM(rm."pgNo") AS pgno,
           MIN(TRIM(rm.itemname)) AS catalog_name
    FROM public.raw_materials rm
    WHERE rm."pgNo" IS NOT NULL AND TRIM(rm."pgNo") <> ''
    GROUP BY TRIM(rm."pgNo")
),
active_bl AS (
    SELECT DISTINCT ON (TRIM(pgno))
        TRIM(pgno) AS pgno,
        baseline_date
    FROM public.stock_baselines
    WHERE LOWER(TRIM(status)) = 'active'
    ORDER BY TRIM(pgno), baseline_date DESC, id DESC
)
SELECT
    c.pgno,
    c.catalog_name,
    ab.baseline_date AS active_baseline_date,
    inv.inventory_scoop_wire,
    inv.inventory_scoop_core,
    inv.destination_unit,
    inv.inventory_factor,
    CASE WHEN inv.pgno IS NULL THEN true ELSE false END AS missing_inventory_lookup
FROM catalog c
LEFT JOIN inventory_scoop inv ON inv.pgno = c.pgno
LEFT JOIN active_bl ab ON ab.pgno = c.pgno
ORDER BY missing_inventory_lookup DESC, c.pgno;
