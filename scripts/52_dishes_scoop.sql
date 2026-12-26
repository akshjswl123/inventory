-- Dishes scoop v2: destination/selected prefix + dishes_scoop + context lookups.
-- Companion: DISHES_SCOOP_V2.md
--
-- Apply on existing DB:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 -f scripts/52_dishes_scoop.sql
-- Then populate:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 \
--     -f scripts/oneoff/populate_dishes_scoop_from_scoop_config_v1.sql

-- ---------------------------------------------------------------------------
-- One row per dish_code: selected_scoop_name = current dishes.dish_name.
-- destination_unit default gm (piece for e.g. water). 1_portion size is per-dish
-- on dishes_scoop (qty_in_grams / qty_in_ml / qty_in_piece) — not a global factor.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.dishes_default_scoop_destination_unit
(
    dish_code text COLLATE pg_catalog."default" NOT NULL,
    destination_unit text COLLATE pg_catalog."default" NOT NULL DEFAULT 'gm',
    selected_scoop_name text COLLATE pg_catalog."default" NOT NULL,
    scoop_name text COLLATE pg_catalog."default" DEFAULT 'gm',
    factor numeric DEFAULT 1,
    source text COLLATE pg_catalog."default" DEFAULT 'dishes',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT dishes_default_scoop_destination_unit_pkey PRIMARY KEY (dish_code),
    CONSTRAINT dishes_default_scoop_destination_unit_dest_check
        CHECK (LOWER(TRIM(destination_unit)) IN ('gm', 'ml', 'piece')),
    CONSTRAINT dishes_default_scoop_destination_unit_dish_code_fkey
        FOREIGN KEY (dish_code) REFERENCES public.dishes (dish_code)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dishes_default_scoop_destination_unit OWNER TO poc;
GRANT ALL ON TABLE public.dishes_default_scoop_destination_unit TO poc;

DROP TRIGGER IF EXISTS dishes_default_scoop_destination_unit_touch_last_updated_at
    ON public.dishes_default_scoop_destination_unit;
CREATE TRIGGER dishes_default_scoop_destination_unit_touch_last_updated_at
    BEFORE UPDATE ON public.dishes_default_scoop_destination_unit
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

-- ---------------------------------------------------------------------------
-- Master scoop rows (per dish_code + core scoop_name + version)
-- scoop_item_id = dish_code; scoop_item_name from dishes_default.selected_scoop_name
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.dishes_scoop
(
    scoop_id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    scoop_item_id text COLLATE pg_catalog."default" NOT NULL,
    scoop_item_name text COLLATE pg_catalog."default" NOT NULL,
    scoop_name text COLLATE pg_catalog."default",
    factor numeric,
    version integer NOT NULL DEFAULT 1,
    status text COLLATE pg_catalog."default" NOT NULL DEFAULT 'active',
    qty_in_grams numeric,
    qty_in_ml numeric,
    qty_in_piece numeric,
    comments text COLLATE pg_catalog."default",
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT dishes_scoop_pkey PRIMARY KEY (scoop_id),
    CONSTRAINT dishes_scoop_destination_unit_fkey
        FOREIGN KEY (scoop_item_id) REFERENCES public.dishes_default_scoop_destination_unit (dish_code)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT dishes_scoop_dishcode_name_version_key
        UNIQUE (scoop_item_id, scoop_name, version)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dishes_scoop OWNER TO poc;
GRANT ALL ON TABLE public.dishes_scoop TO poc;

CREATE INDEX IF NOT EXISTS dishes_scoop_item_id_idx
    ON public.dishes_scoop (TRIM(scoop_item_id));

CREATE INDEX IF NOT EXISTS dishes_scoop_scoop_name_idx
    ON public.dishes_scoop (LOWER(TRIM(scoop_name)));

DROP TRIGGER IF EXISTS dishes_scoop_touch_last_updated_at ON public.dishes_scoop;
CREATE TRIGGER dishes_scoop_touch_last_updated_at
    BEFORE UPDATE ON public.dishes_scoop
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

-- ---------------------------------------------------------------------------
-- Lookups: which scoop_id applies per dish_code for each UI context.
-- Dishes have no purchase-in (drop leftover dishes_in).
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS public.dishes_in CASCADE;

CREATE TABLE IF NOT EXISTS public.dishes_out
(
    dish_code text COLLATE pg_catalog."default" NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text COLLATE pg_catalog."default",
    CONSTRAINT dishes_out_pkey PRIMARY KEY (dish_code, scoop_id),
    CONSTRAINT dishes_out_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.dishes_scoop (scoop_id) ON DELETE CASCADE,
    CONSTRAINT dishes_out_dish_code_fkey
        FOREIGN KEY (dish_code) REFERENCES public.dishes_default_scoop_destination_unit (dish_code)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dishes_out OWNER TO poc;
GRANT ALL ON TABLE public.dishes_out TO poc;

CREATE TABLE IF NOT EXISTS public.dishes_reciepe
(
    dish_code text COLLATE pg_catalog."default" NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text COLLATE pg_catalog."default",
    CONSTRAINT dishes_reciepe_pkey PRIMARY KEY (dish_code, scoop_id),
    CONSTRAINT dishes_reciepe_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.dishes_scoop (scoop_id) ON DELETE CASCADE,
    CONSTRAINT dishes_reciepe_dish_code_fkey
        FOREIGN KEY (dish_code) REFERENCES public.dishes_default_scoop_destination_unit (dish_code)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dishes_reciepe OWNER TO poc;
GRANT ALL ON TABLE public.dishes_reciepe TO poc;

CREATE TABLE IF NOT EXISTS public.dishes_inventory
(
    dish_code text COLLATE pg_catalog."default" NOT NULL,
    scoop_id bigint NOT NULL,
    suffix text COLLATE pg_catalog."default",
    CONSTRAINT dishes_inventory_pkey PRIMARY KEY (dish_code, scoop_id),
    CONSTRAINT dishes_inventory_scoop_id_fkey
        FOREIGN KEY (scoop_id) REFERENCES public.dishes_scoop (scoop_id) ON DELETE CASCADE,
    CONSTRAINT dishes_inventory_dish_code_fkey
        FOREIGN KEY (dish_code) REFERENCES public.dishes_default_scoop_destination_unit (dish_code)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dishes_inventory OWNER TO poc;
GRANT ALL ON TABLE public.dishes_inventory TO poc;

-- Keep selected_scoop_name in sync with current dishes.dish_name
CREATE OR REPLACE FUNCTION public.sync_dishes_default_scoop_from_dishes()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.dish_code IS NULL OR TRIM(NEW.dish_code) = '' THEN
        RETURN NEW;
    END IF;
    INSERT INTO public.dishes_default_scoop_destination_unit (
        dish_code, destination_unit, selected_scoop_name, scoop_name, factor, source
    )
    VALUES (
        TRIM(NEW.dish_code), 'gm', TRIM(NEW.dish_name), 'gm', 1, 'dishes'
    )
    ON CONFLICT (dish_code) DO UPDATE
        SET selected_scoop_name = EXCLUDED.selected_scoop_name;

    UPDATE public.dishes_scoop ds
    SET scoop_item_name = TRIM(NEW.dish_name)
    WHERE TRIM(ds.scoop_item_id) = TRIM(NEW.dish_code)
      AND ds.scoop_item_name IS DISTINCT FROM TRIM(NEW.dish_name);

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS dishes_sync_default_scoop ON public.dishes;
CREATE TRIGGER dishes_sync_default_scoop
    AFTER INSERT OR UPDATE OF dish_name, dish_code ON public.dishes
    FOR EACH ROW
    EXECUTE FUNCTION public.sync_dishes_default_scoop_from_dishes();

-- ---------------------------------------------------------------------------
-- Ensure 1_portion exists. Temporary default: factor 250 gm = 1 portion
-- (per-dish sizes TBD: e.g. veg biryani 300 gm, water 1 piece).
-- Recipe Maker: qty 0.5 × 250 gm = 125 gm until that dish is updated.
-- ---------------------------------------------------------------------------
INSERT INTO public.dishes_scoop (
    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
    qty_in_grams, qty_in_ml, qty_in_piece, comments
)
SELECT
    ddu.dish_code,
    ddu.selected_scoop_name,
    '1_portion',
    250,
    1,
    'active',
    250,
    NULL,
    NULL,
    'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)'
FROM public.dishes_default_scoop_destination_unit ddu
WHERE NOT EXISTS (
    SELECT 1
    FROM public.dishes_scoop s
    WHERE TRIM(s.scoop_item_id) = TRIM(ddu.dish_code)
      AND LOWER(TRIM(s.scoop_name)) = '1_portion'
);

UPDATE public.dishes_scoop s
SET
    factor = 250,
    qty_in_grams = 250,
    qty_in_piece = NULL,
    comments = CASE
        WHEN COALESCE(s.comments, '') ILIKE '%250 gm = 1 portion%' THEN s.comments
        WHEN s.comments IS NULL OR TRIM(s.comments) = '' THEN
            'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)'
        ELSE TRIM(s.comments) || '; temp default: factor 250 gm = 1 portion'
    END
WHERE LOWER(TRIM(s.scoop_name)) = '1_portion'
  AND (s.qty_in_grams IS NULL OR s.qty_in_grams <= 1);

UPDATE public.dishes_reciepe
SET suffix = '_reciepe'
WHERE suffix IS NULL OR TRIM(suffix) = '';

UPDATE public.dishes_out
SET suffix = '_out'
WHERE suffix IS NULL OR TRIM(suffix) = '';

INSERT INTO public.dishes_scoop (
    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
    qty_in_grams, qty_in_ml, qty_in_piece, comments
)
SELECT
    ddu.dish_code,
    ddu.selected_scoop_name,
    LOWER(TRIM(ddu.destination_unit)),
    1,
    1,
    'active',
    CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'gm' THEN 1 ELSE NULL END,
    CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'ml' THEN 1 ELSE NULL END,
    CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'piece' THEN 1 ELSE NULL END,
    'default dest core'
FROM public.dishes_default_scoop_destination_unit ddu
WHERE NOT EXISTS (
    SELECT 1 FROM public.dishes_scoop s
    WHERE TRIM(s.scoop_item_id) = TRIM(ddu.dish_code)
      AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(ddu.destination_unit))
      AND LOWER(TRIM(s.status)) = 'active'
);

INSERT INTO public.dishes_reciepe (dish_code, scoop_id, suffix)
SELECT s.scoop_item_id, s.scoop_id, '_reciepe'
FROM public.dishes_scoop s
JOIN public.dishes_default_scoop_destination_unit ddu
  ON TRIM(ddu.dish_code) = TRIM(s.scoop_item_id)
WHERE LOWER(TRIM(s.status)) = 'active'
  AND (
    LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(ddu.destination_unit))
    OR LOWER(TRIM(s.scoop_name)) = '1_portion'
  )
ON CONFLICT (dish_code, scoop_id) DO UPDATE SET suffix = EXCLUDED.suffix;

INSERT INTO public.dishes_out (dish_code, scoop_id, suffix)
SELECT s.scoop_item_id, s.scoop_id, '_out'
FROM public.dishes_scoop s
JOIN public.dishes_default_scoop_destination_unit ddu
  ON TRIM(ddu.dish_code) = TRIM(s.scoop_item_id)
WHERE LOWER(TRIM(s.status)) = 'active'
  AND (
    LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(ddu.destination_unit))
    OR LOWER(TRIM(s.scoop_name)) = '1_portion'
  )
ON CONFLICT (dish_code, scoop_id) DO UPDATE SET suffix = EXCLUDED.suffix;
