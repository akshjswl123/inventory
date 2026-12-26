'use strict';

/**
 * raw_materials_scoop.html — v2 scoop master + context lookups (in/out/reciepe/inventory).
 */
const { createPgPool } = require('./pgPoolConfig');

const LOOKUP_DEFS = [
    { key: 'in', table: 'raw_materials_in', suffix: '_in' },
    { key: 'out', table: 'raw_materials_out', suffix: '_out' },
    { key: 'reciepe', table: 'raw_materials_reciepe', suffix: '_reciepe' },
    { key: 'inventory', table: 'raw_materials_inventory', suffix: '_inventory' }
];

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

async function resolveScoopItemName(client, pgNo) {
    const r1 = await client.query(
        `SELECT selected_scoop_name AS name
         FROM public.raw_material_selected_scoop
         WHERE TRIM(pg_no_or_dishcode) = $1
         LIMIT 1`,
        [pgNo]
    );
    if (r1.rows[0] && trim(r1.rows[0].name)) return trim(r1.rows[0].name);

    const r2 = await client.query(
        `SELECT TRIM(itemname) AS name
         FROM public.raw_materials
         WHERE TRIM("pgNo") = $1
         ORDER BY itemname
         LIMIT 1`,
        [pgNo]
    );
    if (r2.rows[0] && trim(r2.rows[0].name)) return trim(r2.rows[0].name);
    return null;
}

async function loadLookupFlags(client, scoopIds) {
    const out = new Map();
    if (!scoopIds.length) return out;
    for (const def of LOOKUP_DEFS) {
        const { rows } = await client.query(
            `SELECT scoop_id FROM public.${def.table}
             WHERE scoop_id = ANY($1::bigint[])`,
            [scoopIds]
        );
        for (const row of rows) {
            const id = Number(row.scoop_id);
            if (!out.has(id)) out.set(id, { in: false, out: false, reciepe: false, inventory: false });
            out.get(id)[def.key] = true;
        }
    }
    return out;
}

function mapScoopRow(row, lookups) {
    const id = Number(row.scoop_id);
    const flags = lookups.get(id) || { in: false, out: false, reciepe: false, inventory: false };
    return {
        scoopId: id,
        pgNo: trim(row.scoop_item_id),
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

async function listPgCatalog() {
    const pool = getPool();
    const { rows } = await pool.query(
        `SELECT
            rdu.pg_no AS "pgNo",
            rdu.destination_unit AS "destinationUnit",
            rss.selected_scoop_name AS "scoopItemName"
         FROM public.raw_materials_destination_unit rdu
         LEFT JOIN public.raw_material_selected_scoop rss
            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rdu.pg_no)
         ORDER BY TRIM(rdu.pg_no)`
    );
    const catalog = rows.map(r => ({
        pgNo: trim(r.pgNo),
        destinationUnit: trim(r.destinationUnit),
        scoopItemName: trim(r.scoopItemName) || null
    }));

    const { rows: matRows } = await pool.query(
        `SELECT DISTINCT
            TRIM(rm."pgNo") AS "pgNo",
            TRIM(rm.itemname) AS itemname
         FROM public.raw_materials rm
         INNER JOIN public.raw_materials_destination_unit rdu
            ON rdu.pg_no = TRIM(rm."pgNo")
         WHERE rm."pgNo" IS NOT NULL
           AND TRIM(rm."pgNo") <> ''
           AND rm.itemname IS NOT NULL
           AND TRIM(rm.itemname) <> ''
         ORDER BY itemname, "pgNo"`
    );
    const materials = matRows.map(r => ({
        pgNo: trim(r.pgNo),
        itemname: trim(r.itemname)
    }));

    return { rows: catalog, materials };
}

async function deleteScoopById(scoopId) {
    const id = Number(scoopId);
    if (!Number.isFinite(id)) throw new Error('Invalid scoopId');
    const { rowCount } = await getPool().query(
        `DELETE FROM public.raw_materials_scoop WHERE scoop_id = $1`,
        [id]
    );
    if (!rowCount) throw new Error('scoopId not found');
    return { deleted: true, scoopId: id };
}

async function listScoopsForPg(pgNo, includeInactive) {
    const pool = getPool();
    const { rows } = await pool.query(
        `SELECT *
         FROM public.raw_materials_scoop
         WHERE TRIM(scoop_item_id) = $1
           AND ($2::boolean OR LOWER(TRIM(status)) = 'active')
         ORDER BY LOWER(TRIM(scoop_name)), version DESC`,
        [pgNo, !!includeInactive]
    );
    const ids = rows.map(r => Number(r.scoop_id));
    const lookups = await loadLookupFlags(pool, ids);
    return rows.map(r => mapScoopRow(r, lookups));
}

/** Factor / qty changes create a new version; comments update in place on the active row. */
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

async function syncLookups(client, pgNo, scoopId, lookups) {
    for (const def of LOOKUP_DEFS) {
        const on = !!(lookups && lookups[def.key]);
        if (on) {
            await client.query(
                `INSERT INTO public.${def.table} (pg_no, scoop_id, suffix)
                 VALUES ($1, $2, $3)
                 ON CONFLICT (pg_no, scoop_id) DO UPDATE SET suffix = EXCLUDED.suffix`,
                [pgNo, scoopId, def.suffix]
            );
        } else {
            await client.query(
                `DELETE FROM public.${def.table}
                 WHERE pg_no = $1 AND scoop_id = $2`,
                [pgNo, scoopId]
            );
        }
    }
}

async function transferLookups(client, pgNo, oldScoopId, newScoopId) {
    for (const def of LOOKUP_DEFS) {
        await client.query(
            `DELETE FROM public.${def.table}
             WHERE pg_no = $1 AND scoop_id = $2`,
            [pgNo, newScoopId]
        );
        await client.query(
            `UPDATE public.${def.table}
             SET scoop_id = $3, suffix = $4
             WHERE pg_no = $1 AND scoop_id = $2`,
            [pgNo, oldScoopId, newScoopId, def.suffix]
        );
    }
}

async function saveScoopV2(body) {
    const pgNo = trim(body.pgNo);
    const scoopName = trim(body.scoopName);
    if (!pgNo) throw new Error('pgNo is required');
    if (!scoopName) throw new Error('scoopName (core key) is required');

    const lookups = body.lookups || {};
    const scoopId = body.scoopId != null ? Number(body.scoopId) : null;

    const client = await getPool().connect();
    try {
        await client.query('BEGIN');

        const rdu = await client.query(
            `SELECT 1 FROM public.raw_materials_destination_unit WHERE pg_no = $1`,
            [pgNo]
        );
        if (!rdu.rows.length) {
            throw new Error(`pgNo ${pgNo} has no raw_materials_destination_unit row`);
        }

        const scoopItemName = await resolveScoopItemName(client, pgNo);
        if (!scoopItemName) {
            throw new Error(
                `No scoop item name for pgNo ${pgNo}. Set raw_material_selected_scoop first.`
            );
        }

        const factor = numOrNull(body.factor);
        const qtyInGrams = numOrNull(body.qtyInGrams);
        const qtyInMl = numOrNull(body.qtyInMl);
        const qtyInPiece = numOrNull(body.qtyInPiece);

        let activeScoopId;
        let versionBumped = false;

        if (scoopId) {
            const cur = await client.query(
                `SELECT * FROM public.raw_materials_scoop WHERE scoop_id = $1 FOR UPDATE`,
                [scoopId]
            );
            if (!cur.rows.length) throw new Error('scoopId not found');
            const row = cur.rows[0];
            if (trim(row.scoop_item_id) !== pgNo) {
                throw new Error('scoopId does not match pgNo');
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
                    `UPDATE public.raw_materials_scoop SET status = 'inactive' WHERE scoop_id = $1`,
                    [scoopId]
                );
                const ins = await client.query(
                    `INSERT INTO public.raw_materials_scoop (
                        scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
                        qty_in_grams, qty_in_ml, qty_in_piece, comments
                    ) VALUES ($1,$2,$3,$4,$5,'active',$6,$7,$8,$9)
                    RETURNING scoop_id`,
                    [
                        pgNo,
                        scoopItemName,
                        scoopName,
                        factor,
                        Number(row.version) + 1,
                        qtyInGrams,
                        qtyInMl,
                        qtyInPiece,
                        commentsField(body)
                    ]
                );
                activeScoopId = Number(ins.rows[0].scoop_id);
                await transferLookups(client, pgNo, scoopId, activeScoopId);
            } else {
                activeScoopId = scoopId;
                await client.query(
                    `UPDATE public.raw_materials_scoop
                     SET comments = $2, scoop_item_name = $3, last_updated_at = CURRENT_TIMESTAMP
                     WHERE scoop_id = $1`,
                    [scoopId, commentsField(body), scoopItemName]
                );
            }
        } else {
            const dup = await client.query(
                `SELECT scoop_id FROM public.raw_materials_scoop
                 WHERE scoop_item_id = $1 AND scoop_name = $2 AND LOWER(TRIM(status)) = 'active'
                 LIMIT 1`,
                [pgNo, scoopName]
            );
            if (dup.rows.length) {
                throw new Error(
                    `Active scoop "${scoopName}" already exists for pgNo ${pgNo}. Edit it instead.`
                );
            }
            const ins = await client.query(
                `INSERT INTO public.raw_materials_scoop (
                    scoop_item_id, scoop_item_name, scoop_name, factor, version, status,
                    qty_in_grams, qty_in_ml, qty_in_piece, comments
                ) VALUES ($1,$2,$3,$4,1,'active',$5,$6,$7,$8)
                RETURNING scoop_id`,
                [pgNo, scoopItemName, scoopName, factor, qtyInGrams, qtyInMl, qtyInPiece, commentsField(body)]
            );
            activeScoopId = Number(ins.rows[0].scoop_id);
        }

        await syncLookups(client, pgNo, activeScoopId, lookups);

        const flags = await loadLookupFlags(client, [activeScoopId]);
        const lookupState = flags.get(activeScoopId) || {
            in: false,
            out: false,
            reciepe: false,
            inventory: false
        };

        await client.query('COMMIT');
        return {
            scoopId: activeScoopId,
            pgNo,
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

function registerRawMaterialsScoopPageRoutes(app) {
    app.get('/api/raw-materials-scoop/v2/pg-list', async (req, res) => {
        try {
            const data = await listPgCatalog();
            res.json(data);
        } catch (err) {
            console.error('GET /api/raw-materials-scoop/v2/pg-list', err);
            res.status(500).json({ error: err.message || 'Database error' });
        }
    });

    app.delete('/api/raw-materials-scoop/v2/:scoopId', async (req, res) => {
        try {
            const result = await deleteScoopById(req.params.scoopId);
            res.json({ ok: true, ...result });
        } catch (err) {
            console.error('DELETE /api/raw-materials-scoop/v2/:scoopId', err);
            const msg = err.message || 'Database error';
            res.status(msg.includes('not found') || msg.includes('Invalid') ? 404 : 500).json({ error: msg });
        }
    });

    app.get('/api/raw-materials-scoop/v2', async (req, res) => {
        const pgNo = trim(req.query.pgNo);
        if (!pgNo) return res.status(400).json({ error: 'pgNo query required' });
        const includeInactive = String(req.query.includeInactive || '') === '1';
        try {
            const rows = await listScoopsForPg(pgNo, includeInactive);
            res.json({ pgNo, rows });
        } catch (err) {
            console.error('GET /api/raw-materials-scoop/v2', err);
            res.status(500).json({ error: err.message || 'Database error' });
        }
    });

    app.post('/api/raw-materials-scoop/v2', async (req, res) => {
        try {
            const result = await saveScoopV2(req.body || {});
            res.status(201).json({ ok: true, ...result });
        } catch (err) {
            console.error('POST /api/raw-materials-scoop/v2', err);
            const msg = err.message || 'Database error';
            const status = msg.includes('required') || msg.includes('cannot') || msg.includes('already')
                ? 400
                : 500;
            res.status(status).json({ error: msg });
        }
    });
}

module.exports = { registerRawMaterialsScoopPageRoutes };