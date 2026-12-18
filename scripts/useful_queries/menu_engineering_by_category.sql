-- Menu engineering (Star / Plowhorse / Puzzle / Dog) per POS category
-- Popularity and contribution margin vs category medians. All areas.
--
-- pgAdmin / Query Tool: edit ONLY the two dates in report_params below ('YYYY-MM-DD'), then run all.
-- Server in pgAdmin: Local Postgres → database poc.

WITH report_params AS (
    SELECT
        '2026-09-25'::date AS start_date,   -- <<< change start (inclusive)
        '2026-12-06'::date AS end_date      -- <<< change end (inclusive)
),
lines AS (
    SELECT
        l.id,
        l.report_date,
        l.item_name,
        l.area,
        l.qty,
        l.price,
        l.sub_total,
        l.final_total,
        l.category
    FROM public.item_report_lines l
    CROSS JOIN report_params p
    WHERE l.report_date >= p.start_date
      AND l.report_date <= p.end_date
),
item_category AS (
    SELECT item_name, category
    FROM (
        SELECT
            MIN(item_name) AS item_name,
            TRIM(category) AS category,
            ROW_NUMBER() OVER (
                PARTITION BY LOWER(TRIM(MIN(item_name)))
                ORDER BY COUNT(*) DESC, TRIM(category)
            ) AS rn
        FROM lines
        WHERE NULLIF(TRIM(category), '') IS NOT NULL
        GROUP BY LOWER(TRIM(item_name)), TRIM(category)
    ) x
    WHERE rn = 1
),
lines_enriched AS (
    SELECT
        l.*,
        dm.dishcode,
        dc.dish_cost
    FROM lines l
    LEFT JOIN LATERAL (
        SELECT m.dishcode
        FROM public.dinein_menu m
        WHERE (
            UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
            AND (
                (TRIM(COALESCE(m.online_display_name, '')) <> ''
                 AND LOWER(TRIM(m.online_display_name)) = LOWER(TRIM(l.item_name)))
                OR LOWER(TRIM(m.dishname)) = LOWER(TRIM(l.item_name))
                OR public.normalize_pos_item_name(m.online_display_name)
                    = public.normalize_pos_item_name(l.item_name)
                OR public.normalize_pos_item_name(m.dishname)
                    = public.normalize_pos_item_name(l.item_name)
            )
        )
        OR (
            UPPER(TRIM(l.area)) NOT IN ('ZOMATO', 'SWIGGY')
            AND LOWER(TRIM(m.dishname)) = LOWER(TRIM(l.item_name))
        )
        ORDER BY m.version DESC, m.last_updated_at DESC, m.id DESC
        LIMIT 1
    ) dm ON TRUE
    LEFT JOIN LATERAL (
        SELECT d.dish_cost
        FROM public.dish_cost d
        WHERE UPPER(TRIM(d.dish_code)) = UPPER(TRIM(dm.dishcode))
          AND TRIM(COALESCE(dm.dishcode, '')) <> ''
        ORDER BY d.last_updated_at DESC, d.id DESC
        LIMIT 1
    ) dc ON TRUE
),
sales AS (
    SELECT
        item_name,
        SUM(qty)::numeric AS sum_qty,
        AVG(price)::numeric AS avg_price,
        SUM(COALESCE(final_total, sub_total, price * qty))::numeric AS revenue,
        (
            array_agg(dish_cost ORDER BY qty DESC NULLS LAST, id DESC)
            FILTER (WHERE dish_cost IS NOT NULL AND dish_cost > 0)
        )[1] AS dish_cost,
        (
            array_agg(dishcode ORDER BY qty DESC NULLS LAST, id DESC)
            FILTER (WHERE TRIM(COALESCE(dishcode, '')) <> '')
        )[1] AS dish_code
    FROM lines_enriched
    GROUP BY LOWER(TRIM(item_name)), item_name
),
items AS (
    SELECT
        s.item_name,
        COALESCE(ic.category, '(no category)') AS category,
        s.dish_code,
        s.sum_qty,
        ROUND(s.avg_price, 2) AS avg_price,
        ROUND(COALESCE(s.dish_cost, 0), 2) AS dish_cost,
        ROUND(
            CASE
                WHEN s.sum_qty > 0 AND s.revenue > 0
                THEN s.revenue / s.sum_qty
                ELSE s.avg_price
            END,
            2
        ) AS avg_sell_per_unit,
        ROUND(
            (
                CASE
                    WHEN s.sum_qty > 0 AND s.revenue > 0
                    THEN s.revenue / s.sum_qty
                    ELSE COALESCE(s.avg_price, 0)
                END
            ) - COALESCE(s.dish_cost, 0),
            2
        ) AS contribution_margin,
        ROUND(COALESCE(s.dish_cost, 0) * s.sum_qty, 2) AS total_food_cost
    FROM sales s
    LEFT JOIN item_category ic ON LOWER(TRIM(ic.item_name)) = LOWER(TRIM(s.item_name))
),
cat_stats AS (
    SELECT
        category,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY sum_qty) AS median_qty,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY contribution_margin) AS median_cm
    FROM items
    GROUP BY category
),
classified AS (
    SELECT
        i.*,
        cs.median_qty,
        cs.median_cm,
        CASE
            WHEN i.sum_qty >= cs.median_qty AND i.contribution_margin >= cs.median_cm THEN 'Star'
            WHEN i.sum_qty >= cs.median_qty AND i.contribution_margin < cs.median_cm THEN 'Plowhorse'
            WHEN i.sum_qty < cs.median_qty AND i.contribution_margin >= cs.median_cm THEN 'Puzzle'
            ELSE 'Dog'
        END AS menu_class
    FROM items i
    INNER JOIN cat_stats cs ON cs.category = i.category
)
SELECT
    c.*,
    (SELECT start_date FROM report_params) AS report_start_date,
    (SELECT end_date FROM report_params) AS report_end_date
FROM classified c
ORDER BY category, menu_class, sum_qty DESC, item_name;