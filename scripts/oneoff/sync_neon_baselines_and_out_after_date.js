#!/usr/bin/env node
'use strict';

/**
 * Insert Neon store/kitchen baselines and inventory_out after CUTOFF into local.
 * Does not drop local 14 Dec baselines. OUT: keep every Neon header (same items
 * twice in one day is valid) — do not collapse on category+dt.
 *
 *   node scripts/oneoff/sync_neon_baselines_and_out_after_date.js
 */

const path = require('path');
const fs = require('fs');
const dns = require('dns').promises;
const { Pool } = require('pg');

const CUTOFF = process.env.SYNC_AFTER || '2026-12-14';
const ROOT = path.join(__dirname, '..', '..');

function loadDotEnv(envPath) {
    const env = {};
    if (!fs.existsSync(envPath)) return env;
    for (const line of fs.readFileSync(envPath, 'utf8').split('\n')) {
        const trimmed = line.trim();
        if (!trimmed || trimmed.startsWith('#')) continue;
        const eq = trimmed.indexOf('=');
        if (eq <= 0) continue;
        let val = trimmed.slice(eq + 1).trim();
        if (
            (val.startsWith('"') && val.endsWith('"')) ||
            (val.startsWith("'") && val.endsWith("'"))
        ) {
            val = val.slice(1, -1);
        }
        env[trimmed.slice(0, eq).trim()] = val;
    }
    return env;
}

async function neonPool() {
    const e = loadDotEnv(path.join(ROOT, '.env1'));
    const host = e.PGHOST;
    const resolver = new dns.Resolver();
    resolver.setServers(['1.1.1.1', '8.8.8.8']);
    const addrs = await resolver.resolve4(host);
    return new Pool({
        host: addrs[0],
        port: Number(e.PGPORT) || 5432,
        database: e.PGDATABASE,
        user: e.PGUSER,
        password: e.PGPASSWORD || e.MCP_READER_PASSWORD,
        ssl: { rejectUnauthorized: true, servername: host },
        statement_timeout: 120000
    });
}

function localPool() {
    return new Pool({
        host: process.env.LOCAL_PGHOST || '127.0.0.1',
        port: Number(process.env.LOCAL_PGPORT) || 5433,
        database: process.env.LOCAL_PGDATABASE || 'poc',
        user: process.env.LOCAL_PGUSER || 'poc',
        password: process.env.LOCAL_PGPASSWORD || 'poc_secret',
        statement_timeout: 120000
    });
}

async function insertRows(client, table, cols, rows) {
    if (!rows.length) return;
    const chunk = 50;
    for (let i = 0; i < rows.length; i += chunk) {
        const part = rows.slice(i, i + chunk);
        const params = [];
        const vals = part.map((r) => {
            const start = params.length;
            cols.forEach((c) => params.push(r[c]));
            return '(' + cols.map((_, j) => `$${start + j + 1}`).join(',') + ')';
        });
        await client.query(
            `INSERT INTO ${table} (${cols.join(',')}) VALUES ${vals.join(',')}`,
            params
        );
    }
}

async function main() {
    const neon = await neonPool();
    const local = localPool();
    const client = await local.connect();
    try {
        const storeN = await neon.query(
            `SELECT TRIM(pgno) AS pgno, baseline_date::text AS baseline_date, qty_gm, qty_ml, qty_piece,
                    qty_gm_calculated_at_time_of_override,
                    qty_ml_calculated_at_time_of_override,
                    qty_piece_calculated_at_time_of_override,
                    verified_by, status, remarks, created_at, created_by
             FROM stock_baselines
             WHERE baseline_date > $1::date
             ORDER BY baseline_date, pgno, id`,
            [CUTOFF]
        );
        const kitN = await neon.query(
            `SELECT TRIM(pgno) AS pgno, baseline_date::text AS baseline_date, qty_gm, qty_ml, qty_piece,
                    verified_by, status, remarks, created_at, created_by
             FROM kitchen_stock_baselines
             WHERE baseline_date > $1::date
             ORDER BY baseline_date, pgno, id`,
            [CUTOFF]
        );
        const outN = await neon.query(
            `SELECT id AS neon_id, category, dt::text AS dt, tm, issuedto, commontag, totalqty, created_at
             FROM inventory_out
             WHERE dt > $1::date
             ORDER BY dt, id`,
            [CUTOFF]
        );
        const outItemsN = await neon.query(
            `SELECT io.id AS neon_id, ioi.itemname, ioi.pgno, ioi.scoop_out, ioi.qty, ioi.comments
             FROM inventory_out io
             JOIN inventory_out_items ioi ON ioi.inventory_out_id = io.id
             WHERE io.dt > $1::date
             ORDER BY io.id, ioi.id`,
            [CUTOFF]
        );

        console.log(
            'Neon after', CUTOFF,
            'store', storeN.rowCount,
            'kitchen', kitN.rowCount,
            'out headers', outN.rowCount,
            'out lines', outItemsN.rowCount
        );

        await client.query('BEGIN');

        // Unique index: one ACTIVE per pgNo. Keep 14 Dec rows; retire them when 21 Dec is ACTIVE.
        await client.query(
            `UPDATE stock_baselines s
             SET status = 'RETIRED'
             FROM jsonb_to_recordset($1::jsonb) AS n(pgno text, status text, baseline_date date)
             WHERE TRIM(s.pgno) = TRIM(n.pgno)
               AND LOWER(TRIM(s.status)) = 'active'
               AND LOWER(TRIM(n.status)) = 'active'
               AND s.baseline_date < n.baseline_date`,
            [JSON.stringify(storeN.rows.map((r) => ({
                pgno: r.pgno, status: r.status, baseline_date: r.baseline_date
            })))]
        );
        await client.query(
            `UPDATE kitchen_stock_baselines k
             SET status = 'RETIRED'
             FROM jsonb_to_recordset($1::jsonb) AS n(pgno text, status text, baseline_date date)
             WHERE TRIM(k.pgno) = TRIM(n.pgno)
               AND LOWER(TRIM(k.status)) = 'active'
               AND LOWER(TRIM(n.status)) = 'active'
               AND k.baseline_date < n.baseline_date`,
            [JSON.stringify(kitN.rows.map((r) => ({
                pgno: r.pgno, status: r.status, baseline_date: r.baseline_date
            })))]
        );

        const storeIns = await client.query(
            `INSERT INTO stock_baselines (
                pgno, baseline_date, qty_gm, qty_ml, qty_piece,
                qty_gm_calculated_at_time_of_override,
                qty_ml_calculated_at_time_of_override,
                qty_piece_calculated_at_time_of_override,
                verified_by, status, remarks, created_at, created_by
             )
             SELECT n.pgno, n.baseline_date, n.qty_gm, n.qty_ml, n.qty_piece,
                    n.qty_gm_calc, n.qty_ml_calc, n.qty_piece_calc,
                    n.verified_by, n.status, n.remarks, n.created_at, n.created_by
             FROM jsonb_to_recordset($1::jsonb) AS n(
                pgno text, baseline_date date, qty_gm numeric, qty_ml numeric, qty_piece numeric,
                qty_gm_calc numeric, qty_ml_calc numeric, qty_piece_calc numeric,
                verified_by text, status text, remarks text, created_at timestamptz, created_by text
             )
             WHERE NOT EXISTS (
                SELECT 1 FROM stock_baselines s
                WHERE TRIM(s.pgno) = TRIM(n.pgno) AND s.baseline_date = n.baseline_date
             )
             RETURNING id, pgno, baseline_date::text AS d, status`,
            [JSON.stringify(storeN.rows.map((r) => ({
                pgno: r.pgno,
                baseline_date: r.baseline_date,
                qty_gm: r.qty_gm,
                qty_ml: r.qty_ml,
                qty_piece: r.qty_piece,
                qty_gm_calc: r.qty_gm_calculated_at_time_of_override,
                qty_ml_calc: r.qty_ml_calculated_at_time_of_override,
                qty_piece_calc: r.qty_piece_calculated_at_time_of_override,
                verified_by: r.verified_by,
                status: r.status,
                remarks: r.remarks,
                created_at: r.created_at,
                created_by: r.created_by
            })))]
        );

        const kitIns = await client.query(
            `INSERT INTO kitchen_stock_baselines (
                pgno, baseline_date, qty_gm, qty_ml, qty_piece,
                verified_by, status, remarks, created_at, created_by
             )
             SELECT n.pgno, n.baseline_date, n.qty_gm, n.qty_ml, n.qty_piece,
                    n.verified_by, n.status, n.remarks, n.created_at, n.created_by
             FROM jsonb_to_recordset($1::jsonb) AS n(
                pgno text, baseline_date date, qty_gm numeric, qty_ml numeric, qty_piece numeric,
                verified_by text, status text, remarks text, created_at timestamptz, created_by text
             )
             WHERE NOT EXISTS (
                SELECT 1 FROM kitchen_stock_baselines k
                WHERE TRIM(k.pgno) = TRIM(n.pgno) AND k.baseline_date = n.baseline_date
             )
             RETURNING id, pgno, baseline_date::text AS d, status`,
            [JSON.stringify(kitN.rows)]
        );

        await client.query(`
            CREATE TEMP TABLE neon_out (
                neon_id bigint PRIMARY KEY,
                category text,
                dt date,
                tm text,
                issuedto text,
                commontag text,
                totalqty numeric,
                created_at timestamptz
            ) ON COMMIT DROP
        `);
        await client.query(`
            CREATE TEMP TABLE neon_out_items (
                neon_id bigint,
                itemname text,
                pgno text,
                scoop_out text,
                qty numeric,
                comments text
            ) ON COMMIT DROP
        `);
        await insertRows(client, 'neon_out',
            ['neon_id', 'category', 'dt', 'tm', 'issuedto', 'commontag', 'totalqty', 'created_at'],
            outN.rows);
        await insertRows(client, 'neon_out_items',
            ['neon_id', 'itemname', 'pgno', 'scoop_out', 'qty', 'comments'],
            outItemsN.rows);

        // Skip only an exact already-copied header (incl. created_at). Same dt + items
        // with a different tm or created_at is a second issue and must insert.
        const outIns = await client.query(`
            INSERT INTO inventory_out (category, dt, tm, issuedto, commontag, totalqty, created_at)
            SELECT n.category, n.dt, n.tm, n.issuedto, n.commontag, n.totalqty, n.created_at
            FROM neon_out n
            WHERE NOT EXISTS (
                SELECT 1 FROM inventory_out o
                WHERE TRIM(COALESCE(o.category, '')) = TRIM(COALESCE(n.category, ''))
                  AND o.dt = n.dt
                  AND COALESCE(o.tm, '') = COALESCE(n.tm, '')
                  AND TRIM(COALESCE(o.issuedto, '')) = TRIM(COALESCE(n.issuedto, ''))
                  AND TRIM(COALESCE(o.commontag, '')) = TRIM(COALESCE(n.commontag, ''))
                  AND o.created_at IS NOT DISTINCT FROM n.created_at
            )
            RETURNING id, dt::text AS d, category, tm, issuedto, created_at
        `);

        const map = await client.query(`
            SELECT n.neon_id, o.id AS local_id
            FROM neon_out n
            JOIN inventory_out o
              ON TRIM(COALESCE(o.category, '')) = TRIM(COALESCE(n.category, ''))
             AND o.dt = n.dt
             AND COALESCE(o.tm, '') = COALESCE(n.tm, '')
             AND TRIM(COALESCE(o.issuedto, '')) = TRIM(COALESCE(n.issuedto, ''))
             AND TRIM(COALESCE(o.commontag, '')) = TRIM(COALESCE(n.commontag, ''))
             AND o.created_at IS NOT DISTINCT FROM n.created_at
            WHERE o.id = ANY($1::bigint[])
        `, [outIns.rows.map((r) => r.id)]);

        const neonToLocal = new Map(map.rows.map((r) => [String(r.neon_id), r.local_id]));
        const newOutIds = outIns.rows.map((r) => r.id);

        const itemRows = outItemsN.rows
            .map((r) => ({ ...r, local_id: neonToLocal.get(String(r.neon_id)) }))
            .filter((r) => r.local_id);
        if (itemRows.length) {
            const params = [];
            const vals = itemRows.map((r) => {
                const i = params.length;
                params.push(r.local_id, r.itemname, r.pgno, r.scoop_out, r.qty, r.comments);
                return `($${i + 1},$${i + 2},$${i + 3},$${i + 4},$${i + 5},$${i + 6})`;
            });
            await client.query(
                `INSERT INTO inventory_out_items
                    (inventory_out_id, itemname, pgno, scoop_out, qty, comments)
                 VALUES ${vals.join(',')}`,
                params
            );
        }

        const newItemIds = await client.query(
            `SELECT id FROM inventory_out_items WHERE inventory_out_id = ANY($1::bigint[])`,
            [newOutIds.length ? newOutIds : [0]]
        );

        const bridged = await client.query(`
            UPDATE public.inventory_out_items ioi
            SET scoop_id = x.scoop_id
            FROM (
                SELECT DISTINCT ON (ioi2.id) ioi2.id, rms.scoop_id
                FROM public.inventory_out_items ioi2
                INNER JOIN public.raw_materials_out rmo ON TRIM(rmo.pg_no) = TRIM(ioi2.pgno)
                INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmo.scoop_id
                LEFT JOIN public.raw_material_selected_scoop rss
                    ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmo.pg_no)
                WHERE ioi2.id = ANY($1::bigint[])
                  AND LOWER(TRIM(rms.status)) = 'active'
                  AND LOWER(TRIM(
                        COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                        || '_' || LOWER(TRIM(rms.scoop_name))
                        || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out')
                      )) = LOWER(TRIM(ioi2.scoop_out))
                ORDER BY ioi2.id, rms.version DESC, rms.scoop_id DESC
            ) x
            WHERE ioi.id = x.id AND ioi.scoop_id IS NULL
        `, [newItemIds.rows.map((r) => r.id)]);

        const unmatched = await client.query(`
            SELECT io.dt::text AS dt, io.category, io.tm, ioi.pgno, ioi.itemname, ioi.scoop_out, ioi.qty
            FROM inventory_out_items ioi
            JOIN inventory_out io ON io.id = ioi.inventory_out_id
            WHERE ioi.id = ANY($1::bigint[]) AND ioi.scoop_id IS NULL
            ORDER BY io.dt, io.id, ioi.pgno
        `, [newItemIds.rows.map((r) => r.id)]);

        await client.query('COMMIT');

        console.log('Store baselines inserted:', storeIns.rowCount,
            'dates', [...new Set(storeIns.rows.map((r) => r.d))].join(','));
        console.log('Kitchen baselines inserted:', kitIns.rowCount,
            'dates', [...new Set(kitIns.rows.map((r) => r.d))].join(','));
        console.log('OUT headers inserted:', outIns.rowCount, '(each Neon issue kept, including same-day repeats)');
        for (const r of outIns.rows) {
            console.log('  +', r.d, r.category, 'tm=' + (r.tm || ''), r.issuedto, 'id', r.id);
        }
        console.log('OUT lines inserted:', itemRows.length);
        console.log('OUT scoop exact wire:', bridged.rowCount);
        console.log('OUT unmatched scoop_id:', unmatched.rowCount);
        for (const r of unmatched.rows) {
            console.log('  ?', r.dt, r.category, r.pgno, r.itemname, r.scoop_out, r.qty);
        }

        const v = await local.query(`
            SELECT
              (SELECT count(*) FROM stock_baselines) AS store_n,
              (SELECT max(baseline_date)::text FROM stock_baselines) AS store_max,
              (SELECT count(*) FROM stock_baselines WHERE baseline_date = DATE '2026-12-14') AS store_14,
              (SELECT count(*) FROM stock_baselines WHERE baseline_date = DATE '2026-12-21') AS store_21,
              (SELECT count(*) FROM kitchen_stock_baselines) AS kit_n,
              (SELECT count(*) FROM kitchen_stock_baselines WHERE baseline_date = DATE '2026-12-14') AS kit_14,
              (SELECT count(*) FROM kitchen_stock_baselines WHERE baseline_date = DATE '2026-12-21') AS kit_21,
              (SELECT count(*) FROM inventory_out WHERE dt > DATE '2026-12-14') AS out_after,
              (SELECT count(*) FROM current_stock_by_pgno_v2) AS stock_v2
        `);
        console.log('Verify', v.rows[0]);
    } catch (e) {
        try { await client.query('ROLLBACK'); } catch (_) { /* ignore */ }
        throw e;
    } finally {
        client.release();
        await local.end();
        await neon.end();
    }
}

main().catch((e) => {
    console.error('FAILED —', e.message);
    process.exit(1);
});
