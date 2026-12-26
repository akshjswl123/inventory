-- Inventory In lines with no scoop_id after Neon sync / scoop bridge.
-- analysis.html: `link` column is a clickable Fix bill cell.
-- Opens: index.html?tab=in&billNo=&dt=&pgNo=

SELECT
    o.dt::date AS bill_dt,
    o.vendor,
    TRIM(o.billno) AS billno,
    TRIM(oi.pgno) AS "pgNo",
    TRIM(oi.itemname) AS itemname,
    TRIM(oi.scoopin) AS scoopin,
    oi.qty,
    CASE
        WHEN o.dt IS NULL THEN NULL
        WHEN TRIM(COALESCE(o.billno, '')) = '' THEN NULL
        WHEN LOWER(TRIM(o.billno)) IN ('recipe', 'initail') THEN NULL
        ELSE
            'index.html?tab=in&billNo='
            || replace(replace(replace(TRIM(o.billno), '%', '%25'), '&', '%26'), '+', '%2B')
            || '&dt=' || to_char(o.dt::timestamp, 'YYYY-MM-DD')
            || CASE
                WHEN TRIM(COALESCE(oi.pgno, '')) = '' THEN ''
                ELSE
                    '&pgNo='
                    || replace(replace(replace(TRIM(oi.pgno), '%', '%25'), '&', '%26'), ' ', '%20')
               END
    END AS link
FROM public.order_items oi
INNER JOIN public.orders o ON o.id = oi.order_id
WHERE oi.scoop_id IS NULL
  AND NULLIF(TRIM(oi.scoopin), '') IS NOT NULL
  AND o.dt IS NOT NULL
  AND LOWER(TRIM(COALESCE(o.billno, ''))) NOT IN ('recipe', 'initail')
ORDER BY o.dt, o.vendor, TRIM(o.billno), TRIM(oi.pgno), oi.id;
