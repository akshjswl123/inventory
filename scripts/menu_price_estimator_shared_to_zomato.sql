-- Menu price estimator sheet (Akash) — Zomato pricing share export.
-- Source CSV: data/MenuPriceEstimatorCopy of DishCostBasePrice  BY AKASH_SharedToZomato.csv
-- Column A in the sheet is blank; import uses columns B onward.
-- Run:  psql ... -f scripts/menu_price_estimator_shared_to_zomato.sql
-- Load: ./scripts/menu_price_estimator_shared_to_zomato_import.sh

CREATE TABLE IF NOT EXISTS public.menu_price_estimator_shared_to_zomato
(
    petpooja_item_id bigint NOT NULL,
    dish_code text COLLATE pg_catalog."default",
    item_name text COLLATE pg_catalog."default" NOT NULL,
    cost numeric(12, 6),
    labour numeric(12, 4),
    packaging numeric(12, 4),
    commission_pct text COLLATE pg_catalog."default",
    margin_pct text COLLATE pg_catalog."default",
    gst_pct text COLLATE pg_catalog."default",
    dine_service_charge_pct text COLLATE pg_catalog."default",
    formulated_price numeric(12, 6),
    zoma_current_menu_price_calc numeric(12, 6),
    actual_margin_pct numeric(12, 4),
    margin_amount numeric(12, 6),
    zoma_current_menu_price_listed numeric(12, 4),
    existing_recd_1 numeric(12, 4),
    to_be_sent numeric(12, 6),
    existing_recd_2 numeric(12, 4),
    item_name_dup text COLLATE pg_catalog."default",
    sheet_col_u numeric(12, 4),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT menu_price_estimator_shared_to_zomato_pkey PRIMARY KEY (petpooja_item_id)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.menu_price_estimator_shared_to_zomato OWNER TO poc;
GRANT ALL ON TABLE public.menu_price_estimator_shared_to_zomato TO poc;
GRANT SELECT ON TABLE public.menu_price_estimator_shared_to_zomato TO mcp_reader;

DROP TRIGGER IF EXISTS menu_price_estimator_shared_to_zomato_touch_last_updated_at
    ON public.menu_price_estimator_shared_to_zomato;
CREATE TRIGGER menu_price_estimator_shared_to_zomato_touch_last_updated_at
    BEFORE UPDATE ON public.menu_price_estimator_shared_to_zomato
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();