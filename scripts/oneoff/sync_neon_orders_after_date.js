#!/usr/bin/env node
'use strict';

/**
 * Copy Neon Inventory In (orders + order_items) after CUTOFF into local poc.
 * Match on vendor + dt + billno (do not copy ids). Then scoop_id bridge.
 *
 *   env -u PGHOST -u PGDATABASE -u PGUSER -u PGPASSWORD node scripts/oneoff/sync_neon_orders_after_date.js
 */

const path = require('path');
const fs = require('fs');
const dns = require('dns').promises;
const { Pool } = require('pg');

const CUTOFF = process.env.SYNC_ORDERS_AFTER || '2026-12-09';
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

async function main() {
    const neon = await neonPool();
    const local = localPool();
    const client = await local.connect();
    try {
        const ordersRes = await neon.query(
            `SELECT DISTINCT ON (
                TRIM(COALESCE(vendor, '')),
                dt,
                TRIM(COALESCE(billno, ''))
             )
                vendor, dt, billno, customer, billtotal, billcomments, created_at
             FROM orders
             WHERE dt > $1::date
               AND dt < DATE '2100-01-01'
             ORDER BY TRIM(COALESCE(vendor, '')), dt, TRIM(COALESCE(billno, '')), id DESC`,
            [CUTOFF]
        );
        const itemsRes = await neon.query(
            `SELECT
                TRIM(COALESCE(o.vendor, '')) AS vendor,
                o.dt,
                TRIM(COALESCE(o.billno, '')) AS billno,
                oi.itemname, oi.pgno, oi.scoopin, oi.qty, oi.rate, oi.itemtotal, oi.comments
             FROM orders o
             JOIN order_items oi ON oi.order_id = o.id
             WHERE o.dt > $1::date
               AND o.dt < DATE '2100-01-01'
             ORDER BY o.dt, o.id, oi.id`,
            [CUTOFF]
        );
        console.log('Neon after', CUTOFF, 'orders', ordersRes.rowCount, 'lines', itemsRes.rowCount);

        await client.query('BEGIN');
        await client.query(`
            CREATE TEMP TABLE neon_orders (
                vendor text,
                dt date,
                billno text,
                customer text,
                billtotal numeric(12,4),
                billcomments text,
                created_at timestamptz
            ) ON COMMIT DROP
        `);
        await client.query(`
            CREATE TEMP TABLE neon_order_items (
                vendor text,
                dt date,
                billno text,
                itemname text,
                pgno text,
                scoopin text,
                qty numeric,
                rate numeric(12,4),
                itemtotal numeric(12,4),
                comments text
            ) ON COMMIT DROP
        `);

        if (ordersRes.rows.length) {
            const oVals = [];
            const oParams = [];
            let n = 1;
            for (const r of ordersRes.rows) {
                oVals.push(`($${n++},$${n++},$${n++},$${n++},$${n++},$${n++},$${n++})`);
                oParams.push(
                    r.vendor, r.dt, r.billno, r.customer, r.billtotal, r.billcomments, r.created_at
                );
            }
            await client.query(
                `INSERT INTO neon_orders (vendor, dt, billno, customer, billtotal, billcomments, created_at)
                 VALUES ${oVals.join(',')}`,
                oParams
            );
        }
        if (itemsRes.rows.length) {
            const iVals = [];
            const iParams = [];
            let n = 1;
            for (const r of itemsRes.rows) {
                iVals.push(`($${n++},$${n++},$${n++},$${n++},$${n++},$${n++},$${n++},$${n++},$${n++},$${n++})`);
                iParams.push(
                    r.vendor, r.dt, r.billno, r.itemname, r.pgno, r.scoopin,
                    r.qty, r.rate, r.itemtotal, r.comments
                );
            }
            await client.query(
                `INSERT INTO neon_order_items
                    (vendor, dt, billno, itemname, pgno, scoopin, qty, rate, itemtotal, comments)
                 VALUES ${iVals.join(',')}`,
                iParams
            );
        }

        const skipped = await client.query(`
            SELECT n.dt::text AS dt, n.vendor, n.billno
            FROM neon_orders n
            WHERE EXISTS (
                SELECT 1 FROM orders o
                WHERE TRIM(COALESCE(o.vendor, '')) = TRIM(COALESCE(n.vendor, ''))
                  AND o.dt = n.dt
                  AND TRIM(COALESCE(o.billno, '')) = TRIM(COALESCE(n.billno, ''))
            )
            ORDER BY n.dt, n.vendor, n.billno
        `);

        const insOrders = await client.query(`
            INSERT INTO orders (vendor, dt, billno, customer, billtotal, billcomments, created_at)
            SELECT n.vendor, n.dt, n.billno, n.customer, n.billtotal, n.billcomments, n.created_at
            FROM neon_orders n
            WHERE NOT EXISTS (
                SELECT 1 FROM orders o
                WHERE TRIM(COALESCE(o.vendor, '')) = TRIM(COALESCE(n.vendor, ''))
                  AND o.dt = n.dt
                  AND TRIM(COALESCE(o.billno, '')) = TRIM(COALESCE(n.billno, ''))
            )
            RETURNING id, dt::text AS dt, vendor, billno
        `);

        const insItems = await client.query(`
            INSERT INTO order_items (order_id, itemname, pgno, scoopin, qty, rate, itemtotal, comments)
            SELECT o.id, n.itemname, n.pgno, n.scoopin, n.qty, n.rate, n.itemtotal, n.comments
            FROM neon_order_items n
            INNER JOIN orders o
              ON TRIM(COALESCE(o.vendor, '')) = TRIM(COALESCE(n.vendor, ''))
             AND o.dt = n.dt
             AND TRIM(COALESCE(o.billno, '')) = TRIM(COALESCE(n.billno, ''))
            INNER JOIN (
                SELECT id FROM orders WHERE id = ANY($1::bigint[])
            ) neu ON neu.id = o.id
            RETURNING id, order_id
        `, [insOrders.rows.map((r) => r.id)]);

        const bridged = await client.query(`
            UPDATE public.order_items oi
            SET scoop_id = x.scoop_id
            FROM (
                SELECT DISTINCT ON (oi2.id)
                    oi2.id,
                    rms.scoop_id
                FROM public.order_items oi2
                INNER JOIN public.raw_materials_in rmi ON TRIM(rmi.pg_no) = TRIM(oi2.pgno)
                INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
                LEFT JOIN public.raw_material_selected_scoop rss
                    ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
                WHERE oi2.id = ANY($1::bigint[])
                  AND LOWER(TRIM(rms.status)) = 'active'
                  AND LOWER(TRIM(
                        COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                        || '_' || LOWER(TRIM(rms.scoop_name))
                        || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
                      )) = LOWER(TRIM(oi2.scoopin))
                ORDER BY oi2.id, rms.version DESC, rms.scoop_id DESC
            ) x
            WHERE oi.id = x.id
              AND oi.scoop_id IS NULL
        `, [insItems.rows.map((r) => r.id)]);

        const fallback = await client.query(`
            UPDATE public.order_items oi
            SET scoop_id = x.scoop_id
            FROM (
                SELECT DISTINCT ON (oi2.id)
                    oi2.id,
                    rms.scoop_id
                FROM public.order_items oi2
                INNER JOIN public.raw_materials_in rmi ON TRIM(rmi.pg_no) = TRIM(oi2.pgno)
                INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
                WHERE oi2.id = ANY($1::bigint[])
                  AND oi2.scoop_id IS NULL
                  AND LOWER(TRIM(rms.status)) = 'active'
                  AND LOWER(TRIM(COALESCE(public.scoop_wire_core_key(oi2.itemname, oi2.scoopin), '')))
                      = LOWER(TRIM(COALESCE(rms.scoop_name, '')))
                ORDER BY oi2.id, rms.version DESC, rms.scoop_id DESC
            ) x
            WHERE oi.id = x.id
              AND oi.scoop_id IS NULL
        `, [insItems.rows.map((r) => r.id)]);

        const unmatched = await client.query(`
            SELECT o.dt::text AS dt, o.vendor, o.billno, oi.pgno, oi.itemname, oi.scoopin, oi.qty
            FROM order_items oi
            JOIN orders o ON o.id = oi.order_id
            WHERE oi.id = ANY($1::bigint[])
              AND oi.scoop_id IS NULL
            ORDER BY o.dt, o.billno, oi.pgno
        `, [insItems.rows.map((r) => r.id)]);

        await client.query('COMMIT');

        console.log('Skipped (already on local):', skipped.rowCount);
        for (const r of skipped.rows) {
            console.log('  skip', r.dt, r.vendor, r.billno);
        }
        console.log('Inserted orders:', insOrders.rowCount);
        for (const r of insOrders.rows) {
            console.log('  +', r.dt, r.vendor, r.billno, 'id', r.id);
        }
        console.log('Inserted lines:', insItems.rowCount);
        console.log('Scoop exact wire:', bridged.rowCount);
        console.log('Scoop core-key fallback:', fallback.rowCount);
        console.log('Unmatched scoop_id:', unmatched.rowCount);
        for (const r of unmatched.rows) {
            console.log('  ?', r.dt, r.billno, r.pgno, r.itemname, r.scoopin, r.qty);
        }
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
