'use strict';

const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { runQuery } = require('./dbqueries');
const { withAppRoleEnsure } = require('./appRoleSql');

const ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '46_saved_sql_analyses.sql'),
        'utf8'
    ),
    'saved_sql_analyses'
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

async function ensureSavedSqlAnalysesTable() {
    if (ensured) return;
    await getPool().query(ENSURE_SQL);
    ensured = true;
}

function mapRow(r) {
    return {
        id: r.id,
        analysisName: r.analysis_name,
        analysisDescription: r.analysis_description || '',
        sqlQuery: r.sql_query
    };
}

function parseRowBody(body) {
    const analysisName = String(body.analysisName ?? body.analysis_name ?? '').trim();
    const analysisDescription = String(
        body.analysisDescription ?? body.analysis_description ?? ''
    ).trim();
    const sqlQuery = String(body.sqlQuery ?? body.sql_query ?? '').trim();
    const rawId = body.id;
    const id =
        rawId != null && rawId !== '' && Number.isFinite(Number(rawId)) && Number(rawId) > 0
            ? Number(rawId)
            : null;
    return { id, analysisName, analysisDescription, sqlQuery };
}

async function listSavedSqlAnalyses() {
    await ensureSavedSqlAnalysesTable();
    const res = await getPool().query(
        `SELECT id, analysis_name, analysis_description, sql_query
         FROM public.saved_sql_analyses
         ORDER BY analysis_name ASC, id ASC`
    );
    return (res.rows || []).map(mapRow);
}

async function upsertSavedSqlAnalysis(row) {
    await ensureSavedSqlAnalysesTable();
    const pool = getPool();
    const { id, analysisName, analysisDescription, sqlQuery } = parseRowBody(row);
    if (!analysisName) {
        const err = new Error('analysisName is required');
        err.statusCode = 400;
        throw err;
    }
    if (!sqlQuery) {
        const err = new Error('sqlQuery is required');
        err.statusCode = 400;
        throw err;
    }

    if (id) {
        const updated = await pool.query(
            `UPDATE public.saved_sql_analyses
             SET analysis_name = $2,
                 analysis_description = $3,
                 sql_query = $4,
                 last_updated_at = CURRENT_TIMESTAMP
             WHERE id = $1
             RETURNING id, analysis_name, analysis_description, sql_query`,
            [id, analysisName, analysisDescription, sqlQuery]
        );
        if (updated.rowCount > 0) {
            return mapRow(updated.rows[0]);
        }
    }

    const inserted = await pool.query(
        `INSERT INTO public.saved_sql_analyses (analysis_name, analysis_description, sql_query)
         VALUES ($1, $2, $3)
         ON CONFLICT (analysis_name) DO UPDATE SET
             analysis_description = EXCLUDED.analysis_description,
             sql_query = EXCLUDED.sql_query,
             last_updated_at = CURRENT_TIMESTAMP
         RETURNING id, analysis_name, analysis_description, sql_query`,
        [analysisName, analysisDescription, sqlQuery]
    );
    return mapRow(inserted.rows[0]);
}

async function deleteSavedSqlAnalysis(id) {
    await ensureSavedSqlAnalysesTable();
    const pool = getPool();
    const numId = Number(id);
    if (!Number.isFinite(numId) || numId <= 0) {
        const err = new Error('Invalid id');
        err.statusCode = 400;
        throw err;
    }
    const res = await pool.query(
        'DELETE FROM public.saved_sql_analyses WHERE id = $1 RETURNING id',
        [numId]
    );
    if (!res.rowCount) {
        const err = new Error('Analysis not found');
        err.statusCode = 404;
        throw err;
    }
    return { id: numId };
}

async function runSavedSqlAnalysis(id) {
    await ensureSavedSqlAnalysesTable();
    const pool = getPool();
    const numId = Number(id);
    if (!Number.isFinite(numId) || numId <= 0) {
        const err = new Error('Invalid id');
        err.statusCode = 400;
        throw err;
    }
    const res = await pool.query(
        `SELECT id, analysis_name, analysis_description, sql_query
         FROM public.saved_sql_analyses WHERE id = $1`,
        [numId]
    );
    if (!res.rows.length) {
        const err = new Error('Analysis not found');
        err.statusCode = 404;
        throw err;
    }
    const row = res.rows[0];
    const result = await runQuery(row.sql_query);
    return {
        analysis: mapRow(row),
        ...result
    };
}

function registerSavedSqlAnalysesPageRoutes(app) {
    app.get('/api/saved-sql-analyses', async (req, res) => {
        try {
            const rows = await listSavedSqlAnalyses();
            res.json({ rows });
        } catch (err) {
            console.error('GET /api/saved-sql-analyses error:', err);
            res.status(500).json({ error: 'Database error', detail: err.message });
        }
    });

    app.post('/api/saved-sql-analyses/upsert', async (req, res) => {
        try {
            const body = req.body;
            const rowsIn = Array.isArray(body?.rows) ? body.rows : body ? [body] : [];
            if (!rowsIn.length) {
                return res.status(400).json({ error: 'At least one row required' });
            }
            const rows = [];
            for (const row of rowsIn) {
                rows.push(await upsertSavedSqlAnalysis(row));
            }
            res.json({ rows });
        } catch (err) {
            const status = err.statusCode || 500;
            if (status >= 500) console.error('POST /api/saved-sql-analyses/upsert error:', err);
            res.status(status).json({ error: err.message });
        }
    });

    app.delete('/api/saved-sql-analyses/:id', async (req, res) => {
        try {
            const result = await deleteSavedSqlAnalysis(req.params.id);
            res.json(result);
        } catch (err) {
            const status = err.statusCode || 500;
            if (status >= 500) console.error('DELETE /api/saved-sql-analyses error:', err);
            res.status(status).json({ error: err.message });
        }
    });

    app.post('/api/saved-sql-analyses/:id/run', async (req, res) => {
        try {
            const payload = await runSavedSqlAnalysis(req.params.id);
            res.json(payload);
        } catch (err) {
            const status = err.statusCode || 400;
            if (status >= 500) console.error('POST /api/saved-sql-analyses/:id/run error:', err);
            res.status(status).json({ error: err.message });
        }
    });
}

module.exports = {
    registerSavedSqlAnalysesPageRoutes,
    ensureSavedSqlAnalysesTable,
    listSavedSqlAnalyses
};