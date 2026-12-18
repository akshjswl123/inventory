-- Saved analyses for analysis_creator.html / analysis.html
-- Apply on existing DB: psql -h localhost -p 5433 -U poc -d poc -f scripts/46_saved_sql_analyses.sql

CREATE TABLE IF NOT EXISTS public.saved_sql_analyses
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    analysis_name text COLLATE pg_catalog."default" NOT NULL,
    analysis_description text COLLATE pg_catalog."default",
    sql_query text COLLATE pg_catalog."default" NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT saved_sql_analyses_pkey PRIMARY KEY (id),
    CONSTRAINT saved_sql_analyses_name_key UNIQUE (analysis_name)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.saved_sql_analyses OWNER TO poc;
GRANT ALL ON TABLE public.saved_sql_analyses TO poc;

DROP TRIGGER IF EXISTS saved_sql_analyses_touch_last_updated_at ON public.saved_sql_analyses;
CREATE TRIGGER saved_sql_analyses_touch_last_updated_at
    BEFORE UPDATE ON public.saved_sql_analyses
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();