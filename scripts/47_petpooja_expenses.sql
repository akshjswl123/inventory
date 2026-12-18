-- Petpooja expense report lines (expenses.html)
-- Apply: psql -h localhost -p 5433 -U poc -d poc -f scripts/47_petpooja_expenses.sql

CREATE TABLE IF NOT EXISTS public.petpooja_expenses
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    expense_date date NOT NULL,
    reason text COLLATE pg_catalog."default" NOT NULL,
    amount_inr numeric(12, 2) NOT NULL,
    explanation text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    employee text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    paid_from text COLLATE pg_catalog."default" NOT NULL DEFAULT '',
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT petpooja_expenses_pkey PRIMARY KEY (id)
) TABLESPACE pg_default;

ALTER TABLE IF EXISTS public.petpooja_expenses OWNER TO poc;
GRANT ALL ON TABLE public.petpooja_expenses TO poc;

-- Same calendar day + reason can repeat (e.g. two Groceries); amount + explanation distinguish lines.
CREATE UNIQUE INDEX IF NOT EXISTS petpooja_expenses_line_key
    ON public.petpooja_expenses (expense_date, reason, amount_inr, explanation);

DROP TRIGGER IF EXISTS petpooja_expenses_touch_last_updated_at ON public.petpooja_expenses;
CREATE TRIGGER petpooja_expenses_touch_last_updated_at
    BEFORE UPDATE ON public.petpooja_expenses
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();