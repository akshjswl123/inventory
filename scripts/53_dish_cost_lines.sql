-- dish_cost_lines: per-line dish cost (same shape as dish_cost_staging) using v2 scoops.
-- Apply:
--   docker exec -i poc_db psql -U poc -d poc -v ON_ERROR_STOP=1 -f scripts/53_dish_cost_lines.sql

CREATE TABLE IF NOT EXISTS public.dish_cost_lines
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    row_kind text COLLATE pg_catalog."default",
    dish_code text COLLATE pg_catalog."default",
    dishname text COLLATE pg_catalog."default",
    dish_case text COLLATE pg_catalog."default",
    line_kind text COLLATE pg_catalog."default",
    itemname text COLLATE pg_catalog."default",
    "pgNo_or_dishCode" text COLLATE pg_catalog."default",
    receipescoop text COLLATE pg_catalog."default",
    qty text COLLATE pg_catalog."default",
    destination_unit text COLLATE pg_catalog."default",
    scoop_factor text COLLATE pg_catalog."default",
    scoop_source text COLLATE pg_catalog."default",
    scoop_id text COLLATE pg_catalog."default",
    scoop_core text COLLATE pg_catalog."default",
    rate text COLLATE pg_catalog."default",
    line_cost text COLLATE pg_catalog."default",
    is_usable_in_other_dish text COLLATE pg_catalog."default",
    out_scoop text COLLATE pg_catalog."default",
    qty_of_scoops text COLLATE pg_catalog."default",
    out_unit text COLLATE pg_catalog."default",
    out_factor text COLLATE pg_catalog."default",
    dish_cost text COLLATE pg_catalog."default",
    cost_of_one_scoop text COLLATE pg_catalog."default",
    rate_per_destination_unit text COLLATE pg_catalog."default",
    incomplete text COLLATE pg_catalog."default",
    cost_calculation text COLLATE pg_catalog."default",
    billno text COLLATE pg_catalog."default",
    bill_dt text COLLATE pg_catalog."default",
    dish_cost_version text COLLATE pg_catalog."default" DEFAULT '1',
    recipe_version text COLLATE pg_catalog."default",
    cost_version text COLLATE pg_catalog."default",
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT dish_cost_lines_pkey PRIMARY KEY (id)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.dish_cost_lines OWNER TO poc;
GRANT ALL ON TABLE public.dish_cost_lines TO poc;

CREATE INDEX IF NOT EXISTS dish_cost_lines_dish_code_version_idx
    ON public.dish_cost_lines (
        (UPPER(TRIM(dish_code))),
        ((NULLIF(TRIM(dish_cost_version), ''))::integer) DESC
    );

DROP TRIGGER IF EXISTS dish_cost_lines_touch_last_updated_at ON public.dish_cost_lines;
CREATE TRIGGER dish_cost_lines_touch_last_updated_at
    BEFORE UPDATE ON public.dish_cost_lines
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

ALTER TABLE public.dish_cost_lines ADD COLUMN IF NOT EXISTS billno text;
ALTER TABLE public.dish_cost_lines ADD COLUMN IF NOT EXISTS bill_dt text;
