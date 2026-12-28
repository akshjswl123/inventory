'use strict';

const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { withAppRoleEnsure } = require('./appRoleSql');

const ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '47_petpooja_expenses.sql'),
        'utf8'
    ),
    'petpooja_expenses'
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

async function ensurePetpoojaExpensesTable() {
    if (ensured) return;
    await getPool().query(ENSURE_SQL);
    ensured = true;
}

function mapRow(r) {
    const d = r.expense_date;
    const dateStr =
        d instanceof Date ? d.toISOString().slice(0, 10) : String(d).slice(0, 10);
    return {
        id: r.id,
        date: dateStr,
        reason: r.reason,
        amountInr: r.amount_inr != null ? Number(r.amount_inr) : null,
        explanation: r.explanation || '',
        employee: r.employee || '',
        paidFrom: r.paid_from || ''
    };
}

function parseBodyRow(row) {
    const dateRaw = row.date ?? row.expense_date ?? row.Date;
    const dateStr = String(dateRaw || '').trim();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
        const err = new Error('Invalid date (expected YYYY-MM-DD): ' + dateStr);
        err.statusCode = 400;
        throw err;
    }
    const reason = String(row.reason ?? row.Reason ?? '').trim();
    if (!reason) {
        const err = new Error('reason is required');
        err.statusCode = 400;
        throw err;
    }
    const amountRaw = row.amountInr ?? row.amount_inr ?? row['Amount (₹)'] ?? row.amount;
    const amount = Number(amountRaw);
    if (!Number.isFinite(amount)) {
        const err = new Error('Invalid amount for ' + dateStr + ' / ' + reason);
        err.statusCode = 400;
        throw err;
    }
    return {
        expense_date: dateStr,
        reason,
        amount_inr: Math.round(amount * 100) / 100,
        explanation: String(row.explanation ?? row.Explanation ?? '').trim(),
        employee: String(row.employee ?? row.Employee ?? '').trim(),
        paid_from: String(row.paidFrom ?? row.paid_from ?? row['Paid From'] ?? '').trim()
    };
}

const UPSERT_SQL = `
INSERT INTO public.petpooja_expenses (
    expense_date, reason, amount_inr, explanation, employee, paid_from
) VALUES ($1::date, $2, $3, $4, $5, $6)
ON CONFLICT (expense_date, reason, amount_inr, explanation)
DO UPDATE SET
    employee = EXCLUDED.employee,
    paid_from = EXCLUDED.paid_from,
    last_updated_at = CURRENT_TIMESTAMP
RETURNING (xmax = 0) AS inserted
`;

async function upsertPetpoojaExpenses(rows) {
    await ensurePetpoojaExpensesTable();
    const pool = getPool();
    const client = await pool.connect();
    let inserted = 0;
    let updated = 0;
    const failed = [];
    try {
        await client.query('BEGIN');
        for (let i = 0; i < rows.length; i++) {
            try {
                const p = parseBodyRow(rows[i]);
                const res = await client.query(UPSERT_SQL, [
                    p.expense_date,
                    p.reason,
                    p.amount_inr,
                    p.explanation,
                    p.employee,
                    p.paid_from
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

async function listPetpoojaExpenses(opts) {
    await ensurePetpoojaExpensesTable();
    opts = opts || {};
    const limit = Math.min(Math.max(Number(opts.limit) || 2000, 1), 10000);
    const pool = getPool();
    const params = [];
    let where = '';
    const start = String(opts.startDate || opts.start || '').trim();
    const end = String(opts.endDate || opts.end || '').trim();
    if (start && /^\d{4}-\d{2}-\d{2}$/.test(start)) {
        params.push(start);
        where += (where ? ' AND ' : ' WHERE ') + `expense_date >= $${params.length}::date`;
    }
    if (end && /^\d{4}-\d{2}-\d{2}$/.test(end)) {
        params.push(end);
        where += (where ? ' AND ' : ' WHERE ') + `expense_date <= $${params.length}::date`;
    }
    params.push(limit);
    const res = await pool.query(
        `SELECT id, expense_date, reason, amount_inr, explanation, employee, paid_from
         FROM public.petpooja_expenses
         ${where}
         ORDER BY expense_date DESC, reason ASC, id DESC
         LIMIT $${params.length}`,
        params
    );
    const countRes = await pool.query(
        `SELECT COUNT(*)::int AS total FROM public.petpooja_expenses${where}`,
        params.slice(0, -1)
    );
    return {
        rows: (res.rows || []).map(mapRow),
        total: countRes.rows[0]?.total ?? 0
    };
}

function registerPetpoojaExpensesPageRoutes(app) {
    app.get('/api/petpooja-expenses', async (req, res) => {
        try {
            const data = await listPetpoojaExpenses({
                startDate: req.query.startDate || req.query.start,
                endDate: req.query.endDate || req.query.end,
                limit: req.query.limit
            });
            res.json(data);
        } catch (err) {
            console.error('GET /api/petpooja-expenses error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.post('/api/petpooja-expenses/upsert', async (req, res) => {
        const rows = req.body && req.body.rows;
        if (!Array.isArray(rows) || rows.length === 0) {
            return res.status(400).json({ error: 'rows array is required' });
        }
        try {
            const result = await upsertPetpoojaExpenses(rows);
            res.json({
                parsed: rows.length,
                inserted: result.inserted,
                updated: result.updated,
                failed: result.failed
            });
        } catch (err) {
            console.error('POST /api/petpooja-expenses/upsert error:', err);
            res.status(500).json({ error: 'Import failed', detail: err.message });
        }
    });
}

module.exports = { registerPetpoojaExpensesPageRoutes, ensurePetpoojaExpensesTable };