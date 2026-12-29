-- Material consumption snapshot table (one row per pgNo per start/end window).
-- Refresh: SELECT * FROM public.refresh_material_consumption_report('2026-12-06', '2026-12-14');
-- Or: psql -v start="'2026-12-06'" -v end="'2026-12-14'" -f scripts/useful_queries/material_consumption_refresh.sql

CREATE TABLE IF NOT EXISTS public.material_consumption_report
(
    startdate date NOT NULL,
    enddate date NOT NULL,
    itemname text,
    pgno text NOT NULL,
    destination_unit text,
    initial_stock numeric,
    purchases numeric,
    final_stock numeric,
    consumed_qty numeric,
    rate_per_unit numeric,
    consumed_value numeric,
    CONSTRAINT material_consumption_report_window_pgno_key
        UNIQUE (startdate, enddate, pgno)
) TABLESPACE pg_default;

CREATE INDEX IF NOT EXISTS material_consumption_report_window_idx
    ON public.material_consumption_report (startdate, enddate);

CREATE OR REPLACE FUNCTION public.refresh_material_consumption_report(p_start date, p_end date)
RETURNS TABLE (
    startdate date,
    enddate date,
    itemname text,
    pgno text,
    destination_unit text,
    initial_stock numeric,
    purchases numeric,
    final_stock numeric,
    consumed_qty numeric,
    rate_per_unit numeric,
    consumed_value numeric
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
BEGIN
    IF p_start IS NULL OR p_end IS NULL THEN
        RAISE EXCEPTION 'start and end dates are required';
    END IF;
    IF p_end < p_start THEN
        RAISE EXCEPTION 'end date must be on or after start date';
    END IF;

    DELETE FROM public.material_consumption_report r
    WHERE r.startdate = p_start AND r.enddate = p_end;

    INSERT INTO public.material_consumption_report (
        startdate, enddate, itemname, pgno, destination_unit,
        initial_stock, purchases, final_stock, consumed_qty, rate_per_unit, consumed_value
    )
    WITH params AS (
        SELECT p_start AS start_date, p_end AS end_date
    ),
    snapshot_requests AS (
        SELECT 'initial'::text AS snapshot, start_date AS snapshot_date FROM params
        UNION ALL
        SELECT 'final', end_date FROM params
    ),
    baseline_rows AS (
        SELECT
            'stock'::text AS source,
            TRIM(sb.pgno) AS pgno,
            sb.baseline_date,
            sb.id,
            COALESCE(sb.qty_gm, 0) AS qty_gm,
            COALESCE(sb.qty_ml, 0) AS qty_ml,
            COALESCE(sb.qty_piece, 0) AS qty_piece
        FROM public.stock_baselines sb
        UNION ALL
        SELECT
            'kitchen',
            TRIM(kb.pgno),
            kb.baseline_date,
            kb.id,
            COALESCE(kb.qty_gm, 0),
            COALESCE(kb.qty_ml, 0),
            COALESCE(kb.qty_piece, 0)
        FROM public.kitchen_stock_baselines kb
    ),
    ranked_baselines AS (
        SELECT
            sr.snapshot,
            br.*,
            ROW_NUMBER() OVER (
                PARTITION BY sr.snapshot, br.source, br.pgno
                ORDER BY br.baseline_date DESC, br.id DESC
            ) AS rn
        FROM snapshot_requests sr
        JOIN baseline_rows br
            ON br.baseline_date <= sr.snapshot_date
    ),
    baseline_totals AS (
        SELECT
            rb.pgno,
            SUM(rb.qty_gm) FILTER (WHERE rb.snapshot = 'initial') AS initial_gm,
            SUM(rb.qty_ml) FILTER (WHERE rb.snapshot = 'initial') AS initial_ml,
            SUM(rb.qty_piece) FILTER (WHERE rb.snapshot = 'initial') AS initial_piece,
            SUM(rb.qty_gm) FILTER (WHERE rb.snapshot = 'final') AS final_gm,
            SUM(rb.qty_ml) FILTER (WHERE rb.snapshot = 'final') AS final_ml,
            SUM(rb.qty_piece) FILTER (WHERE rb.snapshot = 'final') AS final_piece
        FROM ranked_baselines rb
        WHERE rb.rn = 1
        GROUP BY rb.pgno
    ),
    purchase_totals AS (
        SELECT
            TRIM(oi.pgno) AS pgno,
            SUM(
                oi.qty * CASE LOWER(TRIM(du.destination_unit))
                    WHEN 'gm' THEN COALESCE(rs.qty_in_grams, rs.factor)
                    WHEN 'ml' THEN COALESCE(rs.qty_in_ml, rs.factor)
                    WHEN 'piece' THEN COALESCE(rs.qty_in_piece, rs.factor)
                END
            ) AS purchased_qty
        FROM public.order_items oi
        JOIN public.orders o ON o.id = oi.order_id
        JOIN public.raw_materials_destination_unit du
            ON TRIM(du.pg_no) = TRIM(oi.pgno)
        LEFT JOIN LATERAL (
            SELECT s.qty_in_grams, s.qty_in_ml, s.qty_in_piece, s.factor
            FROM public.raw_materials_scoop s
            WHERE TRIM(s.scoop_item_id) = TRIM(oi.pgno)
              AND (
                    oi.scoop_id = s.scoop_id
                    OR (
                        oi.scoop_id IS NULL
                        AND LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(oi.scoopin))
                    )
              )
            ORDER BY
                CASE WHEN s.scoop_id = oi.scoop_id THEN 0 ELSE 1 END,
                s.version DESC NULLS LAST,
                s.scoop_id DESC
            LIMIT 1
        ) rs ON TRUE
        CROSS JOIN params p
        WHERE o.dt::date >= p.start_date
          AND o.dt::date <= p.end_date
          AND TRIM(COALESCE(oi.pgno, '')) <> ''
          AND oi.qty IS NOT NULL AND oi.qty > 0
          AND LOWER(TRIM(COALESCE(o.billno, ''))) NOT IN ('recipe', 'initail')
        GROUP BY TRIM(oi.pgno)
    ),
    latest_rmc AS (
        SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
            TRIM(r."pgNo") AS pgno,
            r.ratepergram,
            r.rateperml,
            r.rateperpiece
        FROM public.raw_materials_cost r
        WHERE r.version = COALESCE(
            (
                SELECT iv.version
                FROM public.item_versions iv
                WHERE iv.item_type = 'raw_materials_cost'
                  AND iv.item_code = UPPER(TRIM(r."pgNo"))
                LIMIT 1
            ),
            1
        )
        ORDER BY UPPER(TRIM(r."pgNo")), r.last_updated_at DESC NULLS LAST, r.id DESC
    ),
    initail_rate AS (
        SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
            TRIM(r."pgNo") AS pgno,
            NULLIF(r.rateperkg, 0) / 1000.0 AS ratepergram,
            NULLIF(r.rateperlitre, 0) / 1000.0 AS rateperml,
            NULLIF(r.rateperpiece, 0) AS rateperpiece
        FROM public.initail_raw_materail_cost_billno_reciepe r
        ORDER BY UPPER(TRIM(r."pgNo")), r.source_row_id DESC
    ),
    calculated AS (
        SELECT
            p.start_date,
            p.end_date,
            STRING_AGG(DISTINCT NULLIF(TRIM(rm.itemname), ''), ', ' ORDER BY NULLIF(TRIM(rm.itemname), '')) AS itemname,
            TRIM(rm."pgNo") AS pgno,
            LOWER(TRIM(du.destination_unit)) AS destination_unit,
            CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN COALESCE(b.initial_gm, 0)
                WHEN 'ml' THEN COALESCE(b.initial_ml, 0)
                WHEN 'piece' THEN COALESCE(b.initial_piece, 0)
            END AS initial_stock,
            COALESCE(pt.purchased_qty, 0) AS purchases,
            CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN COALESCE(b.final_gm, 0)
                WHEN 'ml' THEN COALESCE(b.final_ml, 0)
                WHEN 'piece' THEN COALESCE(b.final_piece, 0)
            END AS final_stock,
            CASE LOWER(TRIM(du.destination_unit))
                WHEN 'gm' THEN COALESCE(c.ratepergram, i.ratepergram)
                WHEN 'ml' THEN COALESCE(c.rateperml, i.rateperml)
                WHEN 'piece' THEN COALESCE(c.rateperpiece, i.rateperpiece)
            END AS rate_per_unit
        FROM public.raw_materials rm
        JOIN public.raw_materials_destination_unit du
            ON TRIM(du.pg_no) = TRIM(rm."pgNo")
        CROSS JOIN params p
        LEFT JOIN baseline_totals b ON UPPER(b.pgno) = UPPER(TRIM(rm."pgNo"))
        LEFT JOIN purchase_totals pt ON UPPER(pt.pgno) = UPPER(TRIM(rm."pgNo"))
        LEFT JOIN latest_rmc c ON UPPER(c.pgno) = UPPER(TRIM(rm."pgNo"))
        LEFT JOIN initail_rate i ON UPPER(i.pgno) = UPPER(TRIM(rm."pgNo"))
        GROUP BY
            p.start_date, p.end_date, TRIM(rm."pgNo"), LOWER(TRIM(du.destination_unit)),
            b.initial_gm, b.initial_ml, b.initial_piece,
            b.final_gm, b.final_ml, b.final_piece,
            pt.purchased_qty,
            c.ratepergram, c.rateperml, c.rateperpiece,
            i.ratepergram, i.rateperml, i.rateperpiece
    )
    SELECT
        calc.start_date,
        calc.end_date,
        calc.itemname,
        calc.pgno,
        calc.destination_unit,
        calc.initial_stock,
        calc.purchases,
        calc.final_stock,
        calc.initial_stock + calc.purchases - calc.final_stock,
        calc.rate_per_unit,
        ROUND(
            (calc.initial_stock + calc.purchases - calc.final_stock)
            * COALESCE(calc.rate_per_unit, 0),
            2
        )
    FROM calculated calc;

    RETURN QUERY
    SELECT
        r.startdate, r.enddate, r.itemname, r.pgno, r.destination_unit,
        r.initial_stock, r.purchases, r.final_stock, r.consumed_qty,
        r.rate_per_unit, r.consumed_value
    FROM public.material_consumption_report r
    WHERE r.startdate = p_start AND r.enddate = p_end
    ORDER BY r.consumed_value DESC NULLS LAST, r.pgno;
END;
$$;
