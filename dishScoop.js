'use strict';

/**
 * Dish / processed scoop pickers from dishes_scoop + context lookups.
 * Wire prefix: dishes_default_scoop_destination_unit.selected_scoop_name
 * (current dishes.dish_name), else dishes_scoop.scoop_item_name.
 *
 * TODO: Make all dishes_scoop with uppercase as dishname
 */

const RECIPE_SUFFIX = '_reciepe';
const OUT_SUFFIX = '_out';

function sqlDishScoopItemNameLower(dsAlias, dduAlias) {
    const ds = dsAlias || 'ds';
    const ddu = dduAlias || 'ddu';
    return `LOWER(TRIM(COALESCE(NULLIF(TRIM(${ddu}.selected_scoop_name), ''), ${ds}.scoop_item_name)))`;
}

/** Wire = selected name + core + lookup.suffix from the dedicated table (RM-style). */
function sqlDishScoopWire(dsAlias, lookupAlias, defaultSuffix, dduAlias) {
    const ds = dsAlias || 'ds';
    const lk = lookupAlias || 'dr';
    const sfx = defaultSuffix == null ? '' : String(defaultSuffix).replace(/'/g, "''");
    const item = sqlDishScoopItemNameLower(ds, dduAlias);
    const suffixSql = sfx
        ? `COALESCE(NULLIF(LOWER(TRIM(${lk}.suffix)), ''), '${sfx}')`
        : `COALESCE(NULLIF(LOWER(TRIM(${lk}.suffix)), ''), '')`;
    return `${item} || '_' || LOWER(TRIM(${ds}.scoop_name)) || ${suffixSql}`;
}

async function dishScoopTableExists(pool) {
    const existsRes = await pool.query(
        `SELECT to_regclass('public.dishes_scoop') AS reg`
    );
    return !!(existsRes.rows[0] && existsRes.rows[0].reg);
}

const DDU_JOIN = `
    LEFT JOIN public.dishes_default_scoop_destination_unit ddu
        ON TRIM(ddu.dish_code) = TRIM(ds.scoop_item_id)
`;

function mapPickerRow(r) {
    const unused = String(r.status || '').toLowerCase() !== 'active';
    return {
        scoop_item_name: r.scoop_item_name || '',
        scoop_item_id: r.dish_code || r.scoop_item_id || '',
        destination_unit: r.destination_unit || 'gm',
        scoop_name: r.scoop_name_wire || r.scoop_name || '',
        factor: r.factor != null ? Number(r.factor) : null,
        conversion_chain: null,
        qty_in_grams: r.qty_in_grams != null ? Number(r.qty_in_grams) : null,
        qty_in_ml: r.qty_in_ml != null ? Number(r.qty_in_ml) : null,
        qty_in_piece: r.qty_in_piece != null ? Number(r.qty_in_piece) : null,
        unused,
        version: r.version != null ? Number(r.version) : 1,
        status: r.status || 'active'
    };
}

async function loadDishScoopConfigByDishCode(pool, dishCode) {
    const code = dishCode != null ? String(dishCode).trim() : '';
    if (!code) return [];
    if (!(await dishScoopTableExists(pool))) return [];
    const { rows } = await pool.query(
        `
        SELECT
            TRIM(w.dish_code) AS dish_code,
            w.scoop_item_name,
            w.destination_unit,
            w.wire AS scoop_name_wire,
            w.factor,
            w.qty_in_grams,
            w.qty_in_ml,
            w.qty_in_piece,
            w.version,
            w.status
        FROM public.v_dishes_scoop_lookup_wires w
        WHERE LOWER(TRIM(w.status)) = 'active'
          AND w.lookup_key = 'reciepe'
          AND LOWER(TRIM(w.dish_code)) = LOWER(TRIM($1))
          AND NULLIF(TRIM(w.wire), '') IS NOT NULL
        ORDER BY scoop_name_wire, w.version DESC
        `,
        [code]
    );
    const seen = new Set();
    const out = [];
    for (const r of rows || []) {
        const mapped = mapPickerRow(r);
        const key = String(mapped.scoop_name || '').toLowerCase();
        if (!key || seen.has(key)) continue;
        seen.add(key);
        out.push(mapped);
    }
    return out;
}

async function loadDishScoopConfigByDishNameMap(pool, dishCatalog) {
    if (!(await dishScoopTableExists(pool))) {
        return { map: null, fromDishScoop: false, dishOutCatalog: null };
    }
    const recipeRes = await pool.query(`
        SELECT
            TRIM(w.dish_code) AS dish_code,
            w.scoop_item_name,
            w.destination_unit,
            w.wire AS scoop_name_wire,
            w.factor,
            w.qty_in_grams,
            w.qty_in_ml,
            w.qty_in_piece,
            w.version,
            w.status
        FROM public.v_dishes_scoop_lookup_wires w
        WHERE LOWER(TRIM(w.status)) = 'active'
          AND w.lookup_key = 'reciepe'
          AND NULLIF(TRIM(w.wire), '') IS NOT NULL
        ORDER BY TRIM(w.dish_code), scoop_name_wire, w.version DESC
    `);
    const outRes = await pool.query(`
        SELECT
            TRIM(w.dish_code) AS dish_code,
            w.scoop_item_name,
            w.destination_unit,
            w.wire AS scoop_name_wire,
            w.factor,
            w.qty_in_grams,
            w.qty_in_ml,
            w.qty_in_piece,
            w.version,
            w.status
        FROM public.v_dishes_scoop_lookup_wires w
        WHERE LOWER(TRIM(w.status)) = 'active'
          AND w.lookup_key = 'out'
          AND NULLIF(TRIM(w.wire), '') IS NOT NULL
        ORDER BY TRIM(w.dish_code), scoop_name_wire, w.version DESC
    `);

    const map = {};
    const dishOutCatalog = [];
    const nameByCode = new Map();
    (dishCatalog || []).forEach((d) => {
        const code = String(d.dishCode || d.dish_code || '').trim().toLowerCase();
        const name = String(d.dishName || d.dishname || '').trim();
        if (code && name) nameByCode.set(code, name);
    });

    function addKey(key, picker) {
        const k = String(key || '').trim().toLowerCase();
        if (!k) return;
        if (!map[k]) map[k] = [];
        if (map[k].some((x) => x.scoop_name === picker.scoop_name)) return;
        map[k].push(picker);
    }

    function toPicker(mapped) {
        return {
            scoop_name: mapped.scoop_name,
            destination_unit: mapped.destination_unit,
            factor: mapped.factor,
            qty_in_grams: mapped.qty_in_grams,
            qty_in_ml: mapped.qty_in_ml,
            qty_in_piece: mapped.qty_in_piece,
            unused: mapped.unused
        };
    }

    function pushDishOut(mapped, dishname) {
        const name = dishname || mapped.scoop_item_name;
        if (!name || !mapped.scoop_name) return;
        const key = String(name).toLowerCase() + '\0' + mapped.scoop_name.toLowerCase();
        if (seenOut.has(key)) return;
        seenOut.add(key);
        dishOutCatalog.push({
            dishname: name,
            dish_out_scoop: mapped.scoop_name,
            destination_unit: mapped.destination_unit
        });
    }

    const seenOut = new Set();

    for (const r of recipeRes.rows || []) {
        const mapped = mapPickerRow(r);
        if (!mapped.scoop_name) continue;
        const picker = toPicker(mapped);
        const code = String(mapped.scoop_item_id || '').trim();
        addKey(code, picker);
        addKey(mapped.scoop_item_name, picker);
        const resolved = nameByCode.get(code.toLowerCase());
        if (resolved) addKey(resolved, picker);
    }

    for (const r of outRes.rows || []) {
        const mapped = mapPickerRow(r);
        if (!mapped.scoop_name) continue;
        const code = String(mapped.scoop_item_id || '').trim();
        pushDishOut(mapped, nameByCode.get(code.toLowerCase()));
    }

    return { map, fromDishScoop: true, dishOutCatalog };
}

async function ensureDishScoopDefaults(client, dishCode, dishName) {
    const code = dishCode != null ? String(dishCode).trim() : '';
    const name = dishName != null ? String(dishName).trim() : '';
    if (!code || !name) return;
    try {
        if (!(await dishScoopTableExists(client))) return;
    } catch (_e) {
        return;
    }
    await client.query(
        `
        INSERT INTO public.dishes_default_scoop_destination_unit (
            dish_code, destination_unit, selected_scoop_name, scoop_name, factor, source
        )
        VALUES ($1, 'gm', $2, 'gm', 1, 'dishes')
        ON CONFLICT (dish_code) DO UPDATE
            SET selected_scoop_name = EXCLUDED.selected_scoop_name
        `,
        [code, name]
    );
    await client.query(
        `
        INSERT INTO public.dishes_scoop (
            scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
            qty_in_grams, qty_in_ml, qty_in_piece, comments
        )
        SELECT
            $1, $2, LOWER(TRIM(ddu.destination_unit)), 1, 1, 'active',
            CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'gm' THEN 1 ELSE NULL END,
            CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'ml' THEN 1 ELSE NULL END,
            CASE WHEN LOWER(TRIM(ddu.destination_unit)) = 'piece' THEN 1 ELSE NULL END,
            'default dest core'
        FROM public.dishes_default_scoop_destination_unit ddu
        WHERE TRIM(ddu.dish_code) = TRIM($1)
        UNION ALL
        SELECT $1, $2, '1_portion', 250, 1, 'active', 250, NULL, NULL,
            'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)'
        ON CONFLICT (scoop_item_id, scoop_name, version) DO UPDATE
            SET scoop_item_name = EXCLUDED.scoop_item_name,
                factor = COALESCE(public.dishes_scoop.factor, EXCLUDED.factor),
                qty_in_grams = COALESCE(public.dishes_scoop.qty_in_grams, EXCLUDED.qty_in_grams)
        `,
        [code, name]
    );
    await client.query(
        `
        INSERT INTO public.dishes_reciepe (dish_code, scoop_id, suffix)
        SELECT s.scoop_item_id, s.scoop_id, '_reciepe'
        FROM public.dishes_scoop s
        JOIN public.dishes_default_scoop_destination_unit ddu
          ON TRIM(ddu.dish_code) = TRIM(s.scoop_item_id)
        WHERE TRIM(s.scoop_item_id) = TRIM($1)
          AND (
            LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(ddu.destination_unit))
            OR LOWER(TRIM(s.scoop_name)) = '1_portion'
          )
          AND LOWER(TRIM(s.status)) = 'active'
        ON CONFLICT DO NOTHING
        `,
        [code]
    );
    await client.query(
        `
        INSERT INTO public.dishes_out (dish_code, scoop_id, suffix)
        SELECT s.scoop_item_id, s.scoop_id, '_out'
        FROM public.dishes_scoop s
        JOIN public.dishes_default_scoop_destination_unit ddu
          ON TRIM(ddu.dish_code) = TRIM(s.scoop_item_id)
        WHERE TRIM(s.scoop_item_id) = TRIM($1)
          AND (
            LOWER(TRIM(s.scoop_name)) = LOWER(TRIM(ddu.destination_unit))
            OR LOWER(TRIM(s.scoop_name)) = '1_portion'
          )
          AND LOWER(TRIM(s.status)) = 'active'
        ON CONFLICT DO NOTHING
        `,
        [code]
    );
}

module.exports = {
    sqlDishScoopItemNameLower,
    sqlDishScoopWire,
    dishScoopTableExists,
    loadDishScoopConfigByDishCode,
    loadDishScoopConfigByDishNameMap,
    ensureDishScoopDefaults
};
