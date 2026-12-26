-- TEMPORARY lookup for dish_cost_cases dest-rate fallback (ratePer.csv).
-- Not live raw_materials_cost. Drop this table + the marked CTE in
-- scripts/useful_queries/dish_cost_cases.sql when recipe fill is retired.
-- Rates are per kg / litre / piece (sheet scale), not per gm/ml.
-- Run:  psql ... -f scripts/initail_raw_materail_cost_billno_reciepe.sql
-- Load: ./scripts/initail_raw_materail_cost_billno_reciepe_import.sh

CREATE TABLE IF NOT EXISTS public.initail_raw_materail_cost_billno_reciepe
(
    source_row_id bigint NOT NULL,
    "pgNo" text COLLATE pg_catalog."default" NOT NULL,
    item_names text[] COLLATE pg_catalog."default",
    rateperkg numeric(16, 4),
    rateperlitre numeric(16, 4),
    rateperpiece numeric(16, 4),
    based_on_billno text COLLATE pg_catalog."default" NOT NULL DEFAULT 'recipe',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT initail_raw_materail_cost_billno_reciepe_pkey PRIMARY KEY (source_row_id)
) TABLESPACE pg_default;

CREATE INDEX IF NOT EXISTS initail_raw_materail_cost_billno_reciepe_pgno_idx
    ON public.initail_raw_materail_cost_billno_reciepe (upper(trim("pgNo")));

ALTER TABLE IF EXISTS public.initail_raw_materail_cost_billno_reciepe OWNER TO poc;
GRANT ALL ON TABLE public.initail_raw_materail_cost_billno_reciepe TO poc;
GRANT SELECT ON TABLE public.initail_raw_materail_cost_billno_reciepe TO mcp_reader;

DROP TRIGGER IF EXISTS initail_raw_materail_cost_billno_reciepe_touch_last_updated_at
    ON public.initail_raw_materail_cost_billno_reciepe;
CREATE TRIGGER initail_raw_materail_cost_billno_reciepe_touch_last_updated_at
    BEFORE UPDATE ON public.initail_raw_materail_cost_billno_reciepe
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();