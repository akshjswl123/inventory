-- ONE-OFF: P10/p10 case-split → unused P100/P101 (exact TRIM, never UPPER).
-- Order matters: Chop masala data stored as dishcode P10 must move to p10 first.
-- dishes UPDATE CASCADE dest / dishes_out / dishes_reciepe / dishes_inventory / dishes_scoop.
-- Then remaining base-table dish-like columns if the exact old code is still present.
-- Leftover P10/p10 re-inserted on dishes only (no dest) as TODO markers.
--
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/reassign_case_split_dish_codes.sql

BEGIN;

CREATE TEMP TABLE _code_remap (
    old_code text PRIMARY KEY,
    new_code text NOT NULL
) ON COMMIT DROP;

INSERT INTO _code_remap (old_code, new_code) VALUES
    ('p10', 'P100'),
    ('P10', 'P101');

-- ---------------------------------------------------------------------------
-- Step 0: guards
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    r record;
BEGIN
    FOR r IN SELECT old_code, new_code FROM _code_remap LOOP
        IF EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = r.new_code) THEN
            RAISE EXCEPTION 'step0: new code already exists: %', r.new_code;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = r.old_code) THEN
            RAISE EXCEPTION 'step0: old code missing (exact): %', r.old_code;
        END IF;
    END LOOP;
    RAISE NOTICE 'step0 ok: remap p10->P100, P10->P101; new codes free';
END $$;

-- ---------------------------------------------------------------------------
-- Step 1: Chop masala rows stored as P10 → exact catalog p10
-- ---------------------------------------------------------------------------
UPDATE public.recipe_entries
SET dishcode = 'p10', last_updated_at = CURRENT_TIMESTAMP
WHERE TRIM(dishcode) = 'P10'
  AND TRIM(dishname) = 'Chop masala';

UPDATE public.item_versions
SET item_code = 'p10', last_updated_at = CURRENT_TIMESTAMP
WHERE TRIM(item_code) = 'P10';

UPDATE public.dish_cost
SET dish_code = 'p10', last_updated_at = CURRENT_TIMESTAMP
WHERE TRIM(dish_code) = 'P10'
  AND TRIM(dishname) = 'Chop masala';

UPDATE public.dish_cost_lines
SET dish_code = 'p10', last_updated_at = CURRENT_TIMESTAMP
WHERE TRIM(dish_code) = 'P10'
  AND TRIM(dishname) = 'Chop masala';

UPDATE public.dish_cost_staging
SET dish_code = 'p10'
WHERE TRIM(dish_code) = 'P10'
  AND TRIM(dishname) = 'Chop masala';

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.recipe_entries
        WHERE TRIM(dishcode) = 'P10' AND TRIM(dishname) = 'Chop masala'
    ) THEN
        RAISE EXCEPTION 'step1: Chop masala recipe still on P10';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.item_versions WHERE TRIM(item_code) = 'P10'
    ) THEN
        RAISE EXCEPTION 'step1: item_versions still on P10';
    END IF;
    RAISE NOTICE 'step1 ok: Chop masala data now on p10';
END $$;

-- ---------------------------------------------------------------------------
-- Step 2: rename dishes (CASCADE dest/out/reciepe/inventory/scoop)
-- P10 first so it never collides with p10.
-- ---------------------------------------------------------------------------
UPDATE public.dishes d
SET dish_code = m.new_code, last_updated_at = CURRENT_TIMESTAMP
FROM _code_remap m
WHERE TRIM(d.dish_code) = m.old_code
  AND m.old_code = 'P10';

UPDATE public.dishes d
SET dish_code = m.new_code, last_updated_at = CURRENT_TIMESTAMP
FROM _code_remap m
WHERE TRIM(d.dish_code) = m.old_code
  AND m.old_code = 'p10';

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = 'P100') THEN
        RAISE EXCEPTION 'step2: P100 missing after dishes update';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = 'P101') THEN
        RAISE EXCEPTION 'step2: P101 missing after dishes update';
    END IF;
    RAISE NOTICE 'step2 ok: dishes p10->P100, P10->P101 (CASCADE dest/scoop)';
END $$;

-- ---------------------------------------------------------------------------
-- Step 3: any leftover exact old_code on dish-like columns
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    col record;
    m record;
    n bigint;
    sql text;
BEGIN
    FOR col IN
        SELECT c.table_name, c.column_name
        FROM information_schema.columns c
        JOIN information_schema.tables t
          ON t.table_schema = c.table_schema AND t.table_name = c.table_name
        WHERE c.table_schema = 'public'
          AND t.table_type = 'BASE TABLE'
          AND t.table_name <> 'dishes'
          AND (
                c.column_name IN (
                    'dish_code', 'dishcode', 'item_code',
                    'pgNo_or_dishCode', 'pg_no_or_dishcode', 'scoop_item_id'
                )
                OR c.column_name = 'pgNo'
              )
        ORDER BY c.table_name, c.column_name
    LOOP
        FOR m IN SELECT old_code, new_code FROM _code_remap LOOP
            sql := format(
                'SELECT COUNT(*) FROM %I WHERE TRIM(%I) = $1',
                col.table_name, col.column_name
            );
            EXECUTE sql INTO n USING m.old_code;
            IF n > 0 THEN
                sql := format(
                    'UPDATE %I SET %I = $1 WHERE TRIM(%I) = $2',
                    col.table_name, col.column_name, col.column_name
                );
                EXECUTE sql USING m.new_code, m.old_code;
                RAISE NOTICE 'step3: %.% % -> % (% rows)',
                    col.table_name, col.column_name, m.old_code, m.new_code, n;
            END IF;
        END LOOP;
    END LOOP;
    RAISE NOTICE 'step3 ok: remaining exact-code columns';
END $$;

-- ---------------------------------------------------------------------------
-- Step 4: leftover markers on dishes only (unique names, no dest)
-- ---------------------------------------------------------------------------
INSERT INTO public.dishes (dish_name, dish_code)
SELECT 'TODO_FIX leftover p10 Chop masala', 'p10'
WHERE NOT EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = 'p10');

INSERT INTO public.dishes (dish_name, dish_code)
SELECT 'TODO_FIX leftover P10 PROCESSED MASALA OF TIKKA', 'P10'
WHERE NOT EXISTS (SELECT 1 FROM public.dishes WHERE TRIM(dish_code) = 'P10');

-- INSERT dishes fires sync_dishes_default_scoop_from_dishes() (creates dest).
-- Drop leftover dest so costing/wires do not pick P10/p10 back up.
DELETE FROM public.dishes_default_scoop_destination_unit
WHERE TRIM(dish_code) IN ('p10', 'P10');

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.dishes_default_scoop_destination_unit
        WHERE TRIM(dish_code) IN ('p10', 'P10')
    ) THEN
        RAISE EXCEPTION 'step4: leftover P10/p10 still have dest rows';
    END IF;
    RAISE NOTICE 'step4 ok: leftover dishes P10/p10 without dest';
END $$;

COMMIT;
