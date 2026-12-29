-- POS item report: staging = CSV lines as-is; item_report_lines = summed per invoice+date+item+area.
-- Re-import of the same dates: replace staging for those dates, then refresh lines from staging.

CREATE TABLE IF NOT EXISTS public.item_report_staging
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    load_id uuid NOT NULL,
    report_date date NOT NULL,
    invoice_no text NOT NULL,
    item_name text NOT NULL,
    area text NOT NULL,
    qty numeric NOT NULL,
    event_timestamp timestamp with time zone,
    payment_type text,
    order_type text,
    price numeric,
    sub_total numeric,
    discount numeric,
    tax numeric,
    final_total numeric,
    status text,
    table_no text,
    server_name text,
    covers numeric,
    variation text,
    category text,
    group_name text,
    hsn text,
    phone text,
    customer_name text,
    address text,
    gst text,
    assign_to text,
    non_taxable numeric,
    line_total numeric,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT item_report_staging_pkey PRIMARY KEY (id)
) TABLESPACE pg_default;

CREATE INDEX IF NOT EXISTS item_report_staging_report_date_idx
    ON public.item_report_staging (report_date);

CREATE TABLE IF NOT EXISTS public.item_report_lines
(
    id bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    report_date date NOT NULL,
    invoice_no text NOT NULL,
    item_name text NOT NULL,
    area text NOT NULL,
    qty numeric NOT NULL,
    event_timestamp timestamp with time zone,
    payment_type text,
    order_type text,
    price numeric,
    sub_total numeric,
    discount numeric,
    tax numeric,
    final_total numeric,
    status text,
    table_no text,
    server_name text,
    covers numeric,
    variation text,
    category text,
    group_name text,
    hsn text,
    phone text,
    customer_name text,
    address text,
    gst text,
    assign_to text,
    non_taxable numeric,
    line_total numeric,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT item_report_lines_pkey PRIMARY KEY (id),
    CONSTRAINT item_report_lines_invoice_date_item_area_key
        UNIQUE (invoice_no, report_date, item_name, area)
) TABLESPACE pg_default;

DROP TRIGGER IF EXISTS item_report_lines_touch_last_updated_at ON public.item_report_lines;
CREATE TRIGGER item_report_lines_touch_last_updated_at
    BEFORE UPDATE ON public.item_report_lines
    FOR EACH ROW EXECUTE FUNCTION public.touch_last_updated_at();

-- Rebuild summed lines for the given calendar dates from staging (pgAdmin: after COPY into staging).
CREATE OR REPLACE FUNCTION public.refresh_item_report_lines_for_dates(p_dates date[])
RETURNS TABLE (
    dates_count integer,
    staging_rows bigint,
    lines_rows bigint,
    sum_qty numeric,
    sum_final_total numeric
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_dates IS NULL OR cardinality(p_dates) = 0 THEN
        RETURN QUERY SELECT 0, 0::bigint, 0::bigint, 0::numeric, 0::numeric;
        RETURN;
    END IF;

    DELETE FROM public.item_report_lines
    WHERE report_date = ANY (p_dates);

    INSERT INTO public.item_report_lines (
        report_date, invoice_no, item_name, area, qty,
        event_timestamp, payment_type, order_type, price, sub_total, discount, tax,
        final_total, status, table_no, server_name, covers, variation, category,
        group_name, hsn, phone, customer_name, address, gst, assign_to,
        non_taxable, line_total
    )
    SELECT
        s.report_date,
        s.invoice_no,
        s.item_name,
        s.area,
        SUM(s.qty),
        MIN(s.event_timestamp),
        (array_agg(s.payment_type ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.payment_type), '') IS NOT NULL))[1],
        (array_agg(s.order_type ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.order_type), '') IS NOT NULL))[1],
        MAX(s.price),
        SUM(s.sub_total),
        SUM(s.discount),
        SUM(s.tax),
        SUM(s.final_total),
        (array_agg(s.status ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.status), '') IS NOT NULL))[1],
        (array_agg(s.table_no ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.table_no), '') IS NOT NULL))[1],
        (array_agg(s.server_name ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.server_name), '') IS NOT NULL))[1],
        MAX(s.covers),
        (array_agg(s.variation ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.variation), '') IS NOT NULL))[1],
        (array_agg(s.category ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.category), '') IS NOT NULL))[1],
        (array_agg(s.group_name ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.group_name), '') IS NOT NULL))[1],
        (array_agg(s.hsn ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.hsn), '') IS NOT NULL))[1],
        (array_agg(s.phone ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.phone), '') IS NOT NULL))[1],
        (array_agg(s.customer_name ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.customer_name), '') IS NOT NULL))[1],
        (array_agg(s.address ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.address), '') IS NOT NULL))[1],
        (array_agg(s.gst ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.gst), '') IS NOT NULL))[1],
        (array_agg(s.assign_to ORDER BY s.event_timestamp NULLS LAST, s.id)
            FILTER (WHERE NULLIF(TRIM(s.assign_to), '') IS NOT NULL))[1],
        SUM(s.non_taxable),
        SUM(s.line_total)
    FROM public.item_report_staging s
    WHERE s.report_date = ANY (p_dates)
    GROUP BY s.report_date, s.invoice_no, s.item_name, s.area;

    RETURN QUERY
    SELECT
        cardinality(p_dates),
        (SELECT COUNT(*) FROM public.item_report_staging WHERE report_date = ANY (p_dates)),
        (SELECT COUNT(*) FROM public.item_report_lines WHERE report_date = ANY (p_dates)),
        (SELECT COALESCE(SUM(qty), 0) FROM public.item_report_lines WHERE report_date = ANY (p_dates)),
        (SELECT COALESCE(SUM(final_total), 0) FROM public.item_report_lines WHERE report_date = ANY (p_dates));
END;
$$;
