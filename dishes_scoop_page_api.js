'use strict';

/**
 * dishes_scoop.html — v2 dish scoop master + context lookups.
 */
const { createPgPool } = require('./pgPoolConfig');

const LOOKUP_DEFS = [
    { key: 'out', table: 'dishes_out', suffix: '_out' },
    { key: 'reciepe', table: 'dishes_reciepe', suffix: '_reciepe' },
    { key: 'inventory', table: 'dishes_inventory', suffix: '_inventory' }
];

const TEMP_ONE_PORTION_COMMENT =
    'temp default: factor 250 gm = 1 portion (per-dish sizes TBD, e.g. veg biryani 300 gm, water 1 piece)';

let pagePool;

function getPool() {
    if (!pagePool) {
        const { Pool } = require('pg');
        pagePool = createPgPool(Pool);
    }
    return pagePool;
}

function trim(s) {
    return String(s == null ? '' : s).trim();
}

function normStatus(s) {
    return trim(s).toLowerCase() || 'active';
}

function numOrNull(v) {
    if (v === '' || v == null) return null;
    const n = Number(v);
    return Number.isFinite(n) ? n : null;
}

function lookupSuffix(_defKey, _scoopName, fallback) {
    return fallback;
}

async function resolveScoopItemName(client, dishCode) {
    const r1 = await client.query(
        `SELECT selected_scoop_name AS name
         FROM public.dishes_default_scoop_destination_unit
         WHERE TRIM(dish_code) = $1
         LIMIT 1`,
        [dishCode]
    );
    if (r1.rows[0] && trim(r1.rows[0].name)) return trim(r1.rows[0].name);

    const r2 = await client.query(
        `SELECT TRIM(dish_name) AS name
         FROM public.dishes
         WHERE TRIM(dish_code) = $1
         ORDER BY last_updated_at DESC NULLS LAST, id DESC
         LIMIT 1`,
        [dishCode]
    );
    if (r2.rows[0] && trim(r2.rows[0].name)) return trim(r2.rows[0].name);
    return null;
}

const DEST_CORES = ['gm', 'ml', 'piece'];

function destQtyColumns(dest) {
    return {
        qtyInGrams: dest === 'gm' ? 1 : null,
        qtyInMl: dest === 'ml' ? 1 : null,
        qtyInPiece: dest === 'piece' ? 1 : null
    };
}

async function ensureDefaultDest(client, dishCode, scoopItemName, destinationUnit) {
    const dest = trim(destinationUnit).toLowerCase() || 'gm';
    if (!DEST_CORES.includes(dest)) {
        throw new Error('destinationUnit must be gm, ml, or piece');
    }
    await client.query(
        `INSERT INTO public.dishes_default_scoop_destination_unit (
            dish_code, destination_unit, selected_scoop_name, scoop_name, factor, source
        )
        VALUES ($1, $2, $3, $2, 1, 'dishes_scoop_ui')
        ON CONFLICT (dish_code) DO UPDATE
            SET selected_scoop_name = EXCLUDED.selected_scoop_name`,
        [dishCode, dest, scoopItemName]
    );
}

async function applyDestination(body) {
    const dishCode = trim(body.dishCode);
    const dest = trim(body.destinationUnit).toLowerCase();
    if (!dishCode) throw new Error('dishCode is required');
    if (!DEST_CORES.includes(dest)) {
        throw new Error('destinationUnit must be gm, ml, or piece');
    }

    const client = await getPool().connect();
    try {
        await client.query('BEGIN');

        const dish = await client.query(
            `SELECT TRIM(dish_name) AS dish_name FROM public.dishes WHERE TRIM(dish_code) = $1 LIMIT 1`,
            [dishCode]
        );
        if (!dish.rows.length) {
            throw new Error(`dish_code ${dishCode} is not in dishes`);
        }
        const scoopItemName = (await resolveScoopItemName(client, dishCode)) || trim(dish.rows[0].dish_name);

        const before = await client.query(
            `SELECT LOWER(TRIM(destination_unit)) AS dest
             FROM public.dishes_default_scoop_destination_unit
             WHERE TRIM(dish_code) = $1`,
            [dishCode]
        );
        const oldDest = before.rows[0] ? trim(before.rows[0].dest) : null;

        await client.query(
            `INSERT INTO public.dishes_default_scoop_destination_unit (
                dish_code, destination_unit, selected_scoop_name, scoop_name, factor, source
            )
            VALUES ($1, $2, $3, $2, 1, 'dishes_scoop_ui')
            ON CONFLICT (dish_code) DO UPDATE
                SET destination_unit = EXCLUDED.destination_unit,
                    selected_scoop_name = EXCLUDED.selected_scoop_name,
                    scoop_name = EXCLUDED.scoop_name`,
            [dishCode, dest, scoopItemName]
        );

        const existing = await client.query(
            `SELECT scoop_id FROM public.dishes_scoop
             WHERE TRIM(scoop_item_id) = $1
               AND LOWER(TRIM(scoop_name)) = $2
               AND LOWER(TRIM(status)) = 'active'
             LIMIT 1`,
            [dishCode, dest]
        );

        let destScoopId;
        let destScoopCreated = false;
        if (existing.rows.length) {
            destScoopId = Number(existing.rows[0].scoop_id);
        } else {
            const qty = destQtyColumns(dest);
            const ins = await client.query(
                `INSERT INTO public.dishes_scoop (
                    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
                    qty_in_grams, qty_in_ml, qty_in_piece, comments
                ) VALUES ($1,$2,$3,1,1,'active',$4,$5,$6,$7)
                RETURNING scoop_id`,
                [
                    dishCode,
                    scoopItemName,
                    dest,
                    qty.qtyInGrams,
                    qty.qtyInMl,
                    qty.qtyInPiece,
                    'dest unit core after dest switch; fix recipe/out wires on scoops or gap page'
                ]
            );
            destScoopId = Number(ins.rows[0].scoop_id);
            destScoopCreated = true;
        }

        await syncLookups(client, dishCode, destScoopId, dest, {
            out: true,
            reciepe: true,
            inventory: false
        });

        await client.query('COMMIT');
        return {
            dishCode,
            oldDest,
            destinationUnit: dest,
            deleted: [],
            destScoopId,
            destScoopCreated
        };
    } catch (e) {
        await client.query('ROLLBACK');
        throw e;
    } finally {
        client.release();
    }
}

function emptyLookupState() {
    const state = {};
    for (const def of LOOKUP_DEFS) {
        state[def.key] = {
            present: false,
            suffix: def.suffix,
            table: def.table
        };
    }
    return state;
}

function lookupPresent(lookups, key) {
    const v = lookups && lookups[key];
    if (v && typeof v === 'object') return !!v.present;
    return !!v;
}

async function loadLookupFlags(client, scoopIds) {
    const out = new Map();
    if (!scoopIds.length) return out;
    const { rows } = await client.query(
        `SELECT scoop_id, lookup_key, suffix, lookup_table, wire
         FROM public.v_dishes_scoop_lookup_wires
         WHERE scoop_id = ANY($1::bigint[])`,
        [scoopIds]
    );
    for (const row of rows) {
        const id = Number(row.scoop_id);
        const key = trim(row.lookup_key);
        if (!key) continue;
        if (!out.has(id)) out.set(id, emptyLookupState());
        const def = LOOKUP_DEFS.find((d) => d.key === key);
        out.get(id)[key] = {
            present: true,
            suffix: trim(row.suffix) || (def && def.suffix) || '',
            table: trim(row.lookup_table) || (def && def.table) || '',
            wire: trim(row.wire) || null
        };
    }
    return out;
}

async function previewLookupWires(dishCode, scoopName, lookupKeys) {
    const code = trim(dishCode);
    const core = trim(scoopName);
    const keys = (lookupKeys || []).map((k) => trim(k)).filter(Boolean);
    if (!code || !core || !keys.length) return { wires: [] };

    const existing = await getPool().query(
        `SELECT lookup_key, lookup_table, suffix, wire
         FROM public.v_dishes_scoop_lookup_wires
         WHERE TRIM(dish_code) = TRIM($1)
           AND LOWER(TRIM(scoop_core)) = LOWER(TRIM($2))
           AND LOWER(TRIM(status)) = 'active'
           AND lookup_key = ANY($3::text[])
         ORDER BY lookup_key`,
        [code, core, keys]
    );
    return {
        wires: existing.rows.map((r) => ({
            key: trim(r.lookup_key),
            table: trim(r.lookup_table),
            suffix: trim(r.suffix),
            wire: trim(r.wire)
        }))
    };
}

function mapScoopRow(row, lookups) {
    const id = Number(row.scoop_id);
    const flags = lookups.get(id) || emptyLookupState();
    return {
        scoopId: id,
        dishCode: trim(row.scoop_item_id),
        scoopItemName: trim(row.scoop_item_name),
        scoopName: trim(row.scoop_name),
        factor: row.factor != null ? Number(row.factor) : null,
        version: Number(row.version),
        status: normStatus(row.status),
        qtyInGrams: row.qty_in_grams != null ? Number(row.qty_in_grams) : null,
        qtyInMl: row.qty_in_ml != null ? Number(row.qty_in_ml) : null,
        qtyInPiece: row.qty_in_piece != null ? Number(row.qty_in_piece) : null,
        comments: row.comments,
        lookups: { ...flags }
    };
}

async function listDishCatalog() {
    const pool = getPool();
    const { rows } = await pool.query(
        `SELECT
            TRIM(d.dish_code) AS "dishCode",
            TRIM(d.dish_name) AS "dishName",
            COALESCE(NULLIF(TRIM(ddu.destination_unit), ''), 'gm') AS "destinationUnit",
            COALESCE(NULLIF(TRIM(ddu.selected_scoop_name), ''), TRIM(d.dish_name)) AS "scoopItemName"
         FROM public.dishes d
         LEFT JOIN public.dishes_default_scoop_destination_unit ddu
            ON TRIM(ddu.dish_code) = TRIM(d.dish_code)
         WHERE d.dish_code IS NOT NULL
           AND TRIM(d.dish_code) <> ''
         ORDER BY d.dish_name, d.dish_code`
    );
    return {
        lookupDefs: LOOKUP_DEFS,
        rows: rows.map((r) => ({
            dishCode: trim(r.dishCode),
            dishName: trim(r.dishName),
            destinationUnit: trim(r.destinationUnit) || 'gm',
            scoopItemName: trim(r.scoopItemName) || null
        }))
    };
}

async function deleteScoopById(scoopId) {
    const id = Number(scoopId);
    if (!Number.isFinite(id)) throw new Error('Invalid scoopId');
    const { rowCount } = await getPool().query(
        `DELETE FROM public.dishes_scoop WHERE scoop_id = $1`,
        [id]
    );
    if (!rowCount) throw new Error('scoopId not found');
    return { deleted: true, scoopId: id };
}

async function listScoopsForDish(dishCode, includeInactive) {
    const pool = getPool();
    const { rows } = await pool.query(
        `SELECT *
         FROM public.dishes_scoop
         WHERE TRIM(scoop_item_id) = $1
           AND ($2::boolean OR LOWER(TRIM(status)) = 'active')
         ORDER BY LOWER(TRIM(scoop_name)), version DESC`,
        [dishCode, !!includeInactive]
    );
    const ids = rows.map((r) => Number(r.scoop_id));
    const lookups = await loadLookupFlags(pool, ids);
    return rows.map((r) => mapScoopRow(r, lookups));
}

function conversionFieldsChanged(existing, body) {
    const factor = numOrNull(body.factor);
    const g = numOrNull(body.qtyInGrams);
    const ml = numOrNull(body.qtyInMl);
    const p = numOrNull(body.qtyInPiece);
    if (numOrNull(existing.factor) !== factor) return true;
    if (numOrNull(existing.qty_in_grams) !== g) return true;
    if (numOrNull(existing.qty_in_ml) !== ml) return true;
    if (numOrNull(existing.qty_in_piece) !== p) return true;
    return false;
}

function commentsField(body) {
    return body.comments != null ? String(body.comments) : null;
}

async function syncLookups(client, dishCode, scoopId, scoopName, lookups) {
    for (const def of LOOKUP_DEFS) {
        const on = lookupPresent(lookups, def.key);
        const suffix = lookupSuffix(def.key, scoopName, def.suffix);
        if (on) {
            await client.query(
                `INSERT INTO public.${def.table} (dish_code, scoop_id, suffix)
                 VALUES ($1, $2, $3)
                 ON CONFLICT (dish_code, scoop_id) DO UPDATE SET suffix = EXCLUDED.suffix`,
                [dishCode, scoopId, suffix]
            );
        } else {
            await client.query(
                `DELETE FROM public.${def.table}
                 WHERE dish_code = $1 AND scoop_id = $2`,
                [dishCode, scoopId]
            );
        }
    }
}

async function transferLookups(client, dishCode, oldScoopId, newScoopId, scoopName) {
    for (const def of LOOKUP_DEFS) {
        const suffix = lookupSuffix(def.key, scoopName, def.suffix);
        await client.query(
            `DELETE FROM public.${def.table}
             WHERE dish_code = $1 AND scoop_id = $2`,
            [dishCode, newScoopId]
        );
        await client.query(
            `UPDATE public.${def.table}
             SET scoop_id = $3, suffix = $4
             WHERE dish_code = $1 AND scoop_id = $2`,
            [dishCode, oldScoopId, newScoopId, suffix]
        );
    }
}

async function saveScoopV2(body) {
    const dishCode = trim(body.dishCode);
    const scoopName = trim(body.scoopName);
    if (!dishCode) throw new Error('dishCode is required');
    if (!scoopName) throw new Error('scoopName (core key) is required');

    const lookups = body.lookups || {};
    const scoopId = body.scoopId != null ? Number(body.scoopId) : null;
    const destIn = trim(body.destinationUnit);

    const client = await getPool().connect();
    try {
        await client.query('BEGIN');

        const dish = await client.query(
            `SELECT TRIM(dish_name) AS dish_name FROM public.dishes WHERE TRIM(dish_code) = $1 LIMIT 1`,
            [dishCode]
        );
        if (!dish.rows.length) {
            throw new Error(`dish_code ${dishCode} is not in dishes`);
        }

        const scoopItemName = (await resolveScoopItemName(client, dishCode)) || trim(dish.rows[0].dish_name);
        await ensureDefaultDest(client, dishCode, scoopItemName, destIn || 'gm');

        const factor = numOrNull(body.factor);
        const qtyInGrams = numOrNull(body.qtyInGrams);
        const qtyInMl = numOrNull(body.qtyInMl);
        const qtyInPiece = numOrNull(body.qtyInPiece);

        let comments = commentsField(body);
        if (
            scoopName.toLowerCase() === '1_portion' &&
            (!comments || !trim(comments)) &&
            factor === 250
        ) {
            comments = TEMP_ONE_PORTION_COMMENT;
        }

        let activeScoopId;
        let versionBumped = false;

        if (scoopId) {
            const cur = await client.query(
                `SELECT * FROM public.dishes_scoop WHERE scoop_id = $1 FOR UPDATE`,
                [scoopId]
            );
            if (!cur.rows.length) throw new Error('scoopId not found');
            const row = cur.rows[0];
            if (trim(row.scoop_item_id) !== dishCode) {
                throw new Error('scoopId does not match dishCode');
            }
            if (trim(row.scoop_name) !== scoopName) {
                throw new Error('scoopName cannot be renamed; create a new scoop key instead');
            }
            if (normStatus(row.status) !== 'active') {
                throw new Error('Only active scoops can be edited');
            }

            if (conversionFieldsChanged(row, body)) {
                versionBumped = true;
                await client.query(
                    `UPDATE public.dishes_scoop SET status = 'inactive' WHERE scoop_id = $1`,
                    [scoopId]
                );
                const ins = await client.query(
                    `INSERT INTO public.dishes_scoop (
                        scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
                        qty_in_grams, qty_in_ml, qty_in_piece, comments
                    ) VALUES ($1,$2,$3,$4,$5,'active',$6,$7,$8,$9)
                    RETURNING scoop_id`,
                    [
                        dishCode,
                        scoopItemName,
                        scoopName,
                        factor,
                        Number(row.version) + 1,
                        qtyInGrams,
                        qtyInMl,
                        qtyInPiece,
                        comments
                    ]
                );
                activeScoopId = Number(ins.rows[0].scoop_id);
                await transferLookups(client, dishCode, scoopId, activeScoopId, scoopName);
            } else {
                activeScoopId = scoopId;
                await client.query(
                    `UPDATE public.dishes_scoop
                     SET comments = $2, scoop_item_name = $3, last_updated_at = CURRENT_TIMESTAMP
                     WHERE scoop_id = $1`,
                    [scoopId, comments, scoopItemName]
                );
            }
        } else {
            const dup = await client.query(
                `SELECT scoop_id FROM public.dishes_scoop
                 WHERE scoop_item_id = $1 AND scoop_name = $2 AND LOWER(TRIM(status)) = 'active'
                 LIMIT 1`,
                [dishCode, scoopName]
            );
            if (dup.rows.length) {
                throw new Error(
                    `Active scoop "${scoopName}" already exists for dish ${dishCode}. Edit it instead.`
                );
            }
            const ins = await client.query(
                `INSERT INTO public.dishes_scoop (
                    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
                    qty_in_grams, qty_in_ml, qty_in_piece, comments
                ) VALUES ($1,$2,$3,$4,1,'active',$5,$6,$7,$8)
                RETURNING scoop_id`,
                [dishCode, scoopItemName, scoopName, factor, qtyInGrams, qtyInMl, qtyInPiece, comments]
            );
            activeScoopId = Number(ins.rows[0].scoop_id);
        }

        await syncLookups(client, dishCode, activeScoopId, scoopName, lookups);

        const flags = await loadLookupFlags(client, [activeScoopId]);
        const lookupState = flags.get(activeScoopId) || emptyLookupState();

        await client.query('COMMIT');
        return {
            scoopId: activeScoopId,
            dishCode,
            scoopName,
            versionBumped,
            lookups: lookupState
        };
    } catch (e) {
        await client.query('ROLLBACK');
        throw e;
    } finally {
        client.release();
    }
}

function registerDishesScoopPageRoutes(app) {
    app.get('/api/dishes-scoop/v2/dish-list', async (req, res) => {
        try {
            const data = await listDishCatalog();
            res.json(data);
        } catch (err) {
            console.error('GET /api/dishes-scoop/v2/dish-list', err);
            res.status(500).json({ error: err.message || 'Database error' });
        }
    });

    app.delete('/api/dishes-scoop/v2/:scoopId', async (req, res) => {
        try {
            const result = await deleteScoopById(req.params.scoopId);
            res.json({ ok: true, ...result });
        } catch (err) {
            console.error('DELETE /api/dishes-scoop/v2/:scoopId', err);
            const msg = err.message || 'Database error';
            res.status(msg.includes('not found') || msg.includes('Invalid') ? 404 : 500).json({ error: msg });
        }
    });

    app.get('/api/dishes-scoop/v2/preview-wires', async (req, res) => {
        const dishCode = trim(req.query.dishCode);
        const scoopName = trim(req.query.scoopName);
        const lookupKeys = String(req.query.lookups || '')
            .split(',')
            .map((s) => trim(s))
            .filter(Boolean);
        if (!dishCode || !scoopName) {
            return res.status(400).json({ error: 'dishCode and scoopName query required' });
        }
        try {
            const data = await previewLookupWires(dishCode, scoopName, lookupKeys);
            res.json(data);
        } catch (err) {
            console.error('GET /api/dishes-scoop/v2/preview-wires', err);
            res.status(500).json({ error: err.message || 'Database error' });
        }
    });

    app.get('/api/dishes-scoop/v2', async (req, res) => {
        const dishCode = trim(req.query.dishCode);
        if (!dishCode) return res.status(400).json({ error: 'dishCode query required' });
        const includeInactive = String(req.query.includeInactive || '') === '1';
        try {
            const rows = await listScoopsForDish(dishCode, includeInactive);
            res.json({ dishCode, rows, lookupDefs: LOOKUP_DEFS });
        } catch (err) {
            console.error('GET /api/dishes-scoop/v2', err);
            res.status(500).json({ error: err.message || 'Database error' });
        }
    });

    app.post('/api/dishes-scoop/v2/destination', async (req, res) => {
        try {
            const result = await applyDestination(req.body || {});
            res.json({ ok: true, ...result });
        } catch (err) {
            console.error('POST /api/dishes-scoop/v2/destination', err);
            const msg = err.message || 'Database error';
            const status = msg.includes('required') || msg.includes('must be') || msg.includes('not in')
                ? 400
                : 500;
            res.status(status).json({ error: msg });
        }
    });

    app.post('/api/dishes-scoop/v2', async (req, res) => {
        try {
            const result = await saveScoopV2(req.body || {});
            res.status(201).json({ ok: true, ...result });
        } catch (err) {
            console.error('POST /api/dishes-scoop/v2', err);
            const msg = err.message || 'Database error';
            const status = msg.includes('required') || msg.includes('cannot') || msg.includes('already')
                ? 400
                : 500;
            res.status(status).json({ error: msg });
        }
    });
}

module.exports = { registerDishesScoopPageRoutes };
