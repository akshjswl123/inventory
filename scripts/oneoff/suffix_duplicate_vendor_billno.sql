-- ONE-OFF: same vendor + same billno on different dates.
-- Keep the earliest order's billno. Later rows get orig||2, orig||3, …
-- (skip numbers already used as billno). Fix-bill lookup is billno-only.
--
-- Also retarget latest raw_materials_cost.based_on_billno when that pgNo
-- sits on a renamed order (e.g. tika sauce on the extra 26113336).
-- Does not rewrite dish_cost_lines — run Query Calculate cost (all) after.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/suffix_duplicate_vendor_billno.sql

BEGIN;

CREATE TEMP TABLE _billno_rename (
    order_id bigint PRIMARY KEY,
    vendor text NOT NULL,
    old_billno text NOT NULL,
    new_billno text NOT NULL,
    dt date
) ON COMMIT DROP;

DO $$
DECLARE
    rec RECORD;
    suffix int;
    candidate text;
BEGIN
    FOR rec IN
        WITH ranked AS (
            SELECT
                o.id,
                TRIM(o.vendor) AS vendor,
                TRIM(o.billno) AS orig,
                o.dt::date AS dt,
                ROW_NUMBER() OVER (
                    PARTITION BY TRIM(o.vendor), TRIM(o.billno)
                    ORDER BY o.dt ASC NULLS LAST, o.id ASC
                ) AS rn,
                COUNT(*) OVER (
                    PARTITION BY TRIM(o.vendor), TRIM(o.billno)
                ) AS cnt
            FROM public.orders o
            WHERE NULLIF(TRIM(o.billno), '') IS NOT NULL
        )
        SELECT id, vendor, orig, dt, rn
        FROM ranked
        WHERE cnt > 1
          AND rn > 1
        ORDER BY vendor, orig, rn
    LOOP
        suffix := rec.rn;
        LOOP
            candidate := rec.orig || suffix::text;
            EXIT WHEN NOT EXISTS (
                SELECT 1
                FROM public.orders o
                WHERE TRIM(o.billno) = candidate
            )
            AND NOT EXISTS (
                SELECT 1
                FROM _billno_rename m
                WHERE m.new_billno = candidate
            );
            suffix := suffix + 1;
        END LOOP;

        UPDATE public.orders
        SET billno = candidate
        WHERE id = rec.id;

        INSERT INTO _billno_rename (order_id, vendor, old_billno, new_billno, dt)
        VALUES (rec.id, rec.vendor, rec.orig, candidate, rec.dt);
    END LOOP;
END $$;

UPDATE public.raw_materials_cost r
SET
    based_on_billno = m.new_billno,
    last_updated_at = CURRENT_TIMESTAMP
FROM _billno_rename m
INNER JOIN public.order_items oi
    ON oi.order_id = m.order_id
WHERE TRIM(oi.pgno) = TRIM(r."pgNo")
  AND TRIM(r.based_on_billno) = m.old_billno
  AND r.version = COALESCE(
      (
          SELECT iv.version
          FROM public.item_versions iv
          WHERE iv.item_type = 'raw_materials_cost'
            AND iv.item_code = UPPER(TRIM(r."pgNo"))
          LIMIT 1
      ),
      1
  );

SELECT order_id, vendor, old_billno, new_billno, dt
FROM _billno_rename
ORDER BY vendor, old_billno, dt, order_id;

COMMIT;
