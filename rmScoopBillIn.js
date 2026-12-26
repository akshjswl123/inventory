'use strict';

/**
 * Bill In / Inventory Out tab scoop pickers from raw_materials_scoop + context lookups.
 * Wire prefix: raw_material_selected_scoop.selected_scoop_name, else rms.scoop_item_name.
 * loadRmScoopBillInCatalog / loadRmScoopBillOutCatalog / loadRmScoopRecipeCatalog for static data;
 * sqlRmScoopInWire / sqlRmScoopOutWire / sqlRmScoopRecipeWire for purchase-line SQL (RMC save, reports).
 */

const IN_SUFFIX = '_in';
const OUT_SUFFIX = '_out';
const RECIPE_SUFFIX = '_reciepe';

/** SQL fragment: lower(trim) wire prefix per pg (rss join on lookup pg_no). */
function sqlRmScoopItemNameLower(rmsAlias, rssAlias) {
    const rms = rmsAlias || 'rms';
    const rss = rssAlias || 'rss';
    return `LOWER(TRIM(COALESCE(NULLIF(TRIM(${rss}.selected_scoop_name), ''), ${rms}.scoop_item_name)))`;
}

function sqlRmScoopWire(rmsAlias, lookupAlias, defaultSuffix, rssAlias) {
    const rms = rmsAlias || 'rms';
    const rmi = lookupAlias || 'rmi';
    const sfx = defaultSuffix || '_in';
    const item = sqlRmScoopItemNameLower(rms, rssAlias);
    return `${item} || '_' || LOWER(TRIM(${rms}.scoop_name))
           || COALESCE(NULLIF(LOWER(TRIM(${rmi}.suffix)), ''), '${sfx}')`;
}

function sqlRmScoopInWire(rmsAlias, rmiAlias, rssAlias) {
    return sqlRmScoopWire(rmsAlias, rmiAlias, IN_SUFFIX, rssAlias);
}

function sqlRmScoopOutWire(rmsAlias, rmoAlias, rssAlias) {
    return sqlRmScoopWire(rmsAlias, rmoAlias, OUT_SUFFIX, rssAlias);
}

function sqlRmScoopRecipeWire(rmsAlias, rmrAlias, rssAlias) {
    return sqlRmScoopWire(rmsAlias, rmrAlias, RECIPE_SUFFIX, rssAlias);
}

async function rmScoopTableExists(pool) {
    const existsRes = await pool.query(
        `SELECT to_regclass('public.raw_materials_scoop') AS reg`
    );
    return !!(existsRes.rows[0] && existsRes.rows[0].reg);
}

function mapRmScoopInRowsToCatalog(rows) {
    const seen = new Set();
    const out = [];
    for (const r of rows || []) {
        const pgNo = String(r.pg_no || '').trim();
        const scoop_in = r.scoop_in || '';
        if (!pgNo || !scoop_in) continue;
        const key = pgNo.toLowerCase() + '\0' + scoop_in.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        const factor = r.factor != null ? Number(r.factor) : null;
        out.push({
            pgNo,
            scoop_in,
            factor,
            rate: factor != null && Number.isFinite(factor) ? factor : 0
        });
    }
    return out;
}

function mapRmScoopOutRowsToCatalog(rows) {
    const seen = new Set();
    const out = [];
    for (const r of rows || []) {
        const pgNo = String(r.pg_no || '').trim();
        const scoop_out = r.scoop_out || '';
        if (!pgNo || !scoop_out) continue;
        const key = pgNo.toLowerCase() + '\0' + scoop_out.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        const factor = r.factor != null ? Number(r.factor) : null;
        out.push({
            pgNo,
            scoop_out,
            factor,
            defaultQty: factor != null && Number.isFinite(factor) ? factor : null
        });
    }
    return out;
}

const RSS_JOIN_IN = `
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)`;

const RSS_JOIN_OUT = `
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmo.pg_no)`;

const RSS_JOIN_RECIPE = `
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmr.pg_no)`;

function mapRmScoopRecipeRowsToCatalog(rows) {
    const seen = new Set();
    const out = [];
    for (const r of rows || []) {
        const pgNo = String(r.pg_no || '').trim();
        const recipeScoop = r.recipe_scoop || '';
        if (!pgNo || !recipeScoop) continue;
        const key = pgNo.toLowerCase() + '\0' + recipeScoop.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        const factor = r.factor != null ? Number(r.factor) : null;
        out.push({
            pgNo,
            recipeScoop,
            factor
        });
    }
    return out;
}

/**
 * Bill In SCOOP_IN_CATALOG from raw_materials_scoop + raw_materials_in. No scoop_config fallback.
 */
async function loadRmScoopBillInCatalog(pool) {
    let fromRmScoop = false;
    let catalog = [];
    try {
        if (!(await rmScoopTableExists(pool))) {
            return { catalog, fromRmScoop: false };
        }
        fromRmScoop = true;
        const { rows } = await pool.query(`
            SELECT
                TRIM(rmi.pg_no) AS pg_no,
                ${sqlRmScoopInWire('rms', 'rmi', 'rss')} AS scoop_in,
                rms.factor,
                rms.version
            FROM public.raw_materials_scoop rms
            INNER JOIN public.raw_materials_in rmi ON rmi.scoop_id = rms.scoop_id
            ${RSS_JOIN_IN}
            WHERE LOWER(TRIM(rms.status)) = 'active'
              AND rms.scoop_name IS NOT NULL
              AND TRIM(rms.scoop_name) <> ''
              AND rmi.pg_no IS NOT NULL
              AND TRIM(rmi.pg_no) <> ''
            ORDER BY TRIM(rmi.pg_no), scoop_in, rms.version DESC
        `);
        catalog = mapRmScoopInRowsToCatalog(rows);
    } catch (_e) {
        if (fromRmScoop) catalog = [];
    }
    return { catalog, fromRmScoop };
}

/**
 * Inventory Out SCOOP_OUT_CATALOG from raw_materials_scoop + raw_materials_out. No scoop_config fallback.
 */
async function loadRmScoopBillOutCatalog(pool) {
    let fromRmScoop = false;
    let catalog = [];
    try {
        if (!(await rmScoopTableExists(pool))) {
            return { catalog, fromRmScoop: false };
        }
        fromRmScoop = true;
        const { rows } = await pool.query(`
            SELECT
                TRIM(rmo.pg_no) AS pg_no,
                ${sqlRmScoopOutWire('rms', 'rmo', 'rss')} AS scoop_out,
                rms.factor,
                rms.version
            FROM public.raw_materials_scoop rms
            INNER JOIN public.raw_materials_out rmo ON rmo.scoop_id = rms.scoop_id
            ${RSS_JOIN_OUT}
            WHERE LOWER(TRIM(rms.status)) = 'active'
              AND rms.scoop_name IS NOT NULL
              AND TRIM(rms.scoop_name) <> ''
              AND rmo.pg_no IS NOT NULL
              AND TRIM(rmo.pg_no) <> ''
            ORDER BY TRIM(rmo.pg_no), scoop_out, rms.version DESC
        `);
        catalog = mapRmScoopOutRowsToCatalog(rows);
    } catch (_e) {
        if (fromRmScoop) catalog = [];
    }
    return { catalog, fromRmScoop };
}

/**
 * Recipe Maker ingredient scoops (raw materials) from raw_materials_scoop + raw_materials_reciepe.
 * Dish / processed scoops come from dishes_scoop lookups, not scoop_config.
 */
async function loadRmScoopRecipeCatalog(pool) {
    let fromRmScoop = false;
    let catalog = [];
    try {
        if (!(await rmScoopTableExists(pool))) {
            return { catalog, fromRmScoop: false };
        }
        fromRmScoop = true;
        const { rows } = await pool.query(`
            SELECT
                TRIM(rmr.pg_no) AS pg_no,
                ${sqlRmScoopRecipeWire('rms', 'rmr', 'rss')} AS recipe_scoop,
                rms.factor,
                rms.version
            FROM public.raw_materials_scoop rms
            INNER JOIN public.raw_materials_reciepe rmr ON rmr.scoop_id = rms.scoop_id
            ${RSS_JOIN_RECIPE}
            WHERE LOWER(TRIM(rms.status)) = 'active'
              AND rms.scoop_name IS NOT NULL
              AND TRIM(rms.scoop_name) <> ''
              AND rmr.pg_no IS NOT NULL
              AND TRIM(rmr.pg_no) <> ''
            ORDER BY TRIM(rmr.pg_no), recipe_scoop, rms.version DESC
        `);
        catalog = mapRmScoopRecipeRowsToCatalog(rows);
    } catch (_e) {
        if (fromRmScoop) catalog = [];
    }
    return { catalog, fromRmScoop };
}

/**
 * In-tab inventory preview scoop per itemname from raw_materials_inventory. No scoop_config.
 */
async function loadRmScoopInventoryCatalog(pool) {
    const out = {};
    try {
        if (!(await rmScoopTableExists(pool))) return out;
        const exists = await pool.query(
            `SELECT to_regclass('public.raw_materials_inventory') AS reg`
        );
        if (!(exists.rows[0] && exists.rows[0].reg)) return out;
        const { rows } = await pool.query(`
            SELECT
                TRIM(rm.itemname) AS itemname,
                ${sqlRmScoopWire('rms', 'rmi', '_inventory', 'rss')} AS scoop_inventory
            FROM public.raw_materials rm
            INNER JOIN public.raw_materials_inventory rmi
                ON TRIM(rmi.pg_no) = TRIM(rm."pgNo")
            INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
            LEFT JOIN public.raw_material_selected_scoop rss
                ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
            WHERE LOWER(TRIM(rms.status)) = 'active'
              AND rm.itemname IS NOT NULL AND TRIM(rm.itemname) <> ''
            ORDER BY TRIM(rm.itemname), rms.version DESC
        `);
        for (const r of rows || []) {
            const name = String(r.itemname || '').trim();
            const scoop = String(r.scoop_inventory || '').trim();
            if (name && scoop && !out[name]) out[name] = scoop;
        }
    } catch (_e) {
        return {};
    }
    return out;
}

module.exports = {
    loadRmScoopBillInCatalog,
    loadRmScoopBillOutCatalog,
    loadRmScoopRecipeCatalog,
    loadRmScoopInventoryCatalog,
    sqlRmScoopItemNameLower,
    sqlRmScoopInWire,
    sqlRmScoopOutWire,
    sqlRmScoopRecipeWire
};