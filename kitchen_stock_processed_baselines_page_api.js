'use strict';

const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { withAppRoleEnsure } = require('./appRoleSql');

const ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '49_kitchen_stock_processed_baselines.sql'),
        'utf8'
    ),
    'kitchen_stock_processed_baselines'
);

const PROCESSED_DISHES_CATALOG_SQL = `
SELECT
    d.dish_code,
    d.dish_name,
    COALESCE(NULLIF(LOWER(TRIM(ddu.destination_unit)), ''), 'gm') AS destination_unit,
    dc.dish_cost,
    w.wire AS inventory_scoop_wire,
    w.scoop_factor AS inventory_factor
FROM public.dishes d
LEFT JOIN public.dishes_default_scoop_destination_unit ddu
    ON TRIM(ddu.dish_code) = TRIM(d.dish_code)
LEFT JOIN public.dish_cost dc
    ON UPPER(TRIM(dc.dish_code)) = UPPER(TRIM(d.dish_code))
LEFT JOIN LATERAL (
    SELECT wire, scoop_factor
    FROM public.v_dishes_scoop_lookup_wires
    WHERE UPPER(TRIM(dish_code)) = UPPER(TRIM(d.dish_code))
      AND lookup_key = 'inventory'
      AND LOWER(TRIM(status)) = 'active'
    ORDER BY version DESC NULLS LAST
    LIMIT 1
) w ON true
WHERE TRIM(d.dish_code) IS NOT NULL
  AND TRIM(d.dish_code) <> ''
  AND UPPER(TRIM(d.dish_code)) NOT LIKE 'D%'
ORDER BY UPPER(TRIM(d.dish_code)), d.dish_code
`;

const BASELINE_DATES_SQL = `
SELECT DISTINCT baseline_date
FROM public.kitchen_stock_processed_baselines
ORDER BY baseline_date DESC
`;

const BASELINE_LIST_SQL = `
SELECT
    b.id,
    b.dish_code,
    b.dish_name,
    b.baseline_date,
    b.qty,
    b.destination_unit,
    b.verified_by,
    b.status,
    b.remarks,
    b.created_at,
    b.created_by,
    dc.dish_cost,
    w.wire AS inventory_scoop_wire,
    w.scoop_factor AS inventory_factor
FROM public.kitchen_stock_processed_baselines b
LEFT JOIN public.dish_cost dc
    ON UPPER(TRIM(dc.dish_code)) = UPPER(TRIM(b.dish_code))
LEFT JOIN LATERAL (
    SELECT wire, scoop_factor
    FROM public.v_dishes_scoop_lookup_wires
    WHERE UPPER(TRIM(dish_code)) = UPPER(TRIM(b.dish_code))
      AND lookup_key = 'inventory'
      AND LOWER(TRIM(status)) = 'active'
    ORDER BY version DESC NULLS LAST
    LIMIT 1
) w ON true
WHERE b.baseline_date = $1::date
`;

let pagePool;
let ensured = false;

function getPool() {
    if (!pagePool) {
        const { createPgPool } = require('./pgPoolConfig');
        pagePool = createPgPool(Pool);
    }
    return pagePool;
}

async function ensureTable() {
    if (ensured) return;
    await getPool().query(ENSURE_SQL);
    ensured = true;
}

function parseQty(value) {
    const s = String(value ?? '').trim().replace(/,/g, '');
    if (!s) return null;
    const n = Number(s);
    return Number.isFinite(n) ? n : null;
}

function mapRow(row) {
    const qty = row.qty != null ? Number(row.qty) : null;
    const unit = row.destination_unit || 'gm';
    const qtyLabel =
        qty != null && Number.isFinite(qty) ? `${qty} ${unit}` : '';
    const d = row.baseline_date;
    const baseline_date =
        d instanceof Date ? d.toISOString().slice(0, 10) : String(d).slice(0, 10);
    const dishCost = row.dish_cost != null ? Number(row.dish_cost) : null;
    const lineValue =
        qty != null && dishCost != null && Number.isFinite(qty) && Number.isFinite(dishCost)
            ? Math.round(qty * dishCost * 100) / 100
            : null;
    return {
        id: row.id,
        dish_code: row.dish_code,
        dish_name: row.dish_name,
        baseline_date,
        qty: qtyLabel,
        qty_numeric: qty,
        destination_unit: unit,
        dish_cost: dishCost,
        stock_value: lineValue,
        inventory_scoop_wire: row.inventory_scoop_wire || '',
        inventory_factor: row.inventory_factor != null ? Number(row.inventory_factor) : null,
        verified_by: row.verified_by,
        status: row.status,
        remarks: row.remarks,
        created_at: row.created_at,
        created_by: row.created_by
    };
}

function normalizeBaselineStatus(raw) {
    const t = String(raw || '')
        .trim()
        .toUpperCase();
    if (t === 'ACTIVE' || t === 'RETIRED') return t;
    return null;
}

function registerKitchenStockProcessedBaselinesPageRoutes(app) {
    app.get('/api/kitchen-stock-processed-baselines-page/dates', async (req, res) => {
        try {
            await ensureTable();
            const { rows } = await getPool().query(BASELINE_DATES_SQL);
            res.json({
                dates: rows.map((r) =>
                    r.baseline_date instanceof Date
                        ? r.baseline_date.toISOString().slice(0, 10)
                        : String(r.baseline_date).slice(0, 10)
                )
            });
        } catch (err) {
            console.error('GET processed baselines dates error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.get('/api/kitchen-stock-processed-baselines-page/by-date', async (req, res) => {
        const dateStr = String(req.query.date || '').trim();
        if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
            return res.status(400).json({ error: 'date query parameter is required (YYYY-MM-DD)' });
        }
        const statusRaw = String(req.query.status || 'all').trim().toLowerCase();
        let sql = BASELINE_LIST_SQL;
        const params = [dateStr];
        if (statusRaw === 'active' || statusRaw === 'retired') {
            sql += ` AND LOWER(TRIM(b.status)) = $2`;
            params.push(statusRaw);
        }
        sql += ` ORDER BY UPPER(TRIM(b.dish_code)), b.dish_code`;

        try {
            await ensureTable();
            const { rows } = await getPool().query(sql, params);
            res.json({
                date: dateStr,
                status: statusRaw,
                count: rows.length,
                rows: rows.map(mapRow)
            });
        } catch (err) {
            console.error('GET processed baselines by-date error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.get('/api/kitchen-stock-processed-baselines-page/catalog', async (req, res) => {
        try {
            await ensureTable();
            const { rows } = await getPool().query(PROCESSED_DISHES_CATALOG_SQL);
            res.json({
                count: rows.length,
                rows: rows.map((r) => ({
                    dish_code: r.dish_code,
                    dish_name: r.dish_name,
                    destination_unit: r.destination_unit || 'gm',
                    dish_cost: r.dish_cost != null ? Number(r.dish_cost) : null,
                    inventory_scoop_wire: r.inventory_scoop_wire || '',
                    inventory_factor: r.inventory_factor != null ? Number(r.inventory_factor) : null
                }))
            });
        } catch (err) {
            console.error('GET processed baselines catalog error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.post('/api/kitchen-stock-processed-baselines-page/create-batch', async (req, res) => {
        const baselineDate = String(req.body?.baseline_date || '').trim();
        const verifiedBy = String(req.body?.verified_by || '').trim();
        const rowsIn = req.body?.rows;
        if (!/^\d{4}-\d{2}-\d{2}$/.test(baselineDate)) {
            return res.status(400).json({ error: 'baseline_date (YYYY-MM-DD) is required' });
        }
        if (!Array.isArray(rowsIn) || !rowsIn.length) {
            return res.status(400).json({ error: 'rows array is required' });
        }

        const pool = getPool();
        const created = [];
        const failed = [];

        try {
            await ensureTable();
            for (const item of rowsIn) {
                const dishCode = String(item.dish_code || '').trim();
                const dishName = String(item.dish_name || '').trim();
                const dest = String(item.destination_unit || 'gm').trim() || 'gm';
                const qty = parseQty(item.qty);
                if (!dishCode) {
                    failed.push({ dish_code: item.dish_code, error: 'dish_code required' });
                    continue;
                }
                if (qty == null) {
                    failed.push({ dish_code: dishCode, error: 'qty required' });
                    continue;
                }
                const name = dishName || dishCode;
                await pool.query(
                    `UPDATE public.kitchen_stock_processed_baselines
                     SET status = 'RETIRED'
                     WHERE TRIM(dish_code) = $1 AND LOWER(TRIM(status)) = 'active'`,
                    [dishCode]
                );
                const remark = `create-batch; qty=${qty} ${dest}; verified_by=${verifiedBy || '—'}`;
                try {
                    const ins = await pool.query(
                        `INSERT INTO public.kitchen_stock_processed_baselines
                         (dish_code, dish_name, baseline_date, qty, destination_unit,
                          verified_by, status, remarks, created_by)
                         VALUES ($1, $2, $3::date, $4, $5, $6, 'ACTIVE', $7, 'processed_baseline_create')
                         RETURNING id`,
                        [dishCode, name, baselineDate, qty, dest, verifiedBy || null, remark]
                    );
                    created.push({ dish_code: dishCode, id: ins.rows[0].id, qty, destination_unit: dest });
                } catch (insErr) {
                    failed.push({ dish_code: dishCode, error: insErr.message });
                }
            }
            res.json({ created, failed, createdCount: created.length, failedCount: failed.length });
        } catch (err) {
            console.error('POST processed baselines create-batch error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.post('/api/kitchen-stock-processed-baselines-page/force-update', async (req, res) => {
        const updates = req.body && req.body.updates;
        if (!Array.isArray(updates) || !updates.length) {
            return res.status(400).json({ error: 'updates array is required' });
        }
        const pool = getPool();
        const updated = [];
        const failed = [];

        try {
            await ensureTable();
            for (const item of updates) {
                const id = Number(item.id);
                const statusNext = normalizeBaselineStatus(item.status);
                const qty = parseQty(item.qty);
                if (!Number.isFinite(id) || id <= 0) {
                    failed.push({ id: item.id, error: 'invalid id' });
                    continue;
                }
                if (!statusNext) {
                    failed.push({ id, error: 'status must be ACTIVE or RETIRED' });
                    continue;
                }
                if (qty == null) {
                    failed.push({ id, error: 'invalid qty' });
                    continue;
                }
                const { rows: metaRows } = await pool.query(
                    `SELECT id, dish_code, destination_unit FROM public.kitchen_stock_processed_baselines WHERE id = $1`,
                    [id]
                );
                if (!metaRows.length) {
                    failed.push({ id, error: 'baseline not found' });
                    continue;
                }
                const dest = metaRows[0].destination_unit || 'gm';
                if (statusNext === 'RETIRED') {
                    await pool.query(
                        `UPDATE public.kitchen_stock_processed_baselines
                         SET status = 'RETIRED',
                             remarks = COALESCE(remarks, '') || ' | force-update retired',
                             last_updated_at = CURRENT_TIMESTAMP
                         WHERE id = $1`,
                        [id]
                    );
                } else {
                    await pool.query(
                        `UPDATE public.kitchen_stock_processed_baselines
                         SET qty = $2,
                             destination_unit = $3,
                             status = 'ACTIVE',
                             remarks = COALESCE(remarks, '') || ' | force-update qty=' || $2::text,
                             last_updated_at = CURRENT_TIMESTAMP
                         WHERE id = $1`,
                        [id, qty, dest]
                    );
                }
                const { rows: outRows } = await pool.query(
                    `SELECT id, dish_code, dish_name, baseline_date, qty, destination_unit,
                            verified_by, status, remarks, created_at, created_by
                     FROM public.kitchen_stock_processed_baselines WHERE id = $1`,
                    [id]
                );
                if (outRows.length) updated.push(mapRow(outRows[0]));
            }
            res.json({ updated, failed, updatedCount: updated.length, failedCount: failed.length });
        } catch (err) {
            console.error('POST processed baselines force-update error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });
}

module.exports = { registerKitchenStockProcessedBaselinesPageRoutes };