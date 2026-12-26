-- =============================================================================
-- Dish cost — CASE 1, CASE 2, CASE 3
-- =============================================================================
-- One statement (safe for the Query tab). Edit params at the top.
-- NULL or '' = no filter. Costs for every dish are solved first; the result
-- shows the filter dish plus the processed dishes it uses.
--
-- Sample rows (poc_db): scripts/useful_queries/dish_cost_cases_sample.sql
--   SS-GJ case 1
--   SS-BASE case 2 (raw only, usable)
--   SS-AATA case 3 that is itself usable, and contains SS-BASE
--   SS-ROTI case 3 that contains SS-AATA (two levels)
--
-- Rates: latest stored public.raw_materials_cost row per "pgNo"
--   (same table as RAW_MATERIALS_COST_SELECT_BASEVERSION.SQL query A).
--   Set based_on_billno (for example 'recipe') to pin one bill.
-- TEMPORARY recipe dest-rate fill: params.use_recipe_rmc_fallback (default true).
--   To disable: set that flag false. To remove: delete the marked CTE block
--   and rename rm_cost_live → rm_cost. Does not write raw_materials_cost.
--
-- Scoop size is destination qty on raw_materials_scoop / dishes_scoop
-- (lookups raw_materials_reciepe, dishes_reciepe, dishes_out), not scoop_config:
--   gm    -> COALESCE(qty_in_grams, factor, 1)
--   ml    -> COALESCE(qty_in_ml, factor, 1)
--   piece -> COALESCE(qty_in_piece, factor, 1)
-- Dest unit: raw_materials_destination_unit / dishes_default_scoop_destination_unit.
--
-- CASE 1 — raw materials only, not used by other dishes
--   line_cost = rateper(gm|ml|piece) * scoop_factor * qty
--   dish_cost = sum(line_cost)
--   Example: sugar 0.0600 * 1 * 5000 = 300
--
-- CASE 2 — raw materials only, usable in other dishes
--   dish_cost = same sum
--   cost_of_one_scoop = dish_cost / qty_of_scoops
--   rate per destination unit = cost_of_one_scoop / dish-out scoop_factor
--   Example: 2000 / 2 / 1000 = 1 per gm
--
-- CASE 3 — raw lines plus other dishes
--   processed line = child rate per unit * this line's scoop_factor * qty
--   Example: 1 * 1 * 1 = 1
--   A dish is not costed from itself. Cycles stay unsolved.
--   A child rate is published whenever qty_of_scoops and a gm/ml/piece
--   dish-out scoop exist, including when the usable flag is false, so a
--   raw-only batch can still feed another dish the way the AATA example does.
-- =============================================================================

WITH RECURSIVE

params AS (
    SELECT
        NULL::text AS dishcode,          -- e.g. 'P8'
        NULL::text AS dishname,          -- e.g. 'PROCESSED GULAB JAMUN'
        NULL::text AS based_on_billno,    -- e.g. 'recipe'; NULL = latest row per pgNo
        true AS use_recipe_rmc_fallback   -- TEMPORARY; false = live RMC only
),

rm_cost_live AS (
    SELECT DISTINCT ON (TRIM(r."pgNo"))
        TRIM(r."pgNo") AS pgno,
        r.ratepergram,
        r.rateperml,
        r.rateperpiece,
        r.based_on_billno,
        (
            SELECT o.dt::text
            FROM public.orders o
            WHERE TRIM(o.billno) = TRIM(r.based_on_billno)
            ORDER BY o.dt DESC NULLS LAST, o.id DESC
            LIMIT 1
        ) AS bill_dt
    FROM public.raw_materials_cost r
    CROSS JOIN params p
    WHERE (
            p.based_on_billno IS NULL
         OR TRIM(p.based_on_billno) = ''
         OR TRIM(r.based_on_billno) = TRIM(p.based_on_billno)
    )
      AND r.version = COALESCE(
          (
              SELECT iv.version
              FROM public.item_versions iv
              WHERE iv.item_type = 'raw_materials_cost'
                AND iv.item_code = UPPER(TRIM(r."pgNo"))
              LIMIT 1
          ),
          1
      )
    ORDER BY TRIM(r."pgNo"), r.last_updated_at DESC NULLS LAST, r.id DESC
),

-- >>> TEMPORARY recipe RMC fallback (delete this block; rename rm_cost_live → rm_cost)
rm_cost_recipe AS (
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        TRIM(r."pgNo") AS pgno,
        NULLIF(r.rateperkg, 0) AS rateperkg,
        NULLIF(r.rateperlitre, 0) AS rateperlitre,
        NULLIF(r.rateperpiece, 0) AS rateperpiece,
        COALESCE(NULLIF(TRIM(r.based_on_billno), ''), 'recipe') AS based_on_billno
    FROM public.initail_raw_materail_cost_billno_reciepe r
    LEFT JOIN public.raw_materials_destination_unit d
        ON TRIM(d.pg_no) = TRIM(r."pgNo")
    ORDER BY
        UPPER(TRIM(r."pgNo")),
        CASE LOWER(TRIM(COALESCE(d.destination_unit, 'gm')))
            WHEN 'gm' THEN CASE WHEN NULLIF(r.rateperkg, 0) IS NOT NULL THEN 0 ELSE 1 END
            WHEN 'ml' THEN CASE WHEN NULLIF(r.rateperlitre, 0) IS NOT NULL THEN 0 ELSE 1 END
            WHEN 'piece' THEN CASE WHEN NULLIF(r.rateperpiece, 0) IS NOT NULL THEN 0 ELSE 1 END
            ELSE 1
        END,
        r.source_row_id DESC
),

rm_cost AS (
    SELECT
        l.pgno,
        l.ratepergram,
        l.rateperml,
        l.rateperpiece,
        l.based_on_billno,
        l.bill_dt
    FROM rm_cost_live l
    CROSS JOIN params p
    WHERE NOT p.use_recipe_rmc_fallback

    UNION ALL

    SELECT
        COALESCE(l.pgno, rec.pgno) AS pgno,
        CASE
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'gm'
                THEN COALESCE(l.ratepergram, rec.rateperkg / 1000.0)
            ELSE l.ratepergram
        END AS ratepergram,
        CASE
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'ml'
                THEN COALESCE(l.rateperml, rec.rateperlitre / 1000.0)
            ELSE l.rateperml
        END AS rateperml,
        CASE
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'piece'
                THEN COALESCE(l.rateperpiece, rec.rateperpiece)
            ELSE l.rateperpiece
        END AS rateperpiece,
        CASE
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'gm'
             AND l.ratepergram IS NOT NULL THEN l.based_on_billno
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'ml'
             AND l.rateperml IS NOT NULL THEN l.based_on_billno
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'piece'
             AND l.rateperpiece IS NOT NULL THEN l.based_on_billno
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'gm'
             AND rec.rateperkg IS NOT NULL THEN rec.based_on_billno
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'ml'
             AND rec.rateperlitre IS NOT NULL THEN rec.based_on_billno
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'piece'
             AND rec.rateperpiece IS NOT NULL THEN rec.based_on_billno
            ELSE l.based_on_billno
        END AS based_on_billno,
        CASE
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'gm'
             AND l.ratepergram IS NOT NULL THEN l.bill_dt
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'ml'
             AND l.rateperml IS NOT NULL THEN l.bill_dt
            WHEN LOWER(TRIM(COALESCE(d.destination_unit, 'gm'))) = 'piece'
             AND l.rateperpiece IS NOT NULL THEN l.bill_dt
            ELSE NULL
        END AS bill_dt
    FROM rm_cost_live l
    FULL OUTER JOIN rm_cost_recipe rec
        ON UPPER(TRIM(rec.pgno)) = UPPER(TRIM(l.pgno))
    LEFT JOIN public.raw_materials_destination_unit d
        ON TRIM(d.pg_no) = COALESCE(l.pgno, rec.pgno)
    CROSS JOIN params p
    WHERE p.use_recipe_rmc_fallback
),
-- <<< TEMPORARY recipe RMC fallback



recipe_current_version AS (
    SELECT
        iv.item_code AS dish_code,
        iv.version AS current_version
    FROM public.item_versions iv
    WHERE iv.item_type = 'dishes'
),

recipe_scope AS (
    SELECT re.*
    FROM public.recipe_entries re
    WHERE re.dishcode IS NOT NULL
      AND TRIM(re.dishcode) <> ''
      AND re.version = COALESCE(
          (
              SELECT cv.current_version
              FROM recipe_current_version cv
              WHERE cv.dish_code = UPPER(TRIM(re.dishcode))
              LIMIT 1
          ),
          (
              SELECT MAX(sub.version)
              FROM public.recipe_entries sub
              WHERE UPPER(TRIM(sub.dishcode)) = UPPER(TRIM(re.dishcode))
          ),
          1
      )
),

dish_header AS (
    SELECT DISTINCT ON (UPPER(TRIM(re.dishcode)))
        UPPER(TRIM(re.dishcode)) AS dish_code,
        TRIM(re.dishname) AS dishname
    FROM recipe_scope re
    WHERE re.dishcode IS NOT NULL
      AND TRIM(re.dishcode) <> ''
    ORDER BY UPPER(TRIM(re.dishcode)), re.id DESC
),

dish_out_row AS (
    SELECT DISTINCT ON (UPPER(TRIM(re.dishcode)))
        UPPER(TRIM(re.dishcode)) AS dish_code,
        TRIM(re.dishname) AS dishname,
        COALESCE(re.is_usable_in_other_dish, false) AS is_usable_in_other_dish,
        NULLIF(TRIM(re.receipescoop), '') AS dish_out_scoop,
        NULLIF(TRIM(re.usable_processed_scoop), '') AS usable_processed_scoop,
        COALESCE(re.qty_of_scoops, re.qty)::numeric AS qty_of_scoops
    FROM recipe_scope re
    WHERE LOWER(TRIM(re.reciepeitemname)) = 'dish_out'
    ORDER BY UPPER(TRIM(re.dishcode)), re.id DESC
),

dish_out AS (
    SELECT
        d.dish_code,
        d.dishname,
        d.is_usable_in_other_dish,
        d.qty_of_scoops,
        CASE
            WHEN d.is_usable_in_other_dish
                THEN COALESCE(d.usable_processed_scoop, d.dish_out_scoop)
            ELSE COALESCE(d.dish_out_scoop, d.usable_processed_scoop)
        END AS out_scoop
    FROM dish_out_row d
),

rm_reciepe_wire AS (
    SELECT DISTINCT ON (
        TRIM(rmr.pg_no),
        LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe')
    )
        TRIM(rmr.pg_no) AS item_id,
        rms.scoop_id,
        TRIM(rms.scoop_name) AS scoop_core,
        'raw_materials_scoop'::text AS scoop_source,
        LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe') AS wire,
        LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
        CASE LOWER(TRIM(rdu.destination_unit))
            WHEN 'gm' THEN COALESCE(rms.qty_in_grams, rms.factor, 1::numeric)
            WHEN 'ml' THEN COALESCE(rms.qty_in_ml, rms.factor, 1::numeric)
            WHEN 'piece' THEN COALESCE(rms.qty_in_piece, rms.factor, 1::numeric)
            ELSE COALESCE(rms.factor, 1::numeric)
        END AS scoop_factor
    FROM public.raw_materials_reciepe rmr
    INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmr.scoop_id
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmr.pg_no)
    LEFT JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = TRIM(rms.scoop_item_id)
    WHERE LOWER(TRIM(rms.status)) = 'active'
      AND rms.scoop_name IS NOT NULL
      AND TRIM(rms.scoop_name) <> ''
    ORDER BY
        TRIM(rmr.pg_no),
        LOWER(TRIM(COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)))
            || '_' || LOWER(TRIM(rms.scoop_name))
            || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe'),
        rms.version DESC,
        rms.scoop_id DESC
),

dish_reciepe_wire AS (
    SELECT DISTINCT ON (UPPER(TRIM(w.dish_code)), LOWER(TRIM(w.wire)))
        UPPER(TRIM(w.dish_code)) AS dish_code,
        w.scoop_id,
        w.scoop_core,
        w.scoop_source,
        w.wire,
        w.destination_unit,
        w.scoop_factor
    FROM public.v_dishes_scoop_lookup_wires w
    WHERE w.lookup_key = 'reciepe'
      AND LOWER(TRIM(w.status)) = 'active'
      AND NULLIF(TRIM(w.wire), '') IS NOT NULL
    ORDER BY UPPER(TRIM(w.dish_code)), LOWER(TRIM(w.wire)), w.version DESC, w.scoop_id DESC
),

dish_out_wire AS (
    SELECT DISTINCT ON (UPPER(TRIM(w.dish_code)), LOWER(TRIM(w.wire)))
        UPPER(TRIM(w.dish_code)) AS dish_code,
        w.scoop_id,
        w.scoop_core,
        w.scoop_source,
        w.wire,
        w.destination_unit,
        w.scoop_factor
    FROM public.v_dishes_scoop_lookup_wires w
    WHERE w.lookup_key = 'out'
      AND LOWER(TRIM(w.status)) = 'active'
      AND NULLIF(TRIM(w.wire), '') IS NOT NULL
    ORDER BY UPPER(TRIM(w.dish_code)), LOWER(TRIM(w.wire)), w.version DESC, w.scoop_id DESC
),

dish_out_scoop AS (
    SELECT
        d.*,
        COALESCE(sc.destination_unit, scr.destination_unit) AS out_unit,
        COALESCE(sc.scoop_factor, scr.scoop_factor) AS out_factor,
        COALESCE(sc.scoop_source, scr.scoop_source) AS scoop_source,
        COALESCE(sc.scoop_id, scr.scoop_id) AS scoop_id,
        COALESCE(sc.scoop_core, scr.scoop_core) AS scoop_core
    FROM dish_out d
    LEFT JOIN dish_out_wire sc
        ON sc.dish_code = d.dish_code
       AND LOWER(TRIM(sc.wire)) = LOWER(TRIM(d.out_scoop))
    LEFT JOIN dish_reciepe_wire scr
        ON scr.dish_code = d.dish_code
       AND LOWER(TRIM(scr.wire)) = LOWER(TRIM(d.out_scoop))
),

ingredient_lines AS (
    SELECT DISTINCT ON (
        UPPER(TRIM(re.dishcode)),
        TRIM(re."pgNo"),
        LOWER(TRIM(re.reciepeitemname)),
        COALESCE(NULLIF(TRIM(re.receipescoop), ''), ''),
        re.qty
    )
        re.id AS line_id,
        UPPER(TRIM(re.dishcode)) AS dish_code,
        TRIM(re.dishname) AS dishname,
        TRIM(re.reciepeitemname) AS itemname,
        TRIM(re."pgNo") AS item_id,
        NULLIF(TRIM(re.receipescoop), '') AS recipe_scoop,
        re.qty::numeric AS qty
    FROM recipe_scope re
    WHERE LOWER(TRIM(re.reciepeitemname)) NOT IN (
              'totalingredientsqty',
              'totalprocessedqty',
              'dish_out'
          )
      AND re.qty IS NOT NULL
      AND re.qty > 0
    ORDER BY
        UPPER(TRIM(re.dishcode)),
        TRIM(re."pgNo"),
        LOWER(TRIM(re.reciepeitemname)),
        COALESCE(NULLIF(TRIM(re.receipescoop), ''), ''),
        re.qty,
        re.id DESC
),

line_scoop AS (
    SELECT
        il.*,
        COALESCE(rmw.destination_unit, drw.destination_unit, dow.destination_unit) AS destination_unit,
        COALESCE(rmw.scoop_factor, drw.scoop_factor, dow.scoop_factor) AS scoop_factor,
        COALESCE(rmw.scoop_source, drw.scoop_source, dow.scoop_source) AS scoop_source,
        COALESCE(rmw.scoop_id, drw.scoop_id, dow.scoop_id) AS scoop_id,
        COALESCE(rmw.scoop_core, drw.scoop_core, dow.scoop_core) AS scoop_core
    FROM ingredient_lines il
    LEFT JOIN rm_reciepe_wire rmw
        ON TRIM(rmw.item_id) = il.item_id
       AND LOWER(TRIM(rmw.wire)) = LOWER(TRIM(il.recipe_scoop))
    LEFT JOIN dish_reciepe_wire drw
        ON drw.dish_code = UPPER(TRIM(il.item_id))
       AND LOWER(TRIM(drw.wire)) = LOWER(TRIM(il.recipe_scoop))
    LEFT JOIN dish_out_wire dow
        ON dow.dish_code = UPPER(TRIM(il.item_id))
       AND LOWER(TRIM(dow.wire)) = LOWER(TRIM(il.recipe_scoop))
),

line_classified AS (
    SELECT
        ls.*,
        EXISTS (
            SELECT 1
            FROM dish_header h
            WHERE h.dish_code = UPPER(TRIM(ls.item_id))
        ) AS code_is_dish,
        EXISTS (
            SELECT 1
            FROM public.raw_materials rm
            WHERE TRIM(rm."pgNo") = ls.item_id
              AND LOWER(TRIM(rm.itemname)) = LOWER(TRIM(ls.itemname))
        ) AS is_raw_catalog
    FROM line_scoop ls
),

line_ready AS (
    SELECT
        lc.line_id,
        lc.dish_code,
        lc.dishname,
        lc.itemname,
        lc.item_id,
        lc.recipe_scoop,
        lc.qty,
        lc.destination_unit,
        lc.scoop_factor,
        lc.scoop_source,
        lc.scoop_id,
        lc.scoop_core,
        CASE
            WHEN lc.code_is_dish
             AND lc.dish_code = UPPER(TRIM(lc.item_id))
                THEN 'self'
            WHEN lc.code_is_dish
             AND (
                    NOT lc.is_raw_catalog
                 OR EXISTS (
                        SELECT 1
                        FROM dish_header h
                        WHERE h.dish_code = UPPER(TRIM(lc.item_id))
                          AND LOWER(TRIM(h.dishname)) = LOWER(TRIM(lc.itemname))
                    )
                )
                THEN 'processed'
            WHEN lc.is_raw_catalog THEN 'raw'
            ELSE 'unknown'
        END AS line_kind,
        CASE lc.destination_unit
            WHEN 'gm' THEN COALESCE(rmc.ratepergram, rmc.rateperml)
            WHEN 'ml' THEN COALESCE(rmc.rateperml, rmc.ratepergram)
            WHEN 'piece' THEN rmc.rateperpiece
            ELSE NULL
        END AS raw_rate,
        rmc.based_on_billno AS raw_billno,
        rmc.bill_dt AS raw_bill_dt,
        CASE
            WHEN lc.is_raw_catalog
             AND NOT (
                    lc.code_is_dish
                AND (
                        NOT lc.is_raw_catalog
                     OR EXISTS (
                            SELECT 1
                            FROM dish_header h
                            WHERE h.dish_code = UPPER(TRIM(lc.item_id))
                              AND LOWER(TRIM(h.dishname)) = LOWER(TRIM(lc.itemname))
                        )
                    )
                )
             AND lc.dish_code IS DISTINCT FROM UPPER(TRIM(lc.item_id))
                THEN ROUND(
                    (
                        CASE lc.destination_unit
                            WHEN 'gm' THEN COALESCE(rmc.ratepergram, rmc.rateperml)
                            WHEN 'ml' THEN COALESCE(rmc.rateperml, rmc.ratepergram)
                            WHEN 'piece' THEN rmc.rateperpiece
                            ELSE NULL
                        END
                        * lc.scoop_factor
                        * lc.qty
                    )::numeric,
                    4
                )
            ELSE NULL
        END AS raw_line_cost
    FROM line_classified lc
    LEFT JOIN rm_cost rmc
        ON rmc.pgno = lc.item_id
),

processed_edges AS (
    SELECT
        dish_code AS parent_code,
        UPPER(TRIM(item_id)) AS child_code,
        line_id,
        itemname,
        recipe_scoop,
        qty,
        destination_unit,
        scoop_factor
    FROM line_ready
    WHERE line_kind = 'processed'
),

raw_stats AS (
    SELECT
        h.dish_code,
        COALESCE(SUM(lr.raw_line_cost), 0::numeric) AS priced_raw,
        COUNT(lr.line_id) FILTER (
            WHERE lr.line_kind IN ('raw', 'unknown', 'self')
              AND lr.raw_line_cost IS NULL
        ) AS unpriced_non_processed
    FROM dish_header h
    LEFT JOIN line_ready lr
        ON lr.dish_code = h.dish_code
    GROUP BY h.dish_code
),

-- Leaves (no other dish on the recipe) are known immediately.
-- Each later step prices dishes whose processed lines all have a child rate.
solve AS (
    SELECT
        0 AS step,
        (
            SELECT COALESCE(jsonb_object_agg(h.dish_code, v.obj), '{}'::jsonb)
            FROM dish_header h
            LEFT JOIN raw_stats rs ON rs.dish_code = h.dish_code
            LEFT JOIN dish_out_scoop o ON o.dish_code = h.dish_code
            LEFT JOIN LATERAL (
                SELECT
                    CASE
                        WHEN EXISTS (
                            SELECT 1
                            FROM processed_edges e
                            WHERE e.parent_code = h.dish_code
                        ) THEN NULL::numeric
                        ELSE ROUND(COALESCE(rs.priced_raw, 0), 4)
                    END AS dish_cost,
                    COALESCE(rs.unpriced_non_processed, 0) > 0 AS incomplete
            ) leaf ON true
            LEFT JOIN LATERAL (
                SELECT jsonb_build_object(
                    'dish_cost', leaf.dish_cost,
                    'rate',
                    CASE
                        WHEN leaf.dish_cost IS NOT NULL
                         AND NOT leaf.incomplete
                         AND COALESCE(o.qty_of_scoops, 0) > 0
                         AND COALESCE(o.out_factor, 0) > 0
                         AND o.out_unit IN ('gm', 'ml', 'piece')
                            THEN ROUND((leaf.dish_cost / o.qty_of_scoops) / o.out_factor, 6)
                        ELSE NULL
                    END,
                    'unit', o.out_unit,
                    'incomplete',
                    CASE
                        WHEN leaf.dish_cost IS NULL THEN NULL
                        ELSE leaf.incomplete
                    END
                ) AS obj
            ) v ON true
        ) AS state

    UNION ALL

    SELECT
        prev.step + 1,
        (
            SELECT COALESCE(jsonb_object_agg(h.dish_code, v.obj), '{}'::jsonb)
            FROM dish_header h
            LEFT JOIN raw_stats rs ON rs.dish_code = h.dish_code
            LEFT JOIN dish_out_scoop o ON o.dish_code = h.dish_code
            LEFT JOIN LATERAL (
                SELECT
                    (prev.state -> h.dish_code ->> 'dish_cost') IS NOT NULL AS already,
                    NOT EXISTS (
                        SELECT 1
                        FROM processed_edges e
                        WHERE e.parent_code = h.dish_code
                          AND (
                                (prev.state -> e.child_code ->> 'rate') IS NULL
                             OR LOWER(COALESCE(prev.state -> e.child_code ->> 'unit', ''))
                                IS DISTINCT FROM LOWER(COALESCE(e.destination_unit, ''))
                          )
                    ) AS children_ready
            ) gate ON true
            LEFT JOIN LATERAL (
                SELECT
                    CASE
                        WHEN gate.already THEN (prev.state -> h.dish_code ->> 'dish_cost')::numeric
                        WHEN NOT gate.children_ready THEN NULL::numeric
                        ELSE ROUND(
                            COALESCE(rs.priced_raw, 0)
                            + COALESCE((
                                SELECT SUM(
                                    (prev.state -> e.child_code ->> 'rate')::numeric
                                    * e.scoop_factor
                                    * e.qty
                                )
                                FROM processed_edges e
                                WHERE e.parent_code = h.dish_code
                            ), 0),
                            4
                        )
                    END AS dish_cost
            ) calc ON true
            LEFT JOIN LATERAL (
                SELECT
                    CASE
                        WHEN gate.already THEN COALESCE((prev.state -> h.dish_code ->> 'incomplete')::boolean, false)
                        WHEN calc.dish_cost IS NULL THEN NULL::boolean
                        ELSE COALESCE(rs.unpriced_non_processed, 0) > 0
                    END AS incomplete
            ) flag ON true
            LEFT JOIN LATERAL (
                SELECT
                    CASE
                        WHEN gate.already THEN prev.state -> h.dish_code
                        ELSE jsonb_build_object(
                            'dish_cost', calc.dish_cost,
                            'rate',
                            CASE
                                WHEN calc.dish_cost IS NOT NULL
                                 AND NOT COALESCE(flag.incomplete, true)
                                 AND COALESCE(o.qty_of_scoops, 0) > 0
                                 AND COALESCE(o.out_factor, 0) > 0
                                 AND o.out_unit IN ('gm', 'ml', 'piece')
                                    THEN ROUND((calc.dish_cost / o.qty_of_scoops) / o.out_factor, 6)
                                ELSE NULL
                            END,
                            'unit', o.out_unit,
                            'incomplete', flag.incomplete
                        )
                    END AS obj
            ) v ON true
        ) AS state
    FROM solve prev
    WHERE prev.step < 25
      AND EXISTS (
            SELECT 1
            FROM dish_header h
            WHERE (prev.state -> h.dish_code ->> 'dish_cost') IS NULL
              AND NOT EXISTS (
                    SELECT 1
                    FROM processed_edges e
                    WHERE e.parent_code = h.dish_code
                      AND (
                            (prev.state -> e.child_code ->> 'rate') IS NULL
                         OR LOWER(COALESCE(prev.state -> e.child_code ->> 'unit', ''))
                            IS DISTINCT FROM LOWER(COALESCE(e.destination_unit, ''))
                      )
              )
      )
),

final_state AS (
    SELECT state
    FROM solve
    ORDER BY step DESC
    LIMIT 1
),

report_dishes AS (
    SELECT h.dish_code
    FROM dish_header h
    CROSS JOIN params p
    WHERE (
            COALESCE(TRIM(p.dishcode), '') = ''
        AND COALESCE(TRIM(p.dishname), '') = ''
    )
    OR (
            COALESCE(TRIM(p.dishcode), '') <> ''
        AND h.dish_code = UPPER(TRIM(p.dishcode))
    )
    OR (
            COALESCE(TRIM(p.dishname), '') <> ''
        AND LOWER(TRIM(h.dishname)) = LOWER(TRIM(p.dishname))
    )

    UNION

    SELECT e.child_code
    FROM processed_edges e
    INNER JOIN report_dishes r
        ON r.dish_code = e.parent_code
    INNER JOIN dish_header h
        ON h.dish_code = e.child_code
),

line_priced AS (
    SELECT
        lr.*,
        CASE lr.line_kind
            WHEN 'raw' THEN lr.raw_line_cost
            WHEN 'processed' THEN
                CASE
                    WHEN (fs.state -> UPPER(TRIM(lr.item_id)) ->> 'rate') IS NOT NULL
                     AND LOWER(COALESCE(fs.state -> UPPER(TRIM(lr.item_id)) ->> 'unit', ''))
                         = LOWER(COALESCE(lr.destination_unit, ''))
                        THEN ROUND(
                            (
                                (fs.state -> UPPER(TRIM(lr.item_id)) ->> 'rate')::numeric
                                * lr.scoop_factor
                                * lr.qty
                            )::numeric,
                            4
                        )
                    ELSE NULL
                END
            ELSE NULL
        END AS line_cost,
        (fs.state -> UPPER(TRIM(lr.item_id)) ->> 'rate')::numeric AS child_rate,
        fs.state -> UPPER(TRIM(lr.item_id)) ->> 'unit' AS child_unit,
        (fs.state -> UPPER(TRIM(lr.item_id)) ->> 'dish_cost')::numeric AS child_dish_cost
    FROM line_ready lr
    CROSS JOIN final_state fs
)

SELECT
    'line'::text AS row_kind,
    lr.dish_code,
    lr.dishname,
    CASE
        WHEN EXISTS (SELECT 1 FROM processed_edges e WHERE e.parent_code = lr.dish_code)
            THEN 'case3'
        WHEN COALESCE(o.is_usable_in_other_dish, false) THEN 'case2'
        ELSE 'case1'
    END AS dish_case,
    lr.line_kind,
    lr.itemname,
    lr.item_id AS "pgNo_or_dishCode",
    lr.recipe_scoop AS receipescoop,
    lr.qty,
    lr.destination_unit,
    lr.scoop_factor,
    lr.scoop_source,
    lr.scoop_id::text AS scoop_id,
    lr.scoop_core,
    CASE
        WHEN lr.line_kind = 'raw' THEN lr.raw_rate
        WHEN lr.line_kind = 'processed' THEN lr.child_rate
        ELSE NULL
    END AS rate,
    lr.line_cost,
    o.is_usable_in_other_dish,
    o.out_scoop,
    o.qty_of_scoops,
    o.out_unit,
    o.out_factor,
    (fs.state -> lr.dish_code ->> 'dish_cost')::numeric AS dish_cost,
    CASE
        WHEN (fs.state -> lr.dish_code ->> 'dish_cost') IS NOT NULL
         AND COALESCE(o.qty_of_scoops, 0) > 0
            THEN ROUND(
                ((fs.state -> lr.dish_code ->> 'dish_cost')::numeric / o.qty_of_scoops)::numeric,
                4
            )
        ELSE NULL
    END AS cost_of_one_scoop,
    (fs.state -> lr.dish_code ->> 'rate')::numeric AS rate_per_destination_unit,
    COALESCE((fs.state -> lr.dish_code ->> 'incomplete')::boolean, false) AS incomplete,
    lr.raw_billno AS billno,
    lr.raw_bill_dt AS bill_dt,
    CASE
        WHEN lr.line_kind = 'raw' AND lr.line_cost IS NOT NULL THEN
            'rateper' || lr.destination_unit || ' '
            || trim(to_char(lr.raw_rate, 'FM999999990.0000'))
            || ' × factor '
            || trim(to_char(lr.scoop_factor, 'FM999999990.####'))
            || ' × qty '
            || trim(to_char(lr.qty, 'FM999999990.####'))
            || ' = '
            || trim(to_char(lr.line_cost, 'FM999999990.0000'))
            || COALESCE(' (bill ' || lr.raw_billno || ')', '')
        WHEN lr.line_kind = 'raw' THEN
            'raw line unpriced (no '
            || COALESCE(lr.destination_unit, 'scoop')
            || ' rate on raw_materials_cost for pgNo ' || COALESCE(lr.item_id, '?') || ')'
        WHEN lr.line_kind = 'processed' AND lr.line_cost IS NOT NULL THEN
            'child rateper' || COALESCE(lr.child_unit, '?') || ' '
            || trim(to_char(lr.child_rate, 'FM999999990.000000'))
            || ' × factor '
            || trim(to_char(lr.scoop_factor, 'FM999999990.####'))
            || ' × qty '
            || trim(to_char(lr.qty, 'FM999999990.####'))
            || ' = '
            || trim(to_char(lr.line_cost, 'FM999999990.0000'))
            || ' | child dish_cost '
            || trim(to_char(lr.child_dish_cost, 'FM999999990.0000'))
            || ' ÷ qtyOfScoop '
            || trim(to_char(child_out.qty_of_scoops, 'FM999999990.####'))
            || ' ÷ out factor '
            || trim(to_char(child_out.out_factor, 'FM999999990.####'))
        WHEN lr.line_kind = 'processed'
         AND lr.child_dish_cost IS NULL THEN
            'processed child ' || lr.itemname || ' (' || COALESCE(lr.item_id, '?')
            || ') is not solved yet (missing rate, cycle, or unit mismatch)'
        WHEN lr.line_kind = 'processed'
         AND lr.child_rate IS NULL THEN
            'processed child ' || lr.itemname
            || ' has dish_cost but no rate per unit — set qty of scoops and a gm/ml/piece dish-out scoop'
        WHEN lr.line_kind = 'processed' THEN
            'processed child unit ' || COALESCE(lr.child_unit, '?')
            || ' does not match recipe scoop unit ' || COALESCE(lr.destination_unit, '?')
        WHEN lr.line_kind = 'self' THEN
            'dish cannot contain itself'
        ELSE
            'not a raw material and not a dish recipe'
    END AS cost_calculation
FROM line_priced lr
INNER JOIN report_dishes rd
    ON rd.dish_code = lr.dish_code
LEFT JOIN dish_out_scoop o
    ON o.dish_code = lr.dish_code
LEFT JOIN dish_out_scoop child_out
    ON child_out.dish_code = UPPER(TRIM(lr.item_id))
CROSS JOIN final_state fs

UNION ALL

SELECT
    'dish_total'::text AS row_kind,
    h.dish_code,
    h.dishname,
    CASE
        WHEN EXISTS (SELECT 1 FROM processed_edges e WHERE e.parent_code = h.dish_code)
            THEN 'case3'
        WHEN COALESCE(o.is_usable_in_other_dish, false) THEN 'case2'
        ELSE 'case1'
    END AS dish_case,
    'total'::text AS line_kind,
    NULL::text AS itemname,
    NULL::text AS "pgNo_or_dishCode",
    o.out_scoop AS receipescoop,
    o.qty_of_scoops AS qty,
    o.out_unit AS destination_unit,
    o.out_factor AS scoop_factor,
    o.scoop_source,
    o.scoop_id::text AS scoop_id,
    o.scoop_core,
    (fs.state -> h.dish_code ->> 'rate')::numeric AS rate,
    (fs.state -> h.dish_code ->> 'dish_cost')::numeric AS line_cost,
    o.is_usable_in_other_dish,
    o.out_scoop,
    o.qty_of_scoops,
    o.out_unit,
    o.out_factor,
    (fs.state -> h.dish_code ->> 'dish_cost')::numeric AS dish_cost,
    CASE
        WHEN (fs.state -> h.dish_code ->> 'dish_cost') IS NOT NULL
         AND COALESCE(o.qty_of_scoops, 0) > 0
            THEN ROUND(
                ((fs.state -> h.dish_code ->> 'dish_cost')::numeric / o.qty_of_scoops)::numeric,
                4
            )
        ELSE NULL
    END AS cost_of_one_scoop,
    (fs.state -> h.dish_code ->> 'rate')::numeric AS rate_per_destination_unit,
    COALESCE((fs.state -> h.dish_code ->> 'incomplete')::boolean, (fs.state -> h.dish_code ->> 'dish_cost') IS NULL) AS incomplete,
    NULL::text AS billno,
    NULL::text AS bill_dt,
    CASE
        WHEN (fs.state -> h.dish_code ->> 'dish_cost') IS NULL THEN
            COALESCE(
                (
                    SELECT string_agg(
                        e.itemname || ' (' || e.child_code || '): ' ||
                        CASE
                            WHEN (fs.state -> e.child_code) IS NULL
                                THEN 'no recipe'
                            WHEN (fs.state -> e.child_code ->> 'rate') IS NULL
                                THEN 'child has no per-unit rate'
                            WHEN LOWER(COALESCE(fs.state -> e.child_code ->> 'unit', ''))
                                 IS DISTINCT FROM LOWER(COALESCE(e.destination_unit, ''))
                                THEN 'scoop unit ' || COALESCE(e.destination_unit, '?')
                                     || ' ≠ child unit ' || COALESCE(fs.state -> e.child_code ->> 'unit', '?')
                            ELSE 'waiting'
                        END,
                        '; ' ORDER BY e.itemname
                    )
                    FROM processed_edges e
                    WHERE e.parent_code = h.dish_code
                      AND (
                            (fs.state -> e.child_code ->> 'rate') IS NULL
                         OR LOWER(COALESCE(fs.state -> e.child_code ->> 'unit', ''))
                            IS DISTINCT FROM LOWER(COALESCE(e.destination_unit, ''))
                      )
                ),
                'unsolved'
            )
        WHEN COALESCE(o.qty_of_scoops, 0) > 0
         AND COALESCE(o.out_factor, 0) > 0
         AND (fs.state -> h.dish_code ->> 'rate') IS NOT NULL THEN
            'dish_cost '
            || trim(to_char((fs.state -> h.dish_code ->> 'dish_cost')::numeric, 'FM999999990.0000'))
            || ' | cost of one scoop = dish_cost ÷ '
            || trim(to_char(o.qty_of_scoops, 'FM999999990.####'))
            || ' = '
            || trim(to_char(
                (fs.state -> h.dish_code ->> 'dish_cost')::numeric / o.qty_of_scoops,
                'FM999999990.0000'
            ))
            || ' | rate per ' || o.out_unit || ' = that ÷ '
            || trim(to_char(o.out_factor, 'FM999999990.####'))
            || ' = '
            || trim(to_char((fs.state -> h.dish_code ->> 'rate')::numeric, 'FM999999990.000000'))
        ELSE
            'dish_cost '
            || trim(to_char((fs.state -> h.dish_code ->> 'dish_cost')::numeric, 'FM999999990.0000'))
            || CASE
                WHEN COALESCE((fs.state -> h.dish_code ->> 'incomplete')::boolean, false)
                    THEN ' (incomplete — a line has no price, so no per-unit rate)'
                ELSE ''
               END
    END AS cost_calculation
FROM dish_header h
INNER JOIN report_dishes rd
    ON rd.dish_code = h.dish_code
LEFT JOIN dish_out_scoop o
    ON o.dish_code = h.dish_code
CROSS JOIN final_state fs

ORDER BY dishname, dish_code, row_kind DESC, itemname NULLS LAST;
