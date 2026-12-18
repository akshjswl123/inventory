-- Petpooja executive sales summary sections (executive_summary.html)
-- Apply: psql -h localhost -p 5433 -U poc -d poc -f scripts/48_petpooja_executive_summary.sql

CREATE TABLE IF NOT EXISTS public.petpooja_executive_summary
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    period_start date NOT NULL,
    period_end date NOT NULL,
    section text COLLATE pg_catalog."default" NOT NULL,
    column1 text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    column2 text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    column3 text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    column4 text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    column5 text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT petpooja_executive_summary_pkey PRIMARY KEY (id)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.petpooja_executive_summary OWNER TO poc;
GRANT ALL ON TABLE public.petpooja_executive_summary TO poc;

CREATE UNIQUE INDEX IF NOT EXISTS petpooja_executive_summary_line_key
    ON public.petpooja_executive_summary (
        period_start,
        period_end,
        section,
        column1,
        column2,
        column3,
        column4,
        column5
    );

DROP TRIGGER IF EXISTS petpooja_executive_summary_touch_last_updated_at ON public.petpooja_executive_summary;
CREATE TRIGGER petpooja_executive_summary_touch_last_updated_at
    BEFORE UPDATE ON public.petpooja_executive_summary
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();