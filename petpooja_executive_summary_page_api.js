'use strict';

const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { withAppRoleEnsure } = require('./appRoleSql');

const ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '48_petpooja_executive_summary.sql'),
        'utf8'
    ),
    'petpooja_executive_summary'
);

const ALLOWED_SECTIONS = new Set([
    'Billing Source',
    'Billing Cancel',
    'Payment Mode',
    'Online Orders'
]);

let pagePool;
let ensured = false;

function getPool() {
    if (!pagePool) {
        const { createPgPool } = require('./pgPoolConfig');
        pagePool = createPgPool(Pool);
    }
    return pagePool;
}

async function ensurePetpoojaExecutiveSummaryTable() {
    if (ensured) return;
    await getPool().query(ENSURE_SQL);
    ensured = true;
}

function mapRow(r) {
    const ps = r.period_start;
    const pe = r.period_end;
    return {
        id: r.id,
        periodStart: ps instanceof Date ? ps.toISOString().slice(0, 10) : String(ps).slice(0, 10),
        periodEnd: pe instanceof Date ? pe.toISOString().slice(0, 10) : String(pe).slice(0, 10),
        section: r.section,
        column1: r.column1 || '',
        column2: r.column2 || '',
        column3: r.column3 || '',
        column4: r.column4 || '',
        column5: r.column5 || ''
    };
}

function parseBodyRow(row) {
    const periodStart = String(row.periodStart ?? row.period_start ?? '').trim();
    const periodEnd = String(row.periodEnd ?? row.period_end ?? '').trim();
    const section = String(row.section ?? '').trim();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(periodStart) || !/^\d{4}-\d{2}-\d{2}$/.test(periodEnd)) {
        const err = new Error('periodStart and periodEnd required (YYYY-MM-DD)');
        err.statusCode = 400;
        throw err;
    }
    if (!ALLOWED_SECTIONS.has(section)) {
        const err = new Error('Invalid section: ' + section);
        err.statusCode = 400;
        throw err;
    }
    return {
        period_start: periodStart,
        period_end: periodEnd,
        section,
        column1: String(row.column1 ?? '').trim(),
        column2: String(row.column2 ?? '').trim(),
        column3: String(row.column3 ?? '').trim(),
        column4: String(row.column4 ?? '').trim(),
        column5: String(row.column5 ?? '').trim()
    };
}

const UPSERT_SQL = `
INSERT INTO public.petpooja_executive_summary (
    period_start, period_end, section,
    column1, column2, column3, column4, column5
) VALUES ($1::date, $2::date, $3, $4, $5, $6, $7, $8)
ON CONFLICT (period_start, period_end, section, column1, column2, column3, column4, column5)
DO UPDATE SET last_updated_at = CURRENT_TIMESTAMP
RETURNING (xmax = 0) AS inserted
`;

async function upsertPetpoojaExecutiveSummary(rows) {
    await ensurePetpoojaExecutiveSummaryTable();
    const client = await getPool().connect();
    let inserted = 0;
    let updated = 0;
    const failed = [];
    try {
        await client.query('BEGIN');
        for (let i = 0; i < rows.length; i++) {
            try {
                const p = parseBodyRow(rows[i]);
                const res = await client.query(UPSERT_SQL, [
                    p.period_start,
                    p.period_end,
                    p.section,
                    p.column1,
                    p.column2,
                    p.column3,
                    p.column4,
                    p.column5
                ]);
                if (res.rows[0] && res.rows[0].inserted) inserted++;
                else updated++;
            } catch (e) {
                failed.push({ index: i, error: e.message, row: rows[i] });
            }
        }
        await client.query('COMMIT');
    } catch (e) {
        await client.query('ROLLBACK');
        throw e;
    } finally {
        client.release();
    }
    return { inserted, updated, failed };
}

async function listPetpoojaExecutiveSummary(opts) {
    await ensurePetpoojaExecutiveSummaryTable();
    opts = opts || {};
    const limit = Math.min(Math.max(Number(opts.limit) || 2000, 1), 10000);
    const pool = getPool();
    const params = [];
    let where = '';
    const ps = String(opts.periodStart || opts.period_start || '').trim();
    const pe = String(opts.periodEnd || opts.period_end || '').trim();
    const section = String(opts.section || '').trim();
    if (ps && /^\d{4}-\d{2}-\d{2}$/.test(ps)) {
        params.push(ps);
        where += (where ? ' AND ' : ' WHERE ') + `period_start = $${params.length}::date`;
    }
    if (pe && /^\d{4}-\d{2}-\d{2}$/.test(pe)) {
        params.push(pe);
        where += (where ? ' AND ' : ' WHERE ') + `period_end = $${params.length}::date`;
    }
    if (section) {
        params.push(section);
        where += (where ? ' AND ' : ' WHERE ') + `section = $${params.length}`;
    }
    params.push(limit);
    const res = await pool.query(
        `SELECT id, period_start, period_end, section,
                column1, column2, column3, column4, column5
         FROM public.petpooja_executive_summary
         ${where}
         ORDER BY period_start DESC, section ASC, id ASC
         LIMIT $${params.length}`,
        params
    );
    const countRes = await pool.query(
        `SELECT COUNT(*)::int AS total FROM public.petpooja_executive_summary${where}`,
        params.slice(0, -1)
    );
    return {
        rows: (res.rows || []).map(mapRow),
        total: countRes.rows[0]?.total ?? 0
    };
}

function registerPetpoojaExecutiveSummaryPageRoutes(app) {
    app.get('/api/petpooja-executive-summary', async (req, res) => {
        try {
            const data = await listPetpoojaExecutiveSummary({
                periodStart: req.query.periodStart,
                periodEnd: req.query.periodEnd,
                section: req.query.section,
                limit: req.query.limit
            });
            res.json(data);
        } catch (err) {
            console.error('GET /api/petpooja-executive-summary error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.post('/api/petpooja-executive-summary/upsert', async (req, res) => {
        const rows = req.body && req.body.rows;
        if (!Array.isArray(rows) || rows.length === 0) {
            return res.status(400).json({ error: 'rows array is required' });
        }
        try {
            const result = await upsertPetpoojaExecutiveSummary(rows);
            res.json({
                parsed: rows.length,
                periodStart: rows[0] && (rows[0].periodStart || rows[0].period_start),
                periodEnd: rows[0] && (rows[0].periodEnd || rows[0].period_end),
                inserted: result.inserted,
                updated: result.updated,
                failed: result.failed
            });
        } catch (err) {
            console.error('POST /api/petpooja-executive-summary/upsert error:', err);
            res.status(500).json({ error: 'Import failed', detail: err.message });
        }
    });
}

module.exports = {
    registerPetpoojaExecutiveSummaryPageRoutes,
    ensurePetpoojaExecutiveSummaryTable,
    ALLOWED_SECTIONS
};