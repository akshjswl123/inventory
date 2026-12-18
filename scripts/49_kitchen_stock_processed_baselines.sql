-- Kitchen processed-dish stock baselines (non-D dish_code from dishes)
-- Apply: psql -h localhost -p 5433 -U poc -d poc -f scripts/49_kitchen_stock_processed_baselines.sql

CREATE TABLE IF NOT EXISTS public.kitchen_stock_processed_baselines
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    dish_code text COLLATE pg_catalog."default" NOT NULL,
    dish_name text COLLATE pg_catalog."default" NOT NULL,
    baseline_date date NOT NULL,
    qty numeric NOT NULL,
    destination_unit text COLLATE pg_catalog."default" NOT NULL DEFAULT 'gm',
    verified_by text COLLATE pg_catalog."default",
    status text COLLATE pg_catalog."default" NOT NULL DEFAULT 'ACTIVE',
    remarks text COLLATE pg_catalog."default",
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by text COLLATE pg_catalog."default",
    CONSTRAINT kitchen_stock_processed_baselines_pkey PRIMARY KEY (id),
    CONSTRAINT kitchen_stock_processed_baselines_status_check
        CHECK (LOWER(TRIM(status)) IN ('active', 'retired'))
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.kitchen_stock_processed_baselines OWNER TO poc;
GRANT ALL ON TABLE public.kitchen_stock_processed_baselines TO poc;

CREATE UNIQUE INDEX IF NOT EXISTS kitchen_stock_processed_baselines_one_active_per_dish
    ON public.kitchen_stock_processed_baselines (TRIM(dish_code))
    WHERE LOWER(TRIM(status)) = 'active';

DROP TRIGGER IF EXISTS kitchen_stock_processed_baselines_touch_last_updated_at
    ON public.kitchen_stock_processed_baselines;
CREATE TRIGGER kitchen_stock_processed_baselines_touch_last_updated_at
    BEFORE UPDATE ON public.kitchen_stock_processed_baselines
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();