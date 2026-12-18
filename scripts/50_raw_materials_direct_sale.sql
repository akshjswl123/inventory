-- Raw materials sold direct (not kitchen consumption / recipe stock-out).
-- Apply: docker exec -i poc_db psql -U poc -d poc -f scripts/50_raw_materials_direct_sale.sql
-- (from repo root; mount or copy script into container if needed)

CREATE TABLE IF NOT EXISTS public.raw_materials_direct_sale
(
    pg_no text COLLATE pg_catalog."default" NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT raw_materials_direct_sale_pkey PRIMARY KEY (pg_no)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.raw_materials_direct_sale OWNER TO poc;
GRANT ALL ON TABLE public.raw_materials_direct_sale TO poc;

DROP TRIGGER IF EXISTS raw_materials_direct_sale_touch_last_updated_at
    ON public.raw_materials_direct_sale;
CREATE TRIGGER raw_materials_direct_sale_touch_last_updated_at
    BEFORE UPDATE ON public.raw_materials_direct_sale
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

INSERT INTO public.raw_materials_direct_sale (pg_no)
VALUES
    ('96'),
    ('97'),
    ('98A'),
    ('98B'),
    ('98C'),
    ('98D'),
    ('98E')
ON CONFLICT (pg_no) DO NOTHING;