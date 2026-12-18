-- PetPooja menu snapshot: 3 Dec 2026 items export (base price fields for dish_cost / margin work)
-- Source CSV: data/petpoojas_menu_3Dec_items_442353_2026-12-03.csv
-- Join to dish_cost: dishcodepetpoojaId.petpooja_item_id = item_id::text -> dish_cost.dish_code
-- Run:  psql ... -f scripts/petpooja_menu_3_dec.sql
-- Load: ./scripts/petpooja_menu_3_dec_import.sh

CREATE TABLE IF NOT EXISTS public.petpooja_menu_3_dec
(
    item_id bigint NOT NULL,
    category_name text COLLATE pg_catalog."default",
    item_name text COLLATE pg_catalog."default" NOT NULL,
    online_name text COLLATE pg_catalog."default",
    short_code text COLLATE pg_catalog."default",
    item_base_price numeric(12,4),
    container_charge numeric(12,4),
    dietary text COLLATE pg_catalog."default",
    item_rank integer,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT petpooja_menu_3_dec_pkey PRIMARY KEY (item_id),
    CONSTRAINT petpooja_menu_3_dec_short_code_key UNIQUE (short_code)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.petpooja_menu_3_dec OWNER TO poc;
GRANT ALL ON TABLE public.petpooja_menu_3_dec TO poc;
GRANT SELECT ON TABLE public.petpooja_menu_3_dec TO mcp_reader;

DROP TRIGGER IF EXISTS petpooja_menu_3_dec_touch_last_updated_at ON public.petpooja_menu_3_dec;
CREATE TRIGGER petpooja_menu_3_dec_touch_last_updated_at
    BEFORE UPDATE ON public.petpooja_menu_3_dec
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();