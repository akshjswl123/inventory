'use strict';

const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { withAppRoleEnsure } = require('./appRoleSql');

const ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '50_material_consumption_report.sql'),
        'utf8'
    ),
    'material_consumption_report'
);

let pagePool;
let ensured = false;

function getPool() {
    if (!pagePool) {
        const { createPgPool } = require('./pgPoolConfig');
        pagePool = createPgPool(Pool);
    }
    return pagePool;
}

async function ensureMaterialConsumptionTable() {
    if (ensured) return;
    await getPool().query(ENSURE_SQL);
    ensured = true;
}

function parseIsoDate(raw, label) {
    const s = String(raw || '').trim().slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) {
        const err = new Error(label + ' must be YYYY-MM-DD');
        err.statusCode = 400;
        throw err;
    }
    return s;
}

function num(v) {
    if (v == null || v === '') return null;
    const n = Number(v);
    return Number.isFinite(n) ? n : null;
}

function mapRow(r) {
    const start = r.startdate;
    const end = r.enddate;
    return {
        startDate: start instanceof Date ? start.toISOString().slice(0, 10) : String(start).slice(0, 10),
        endDate: end instanceof Date ? end.toISOString().slice(0, 10) : String(end).slice(0, 10),
        itemName: r.itemname || '',
        pgNo: r.pgno,
        destinationUnit: r.destination_unit || '',
        initialStock: num(r.initial_stock),
        purchases: num(r.purchases),
        finalStock: num(r.final_stock),
        consumedQty: num(r.consumed_qty),
        ratePerUnit: num(r.rate_per_unit),
        consumedValue: num(r.consumed_value)
    };
}

function totalsFromRows(rows) {
    const consumedValue = rows.reduce((s, r) => s + (Number(r.consumedValue) || 0), 0);
    const consumedQty = rows.reduce((s, r) => s + (Number(r.consumedQty) || 0), 0);
    const purchases = rows.reduce((s, r) => s + (Number(r.purchases) || 0), 0);
    return {
        rowCount: rows.length,
        consumedValue: Math.round(consumedValue * 100) / 100,
        consumedQtyNote: 'consumed qty is per destination unit; do not add gm+ml+piece',
        purchasesNote: 'purchase qty is converted to destination unit',
        sumConsumedQtyUnweighted: Math.round(consumedQty * 10000) / 10000,
        sumPurchasesUnweighted: Math.round(purchases * 10000) / 10000
    };
}

async function listMaterialConsumption(startDate, endDate) {
    await ensureMaterialConsumptionTable();
    const start = parseIsoDate(startDate, 'startDate');
    const end = parseIsoDate(endDate, 'endDate');
    const res = await getPool().query(
        `SELECT startdate, enddate, itemname, pgno, destination_unit,
                initial_stock, purchases, final_stock, consumed_qty,
                rate_per_unit, consumed_value
         FROM public.material_consumption_report
         WHERE startdate = $1::date AND enddate = $2::date
         ORDER BY consumed_value DESC NULLS LAST, pgno`,
        [start, end]
    );
    const rows = (res.rows || []).map(mapRow);
    return { startDate: start, endDate: end, rows, totals: totalsFromRows(rows) };
}

async function refreshMaterialConsumption(startDate, endDate) {
    await ensureMaterialConsumptionTable();
    const start = parseIsoDate(startDate, 'startDate');
    const end = parseIsoDate(endDate, 'endDate');
    if (end < start) {
        const err = new Error('endDate must be on or after startDate');
        err.statusCode = 400;
        throw err;
    }
    const res = await getPool().query(
        'SELECT * FROM public.refresh_material_consumption_report($1::date, $2::date)',
        [start, end]
    );
    const rows = (res.rows || []).map(mapRow);
    return { startDate: start, endDate: end, rows, totals: totalsFromRows(rows) };
}

function registerMaterialConsumptionPageRoutes(app) {
    app.get('/api/material-consumption', async (req, res) => {
        try {
            const data = await listMaterialConsumption(
                req.query.startDate || req.query.start,
                req.query.endDate || req.query.end
            );
            res.json(data);
        } catch (err) {
            const code = err.statusCode || 500;
            console.error('GET /api/material-consumption error:', err);
            res.status(code).json({
                error: code === 400 ? err.message : 'Database error',
                detail: err.message
            });
        }
    });

    app.post('/api/material-consumption/refresh', async (req, res) => {
        const body = req.body || {};
        try {
            const data = await refreshMaterialConsumption(
                body.startDate || body.start || req.query.startDate,
                body.endDate || body.end || req.query.endDate
            );
            res.json(data);
        } catch (err) {
            const code = err.statusCode || 500;
            console.error('POST /api/material-consumption/refresh error:', err);
            res.status(code).json({
                error: code === 400 ? err.message : 'Refresh failed',
                detail: err.message
            });
        }
    });
}

module.exports = {
    registerMaterialConsumptionPageRoutes,
    ensureMaterialConsumptionTable
};
