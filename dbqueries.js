// dbqueries.js
'use strict';
const { Pool } = require('pg');
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const { buildDefaultScoopConfigRows } = require('./scoopUnitDefaultsBuilder');
const { sqlRmScoopInWire } = require('./rmScoopBillIn');
const { loadDishScoopConfigByDishCode, ensureDishScoopDefaults } = require('./dishScoop');
const { dbEnv, createPoolConfig, sslOptionsFromEnv } = require('./pgPoolConfig');
const { withAppRoleEnsure, applyAppRoles } = require('./appRoleSql');

function assertSafeDbName(name) {
    if (!name || !/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(name)) {
        throw new Error('Invalid database name');
    }
    return name;
}

function createPool() {
    return new Pool(createPoolConfig());
}

let pool = createPool();

function getDbInfo() {
    const cfg = dbEnv();
    const ssl = sslOptionsFromEnv();
    return {
        host: cfg.host,
        port: cfg.port,
        database: cfg.database,
        user: cfg.user,
        ssl: Boolean(ssl)
    };
}

/** SELECT 1 — for health checks / Neon connectivity */
async function checkDbConnection() {
    const res = await pool.query('SELECT current_database() AS db, current_user AS usr, 1 AS ok');
    const row = res.rows[0] || {};
    return {
        ok: true,
        database: row.db,
        user: row.usr,
        ...getDbInfo()
    };
}

function pgClientEnv(database) {
    const cfg = dbEnv();
    const env = {
        ...process.env,
        PGHOST: cfg.host,
        PGPORT: String(cfg.port),
        PGUSER: cfg.user,
        PGPASSWORD: cfg.password,
        PGDATABASE: database || cfg.maintenanceDatabase
    };
    // libpq rejects PGSSLMODE="" (compose often sets the var empty for local Docker).
    if (!String(env.PGSSLMODE || '').trim()) delete env.PGSSLMODE;
    if (!String(env.PGSSL || '').trim()) delete env.PGSSL;
    return env;
}

function runPgCmd(cmd, args) {
    return new Promise((resolve, reject) => {
        const child = spawn(cmd, args, { env: pgClientEnv() });
        let stdout = '';
        let stderr = '';
        child.stdout.on('data', chunk => { stdout += chunk.toString(); });
        child.stderr.on('data', chunk => { stderr += chunk.toString(); });
        child.on('error', err => {
            reject(new Error(`${cmd} failed to start: ${err.message}`));
        });
        child.on('close', code => {
            if (code !== 0) {
                reject(new Error(
                    `${cmd} ${args.join(' ')} failed (exit ${code}): ${(stderr || stdout).trim() || 'no output'}`
                ));
                return;
            }
            resolve({ stdout, stderr });
        });
    });
}

function sniffDumpKind(filePath) {
    const fd = fs.openSync(filePath, 'r');
    const buf = Buffer.alloc(5);
    try {
        fs.readSync(fd, buf, 0, 5, 0);
    } finally {
        fs.closeSync(fd);
    }
    if (buf.toString('utf8') === 'PGDMP') return 'custom';
    return 'plain';
}

function sanitizePlainDump(sql) {
    return sql.split(/\r?\n/).filter(line => {
        const t = line.trim();
        if (/^CREATE\s+DATABASE\b/i.test(t)) return false;
        if (/^DROP\s+DATABASE\b/i.test(t)) return false;
        if (/^\\c(onnect)?\b/i.test(t)) return false;
        return true;
    }).join('\n');
}

function formatBackupTimestamp() {
    const now = new Date();
    const p = (n) => String(n).padStart(2, '0');
    return `${now.getFullYear()}${p(now.getMonth() + 1)}${p(now.getDate())}_` +
        `${p(now.getHours())}${p(now.getMinutes())}${p(now.getSeconds())}`;
}

function pgQuoteIdent(name) {
    assertSafeDbName(name);
    return `"${name.replace(/"/g, '""')}"`;
}

async function databaseExists(dbName) {
    assertSafeDbName(dbName);
    const maintenance = dbEnv().maintenanceDatabase;
    const { stdout } = await runPgCmd('psql', [
        '-d', maintenance,
        '-tAc',
        `SELECT 1 FROM pg_database WHERE datname = '${dbName}'`
    ]);
    return stdout.trim() === '1';
}

/** If the app database exists, rename it to {dbName}_backup_YYYYMMDD_HHMMSS (unique). */
async function renameExistingDatabaseToBackup(dbName) {
    const maintenance = dbEnv().maintenanceDatabase;
    if (!(await databaseExists(dbName))) {
        return null;
    }

    const ts = formatBackupTimestamp();
    let backupName = assertSafeDbName(`${dbName}_backup_${ts}`);
    let suffix = 0;
    while (await databaseExists(backupName)) {
        suffix += 1;
        backupName = assertSafeDbName(`${dbName}_backup_${ts}_${suffix}`);
    }

    await runPgCmd('psql', [
        '--set', 'ON_ERROR_STOP=1',
        '-d', maintenance,
        '-c',
        'SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = ' +
        `'${dbName}' AND pid <> pg_backend_pid();`
    ]);

    await runPgCmd('psql', [
        '--set', 'ON_ERROR_STOP=1',
        '-d', maintenance,
        '-c',
        `ALTER DATABASE ${pgQuoteIdent(dbName)} RENAME TO ${pgQuoteIdent(backupName)};`
    ]);

    return backupName;
}

async function recreateDatabaseFromDump(dumpFilePath) {
    const cfg = dbEnv();
    const dbName = assertSafeDbName(cfg.database);
    const owner = assertSafeDbName(cfg.user);
    assertSafeDbName(cfg.maintenanceDatabase);
    const kind = sniffDumpKind(dumpFilePath);

    let restorePath = dumpFilePath;
    let sanitizedPath = null;
    if (kind === 'plain') {
        const original = fs.readFileSync(dumpFilePath, 'utf8');
        const sanitized = sanitizePlainDump(original);
        sanitizedPath = path.join(os.tmpdir(), `poc-restore-sanitized-${Date.now()}.sql`);
        fs.writeFileSync(sanitizedPath, sanitized, 'utf8');
        restorePath = sanitizedPath;
    }

    try {
        try {
            await pool.end();
        } catch (e) {
            // Pool may already be idle or ending.
        }

        const previousDatabaseBackup = await renameExistingDatabaseToBackup(dbName);
        await runPgCmd('createdb', ['-O', owner, dbName]);

        if (kind === 'custom') {
            await runPgCmd('pg_restore', [
                '--no-owner',
                '--no-acl',
                '--exit-on-error',
                '-d', dbName,
                restorePath
            ]);
        } else {
            await runPgCmd('psql', [
                '--set', 'ON_ERROR_STOP=1',
                '-d', dbName,
                '-f', restorePath
            ]);
        }

        pool = createPool();
        await waitForDb(15, 500);
        return {
            database: dbName,
            host: cfg.host,
            port: cfg.port,
            format: kind,
            previousDatabaseBackup
        };
    } catch (err) {
        pool = createPool();
        throw err;
    } finally {
        if (sanitizedPath) {
            try { fs.unlinkSync(sanitizedPath); } catch (e) { /* ignore */ }
        }
    }
}

const SQL_LOG = path.join(__dirname, 'successquery.sql');
if (!fs.existsSync(SQL_LOG)) {
    fs.writeFileSync(SQL_LOG, '-- Successful INSERT log - auto-created at server start\n');
}

function orderDateToIso(dtValue) {
    if (dtValue == null) return '';
    if (dtValue instanceof Date) return dtValue.toISOString().slice(0, 10);
    return String(dtValue).slice(0, 10);
}

async function saveOrder(orderData) {
    const client = await pool.connect();
    try {
        await client.query('BEGIN');

        const names = orderData.items.map(i => i.itemname);
        const pgnos = orderData.items.map(i => i.pgNo ?? i.pgno ?? null);
        const scoops = orderData.items.map(i => i.scoopIn);
        const qtys = orderData.items.map(i => i.qty);
        const rates = orderData.items.map(i => i.rate);
        const totals = orderData.items.map(i => i.itemTotal);
        const comments = orderData.items.map(i => i.comments);

        const existing = await client.query(
            `SELECT id FROM orders
             WHERE TRIM(COALESCE(vendor, '')) = TRIM(COALESCE($1, ''))
               AND dt = $2::date
               AND TRIM(COALESCE(billno, '')) = TRIM(COALESCE($3, ''))
             ORDER BY id DESC
             LIMIT 1`,
            [orderData.vendor, orderData.dt, orderData.billNo]
        );

        let orderId;
        let created = false;
        if (existing.rows.length) {
            orderId = existing.rows[0].id;
            await client.query(
                `UPDATE orders SET vendor = $1, billtotal = $2 WHERE id = $3`,
                [orderData.vendor, orderData.billTotal, orderId]
            );
            await client.query('DELETE FROM order_items WHERE order_id = $1', [orderId]);
        } else {
            const ins = await client.query(
                `INSERT INTO orders (vendor, dt, billno, billtotal)
                 VALUES ($1, $2::date, $3, $4)
                 RETURNING id`,
                [orderData.vendor, orderData.dt, orderData.billNo, orderData.billTotal]
            );
            orderId = ins.rows[0].id;
            created = true;
        }

        if (names.length) {
            await client.query(
                `INSERT INTO order_items (order_id, itemname, pgno, scoopin, qty, rate, itemtotal, comments)
                 SELECT $1,
                        unnest($2::text[]),
                        unnest($3::text[]),
                        unnest($4::text[]),
                        unnest($5::numeric[]),
                        unnest($6::numeric[]),
                        unnest($7::numeric[]),
                        unnest($8::text[])`,
                [orderId, names, pgnos, scoops, qtys, rates, totals, comments]
            );
            await client.query(
                `UPDATE public.order_items oi
                 SET scoop_id = x.scoop_id
                 FROM (
                    SELECT DISTINCT ON (oi2.id) oi2.id, rms.scoop_id
                    FROM public.order_items oi2
                    INNER JOIN public.raw_materials_in rmi ON TRIM(rmi.pg_no) = TRIM(oi2.pgno)
                    INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmi.scoop_id
                    LEFT JOIN public.raw_material_selected_scoop rss
                        ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmi.pg_no)
                    WHERE oi2.order_id = $1
                      AND LOWER(TRIM(rms.status)) = 'active'
                      AND LOWER(TRIM(
                            COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                            || '_' || LOWER(TRIM(rms.scoop_name))
                            || COALESCE(NULLIF(LOWER(TRIM(rmi.suffix)), ''), '_in')
                          )) = LOWER(TRIM(oi2.scoopin))
                    ORDER BY oi2.id, rms.version DESC, rms.scoop_id DESC
                 ) x
                 WHERE oi.id = x.id`,
                [orderId]
            );
        }

        let removedDuplicates = 0;
        const consolidateIds = orderData.consolidateOrderIds;
        if (Array.isArray(consolidateIds) && consolidateIds.length) {
            const rem = await client.query(
                `DELETE FROM orders WHERE id = ANY($1::bigint[]) AND id <> $2 RETURNING id`,
                [consolidateIds, orderId]
            );
            removedDuplicates = rem.rowCount || 0;
        }

        const costRes = await upsertRawMaterialsCostForOrder(client, orderId);
        fs.appendFileSync(SQL_LOG, `-- Logged Order for ${orderData.billNo}\n`);

        await client.query('COMMIT');
        return {
            id: orderId,
            created,
            updated: !created,
            removedDuplicates,
            rawMaterialsCostCount: costRes.rowCount || 0,
            rawMaterialsCostSkippedCount: costRes.skippedCount || 0
        };
    } catch (e) {
        await client.query('ROLLBACK');
        throw e;
    } finally {
        client.release();
    }
}

async function loadOrderByBillNo(billNo, dt) {
    const bn = String(billNo || '').trim();
    if (!bn) {
        throw new Error('billNo is required');
    }

    const dtTrim = dt != null && String(dt).trim() !== '' ? String(dt).trim() : null;

    const ordersRes = await pool.query(
        `SELECT id, vendor, dt, billno
         FROM orders
         WHERE TRIM(billno) = TRIM($1)
           AND ($2::date IS NULL OR dt = $2::date)
         ORDER BY dt DESC NULLS LAST, id DESC`,
        [bn, dtTrim]
    );

    if (!ordersRes.rows.length) {
        return null;
    }

    const matchCount = ordersRes.rows.length;
    const sourceOrderIds = ordersRes.rows.map(r => r.id);

    const itemsRes = await pool.query(
        `SELECT oi.itemname, oi.pgno, oi.scoopin, oi.qty, oi.rate, oi.itemtotal, oi.comments
         FROM order_items oi
         INNER JOIN orders o ON o.id = oi.order_id
         WHERE TRIM(o.billno) = TRIM($1)
           AND ($2::date IS NULL OR o.dt = $2::date)
         ORDER BY o.dt DESC NULLS LAST, o.id, oi.id`,
        [bn, dtTrim]
    );

    const vendorSet = new Set();
    ordersRes.rows.forEach(r => {
        const v = r.vendor != null ? String(r.vendor).trim() : '';
        if (v) vendorSet.add(v);
    });

    let vendor;
    if (vendorSet.size === 1) {
        vendor = [...vendorSet][0];
    } else if (vendorSet.size === 0) {
        vendor = '';
    } else {
        vendor = 'ALL';
    }

    const header = ordersRes.rows[0];

    return {
        matchCount,
        mergedOrders: matchCount > 1,
        filteredByDate: Boolean(dtTrim),
        sourceOrderIds,
        order: {
            vendor,
            dt: orderDateToIso(header.dt),
            billNo: header.billno,
            items: itemsRes.rows.map(r => ({
                itemname: r.itemname,
                pgNo: r.pgno,
                scoopIn: r.scoopin,
                qty: r.qty,
                rate: r.rate,
                itemTotal: r.itemtotal,
                comments: r.comments
            }))
        }
    };
}

async function listOrdersByDate(dt, vendor) {
    const dtTrim = dt != null && String(dt).trim() !== '' ? String(dt).trim() : null;
    if (!dtTrim) {
        throw new Error('dt is required');
    }
    const vendorTrim =
        vendor != null && String(vendor).trim() !== '' ? String(vendor).trim() : null;

    const res = await pool.query(
        `
        SELECT
            o.id,
            o.vendor,
            o.dt,
            o.billno,
            o.billtotal,
            o.billcomments,
            o.created_at,
            COUNT(oi.id)::int AS line_count
        FROM public.orders o
        LEFT JOIN public.order_items oi ON oi.order_id = o.id
        WHERE o.dt = $1::date
          AND (
              $2::text IS NULL
              OR TRIM(o.vendor) ILIKE TRIM($2)
          )
        GROUP BY o.id
        ORDER BY o.id DESC
        `,
        [dtTrim, vendorTrim]
    );

    return res.rows.map((r) => ({
        id: r.id,
        vendor: r.vendor,
        dt: orderDateToIso(r.dt),
        billNo: r.billno,
        billTotal: r.billtotal != null ? Number(r.billtotal) : null,
        billComments: r.billcomments,
        lineCount: r.line_count,
        createdAt: r.created_at
    }));
}

/**
 * Compute raw_materials_cost rows for one order (same logic as insert).
 * Optional $2: text[] of pgNo keys (uppercase); NULL = all pgNos on the bill.
 */
const RAW_MATERIALS_COST_FOR_ORDER_COMPUTE_SQL = `
WITH purchases AS (
    SELECT
        TRIM(oi.itemname) AS itemname,
        TRIM(oi.pgno) AS pgno,
        TRIM(oi.scoopin) AS scoopin,
        TRIM(o.billno) AS billno,
        oi.qty::numeric AS qty,
        oi.itemtotal::numeric AS itemtotal,
        o.dt AS purchase_dt,
        oi.created_at AS line_ts,
        oi.id AS line_id
    FROM public.order_items oi
    INNER JOIN public.orders o ON o.id = oi.order_id
    WHERE o.id = $1
      AND oi.pgno IS NOT NULL AND TRIM(oi.pgno) <> ''
      AND oi.itemname IS NOT NULL AND TRIM(oi.itemname) <> ''
      AND oi.qty IS NOT NULL AND oi.qty > 0
      AND oi.itemtotal IS NOT NULL
      AND oi.scoopin IS NOT NULL AND TRIM(oi.scoopin) <> ''
),
bill_pg AS (
    SELECT pgno, billno
    FROM purchases
    GROUP BY pgno, billno
),
name_agg AS (
    SELECT pgno, ARRAY_AGG(DISTINCT itemname ORDER BY itemname) AS item_names
    FROM purchases
    GROUP BY pgno
),
lines AS (
    SELECT
        p.pgno,
        p.itemname AS purchase_itemname,
        p.qty,
        p.itemtotal,
        p.purchase_dt,
        p.line_ts,
        p.line_id,
        LOWER(TRIM(rdu.destination_unit)) AS destination_unit,
        rms.factor,
        rms.qty_in_grams,
        rms.qty_in_ml,
        rms.qty_in_piece
    FROM purchases p
    LEFT JOIN public.raw_material_selected_scoop rss
        ON TRIM(rss.pg_no_or_dishcode) = p.pgno
    INNER JOIN public.raw_materials_in rmi
        ON TRIM(rmi.pg_no) = p.pgno
    INNER JOIN public.raw_materials_scoop rms
        ON rms.scoop_id = rmi.scoop_id
       AND LOWER(TRIM(rms.status)) = 'active'
       AND ${sqlRmScoopInWire('rms', 'rmi', 'rss')} = LOWER(TRIM(p.scoopin))
    INNER JOIN public.raw_materials_destination_unit rdu
        ON TRIM(rdu.pg_no) = p.pgno
       AND rdu.destination_unit IS NOT NULL
       AND TRIM(rdu.destination_unit) <> ''
),
with_units AS (
    SELECT
        l.*,
        CASE l.destination_unit
            WHEN 'gm' THEN COALESCE(l.qty_in_grams, l.factor, 1::numeric)
            WHEN 'ml' THEN COALESCE(l.qty_in_ml, l.factor, 1::numeric)
            WHEN 'piece' THEN COALESCE(l.qty_in_piece, l.factor, 1::numeric)
            ELSE NULL
        END AS units_per_scoop
    FROM lines l
    WHERE l.destination_unit IN ('gm', 'ml', 'piece')
),
priced AS (
    SELECT
        w.*,
        (w.qty * w.units_per_scoop) AS base_qty
    FROM with_units w
    WHERE w.units_per_scoop IS NOT NULL AND w.units_per_scoop > 0
      AND w.qty IS NOT NULL AND w.qty > 0
),
latest_gm AS (
    SELECT DISTINCT ON (pgno)
        pgno,
        purchase_dt,
        ROUND((itemtotal / NULLIF(base_qty, 0))::numeric, 4) AS ratepergram
    FROM priced
    WHERE destination_unit = 'gm'
    ORDER BY pgno, purchase_dt DESC NULLS LAST, line_ts DESC NULLS LAST, line_id DESC
),
latest_ml AS (
    SELECT DISTINCT ON (pgno)
        pgno,
        purchase_dt,
        ROUND((itemtotal / NULLIF(base_qty, 0))::numeric, 4) AS rateperml
    FROM priced
    WHERE destination_unit = 'ml'
    ORDER BY pgno, purchase_dt DESC NULLS LAST, line_ts DESC NULLS LAST, line_id DESC
),
latest_piece AS (
    SELECT DISTINCT ON (pgno)
        pgno,
        purchase_dt,
        ROUND((itemtotal / NULLIF(base_qty, 0))::numeric, 4) AS rateperpiece
    FROM priced
    WHERE destination_unit = 'piece'
    ORDER BY pgno, purchase_dt DESC NULLS LAST, line_ts DESC NULLS LAST, line_id DESC
)
SELECT
    bp.pgno AS "pgNo",
    n.item_names,
    g.ratepergram,
    m.rateperml,
    p.rateperpiece,
    bp.billno AS based_on_billno,
    CASE
        WHEN g.pgno IS NULL AND m.pgno IS NULL AND p.pgno IS NULL THEN 'No purchase lines'
        ELSE TRIM(BOTH '; ' FROM CONCAT_WS(
            '; ',
            CASE WHEN g.ratepergram IS NOT NULL
                THEN 'ratepergram from latest gm-dest purchase on ' || g.purchase_dt::text
            END,
            CASE WHEN m.rateperml IS NOT NULL
                THEN 'rateperml from latest ml purchase on ' || m.purchase_dt::text
            END,
            CASE WHEN p.rateperpiece IS NOT NULL
                THEN 'rateperpiece from latest piece purchase on ' || p.purchase_dt::text
            END
        ))
    END AS comments
FROM bill_pg bp
INNER JOIN name_agg n ON n.pgno = bp.pgno
LEFT JOIN latest_gm g ON g.pgno = bp.pgno
LEFT JOIN latest_ml m ON m.pgno = bp.pgno
LEFT JOIN latest_piece p ON p.pgno = bp.pgno
WHERE ($2::text[] IS NULL OR UPPER(TRIM(bp.pgno)) = ANY($2::text[]))
`;

const INSERT_RAW_MATERIALS_COST_FOR_ORDER_SQL = `
INSERT INTO public.raw_materials_cost (
    "pgNo",
    item_names,
    ratepergram,
    rateperml,
    rateperpiece,
    based_on_billno,
    comments,
    version
)
${RAW_MATERIALS_COST_FOR_ORDER_COMPUTE_SQL.replace(
    /END AS comments\nFROM bill_pg bp/,
    `END AS comments,
    (
        SELECT iv.version
        FROM public.item_versions iv
        WHERE iv.item_type = 'raw_materials_cost'
          AND iv.item_code = UPPER(TRIM(bp.pgno))
        LIMIT 1
    ) AS version
FROM bill_pg bp`
)}
`;

const LATEST_RAW_MATERIALS_COST_FOR_PGNOS_SQL = `
    SELECT DISTINCT ON (UPPER(TRIM(r."pgNo")))
        UPPER(TRIM(r."pgNo")) AS pgno_key,
        r.ratepergram,
        r.rateperml,
        r.rateperpiece
    FROM public.raw_materials_cost r
    WHERE UPPER(TRIM(r."pgNo")) = ANY($1::text[])
      AND r.version = COALESCE(
          (
              SELECT iv.version
              FROM public.item_versions iv
              WHERE iv.item_type = 'raw_materials_cost'
                AND iv.item_code = UPPER(TRIM(r."pgNo"))
              LIMIT 1
          ),
          1
      )
    ORDER BY UPPER(TRIM(r."pgNo")), r.last_updated_at DESC NULLS LAST, r.id DESC
`;

function rawMaterialRatesDiffer(candidate, existing) {
    const fields = ['ratepergram', 'rateperml', 'rateperpiece'];
    for (const field of fields) {
        const a = candidate[field] == null || candidate[field] === ''
            ? null
            : Number(candidate[field]);
        const b = existing && existing[field] != null && existing[field] !== ''
            ? Number(existing[field])
            : null;
        if (a == null && b == null) continue;
        if (a == null || b == null) return true;
        if (Math.abs(a - b) > 0.0001) return true;
    }
    return false;
}

/**
 * Insert raw_materials_cost only for pgNos whose computed rates differ from current version.
 */
async function upsertRawMaterialsCostForOrder(client, orderId) {
    const candRes = await client.query(
        `SELECT * FROM (${RAW_MATERIALS_COST_FOR_ORDER_COMPUTE_SQL}) calc`,
        [orderId, null]
    );
    const candidates = candRes.rows || [];
    if (!candidates.length) {
        return { rowCount: 0, skippedCount: 0, changedPgNos: [] };
    }

    const pgKeys = candidates.map((row) => String(row.pgNo || '').trim().toUpperCase()).filter(Boolean);
    const latestRes = await client.query(LATEST_RAW_MATERIALS_COST_FOR_PGNOS_SQL, [pgKeys]);
    const latestByPg = new Map(latestRes.rows.map((row) => [row.pgno_key, row]));

    const changedPgNos = [];
    for (const row of candidates) {
        const key = String(row.pgNo || '').trim().toUpperCase();
        if (!key) continue;
        const prev = latestByPg.get(key);
        if (!prev || rawMaterialRatesDiffer(row, prev)) {
            changedPgNos.push(key);
        }
    }

    if (!changedPgNos.length) {
        return { rowCount: 0, skippedCount: candidates.length, changedPgNos: [] };
    }

    for (const pgno of changedPgNos) {
        await client.query(
            'SELECT public.bump_item_version($1, $2)',
            [pgno, 'raw_materials_cost']
        );
    }

    const insertRes = await client.query(INSERT_RAW_MATERIALS_COST_FOR_ORDER_SQL, [
        orderId,
        changedPgNos
    ]);
    return {
        rowCount: insertRes.rowCount || 0,
        skippedCount: candidates.length - changedPgNos.length,
        changedPgNos
    };
}

async function listInventoryOutByDate(dt, category) {
    const dtTrim = dt != null && String(dt).trim() !== '' ? String(dt).trim() : null;
    if (!dtTrim) {
        throw new Error('dt is required');
    }
    const catTrim =
        category != null && String(category).trim() !== '' ? String(category).trim() : null;

    const res = await pool.query(
        `
        SELECT
            io.id,
            io.category,
            io.dt,
            io.tm,
            io.totalqty,
            io.commontag,
            io.created_at,
            COUNT(ioi.id)::int AS line_count
        FROM public.inventory_out io
        LEFT JOIN public.inventory_out_items ioi ON ioi.inventory_out_id = io.id
        WHERE io.dt = $1::date
          AND (
              $2::text IS NULL
              OR TRIM(io.category) ILIKE TRIM($2)
          )
        GROUP BY io.id
        ORDER BY io.id DESC
        `,
        [dtTrim, catTrim]
    );

    return res.rows.map((r) => ({
        id: r.id,
        category: r.category,
        dt: orderDateToIso(r.dt),
        tm: r.tm,
        totalQty: r.totalqty != null ? Number(r.totalqty) : 0,
        commonTag: r.commontag,
        lineCount: r.line_count,
        createdAt: r.created_at
    }));
}

async function loadInventoryOutById(id) {
    const outId = Number(id);
    if (!Number.isFinite(outId) || outId <= 0) {
        throw new Error('Invalid inventory out id');
    }

    const headerRes = await pool.query(
        `SELECT id, category, dt, tm, issuedto, commontag, totalqty
         FROM public.inventory_out
         WHERE id = $1`,
        [outId]
    );
    if (!headerRes.rows.length) {
        return null;
    }

    const h = headerRes.rows[0];
    const itemsRes = await pool.query(
        `SELECT itemname, pgno, scoop_out, qty, comments
         FROM public.inventory_out_items
         WHERE inventory_out_id = $1
         ORDER BY id`,
        [outId]
    );

    return {
        id: h.id,
        category: h.category,
        dt: orderDateToIso(h.dt),
        tm: h.tm,
        issuedTo: h.issuedto,
        commonTag: h.commontag,
        totalQty: h.totalqty != null ? Number(h.totalqty) : 0,
        items: itemsRes.rows.map((r) => ({
            itemname: r.itemname,
            pgNo: r.pgno,
            scoopOut: r.scoop_out,
            qty: r.qty,
            comments: r.comments
        }))
    };
}

async function deleteInventoryOutById(id) {
    const outId = Number(id);
    if (!Number.isFinite(outId) || outId <= 0) {
        throw new Error('Invalid inventory out id');
    }
    const res = await pool.query(
        `DELETE FROM public.inventory_out WHERE id = $1 RETURNING id`,
        [outId]
    );
    if (!res.rows.length) {
        return null;
    }
    return { id: res.rows[0].id };
}

async function saveInventoryOut(data) {
    const client = await pool.connect();

    try {
        await client.query('BEGIN');

        const updateIdRaw = data.inventoryOutId;
        const updateId =
            updateIdRaw != null && String(updateIdRaw).trim() !== ''
                ? Number(updateIdRaw)
                : null;

        let inventoryOutId;
        let created = true;

        if (updateId != null && Number.isFinite(updateId) && updateId > 0) {
            const exists = await client.query(
                `SELECT id FROM public.inventory_out WHERE id = $1`,
                [updateId]
            );
            if (!exists.rows.length) {
                throw new Error(`Inventory out #${updateId} not found`);
            }

            await client.query(
                `UPDATE public.inventory_out
                 SET category = $1,
                     dt = $2::date,
                     tm = $3,
                     issuedto = $4,
                     commontag = $5,
                     totalqty = $6
                 WHERE id = $7`,
                [
                    data.category,
                    data.dt,
                    data.tm || null,
                    data.issuedTo || '',
                    data.commonTag || '',
                    data.totalQty ?? 0,
                    updateId
                ]
            );

            await client.query(
                `DELETE FROM public.inventory_out_items WHERE inventory_out_id = $1`,
                [updateId]
            );

            inventoryOutId = updateId;
            created = false;
        } else {
            const headerResult = await client.query(
                `
                INSERT INTO public.inventory_out
                    (category, dt, tm, issuedto, commontag, totalqty)
                VALUES
                    ($1, $2::date, $3, $4, $5, $6)
                RETURNING id
                `,
                [
                    data.category,
                    data.dt,
                    data.tm || null,
                    data.issuedTo || '',
                    data.commonTag || '',
                    data.totalQty ?? 0
                ]
            );
            inventoryOutId = headerResult.rows[0].id;
        }

        const itemQuery = `
            INSERT INTO public.inventory_out_items
                (inventory_out_id, itemname, pgno, scoop_out, qty, comments)
            VALUES
                ($1, $2, $3, $4, $5, $6)
        `;

        for (const item of data.items) {
            await client.query(itemQuery, [
                inventoryOutId,
                item.itemname,
                item.pgNo,
                item.scoopOut,
                item.qty,
                item.comments || ''
            ]);
        }

        await client.query(
            `UPDATE public.inventory_out_items ioi
             SET scoop_id = x.scoop_id
             FROM (
                SELECT DISTINCT ON (ioi2.id) ioi2.id, rms.scoop_id
                FROM public.inventory_out_items ioi2
                INNER JOIN public.raw_materials_out rmo ON TRIM(rmo.pg_no) = TRIM(ioi2.pgno)
                INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmo.scoop_id
                LEFT JOIN public.raw_material_selected_scoop rss
                    ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmo.pg_no)
                WHERE ioi2.inventory_out_id = $1
                  AND LOWER(TRIM(rms.status)) = 'active'
                  AND LOWER(TRIM(
                        COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                        || '_' || LOWER(TRIM(rms.scoop_name))
                        || COALESCE(NULLIF(LOWER(TRIM(rmo.suffix)), ''), '_out')
                      )) = LOWER(TRIM(ioi2.scoop_out))
                ORDER BY ioi2.id, rms.version DESC, rms.scoop_id DESC
             ) x
             WHERE ioi.id = x.id`,
            [inventoryOutId]
        );

        await client.query('COMMIT');

        return {
            id: inventoryOutId,
            created,
            updated: !created
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

async function saveRecipe(data) {
    const client = await pool.connect();
    try {
        await client.query('BEGIN');

        const dishcodeForVersion = (data.rows || [])
            .map((r) => (r.dishcode != null ? String(r.dishcode).trim() : ''))
            .find((c) => c !== '') || null;
        let recipeVersion = 1;
        if (dishcodeForVersion) {
            const bumpRes = await client.query(
                'SELECT public.bump_item_version($1, $2) AS version',
                [dishcodeForVersion, 'dishes']
            );
            recipeVersion = bumpRes.rows[0]?.version ?? 1;
        }

        const insertQuery = `
            INSERT INTO recipe_entries
                (dishname, dishcode, reciepeitemname, "pgNo", receipescoop, qty, "inGm", "inML", "inPiece",
                 is_usable_in_other_dish, usable_processed_scoop, qty_of_scoops, comments, version)
            VALUES
                ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
            RETURNING id
        `;

        let lastId = null;
        for (const row of data.rows) {
            const res = await client.query(insertQuery, [
                row.dishname,
                row.dishcode || null,
                row.reciepeItemname,
                row.pgNo || null,
                row.receipescoop || null,
                row.qty,
                row.inGm,
                row.inML,
                row.inPiece,
                !!row.isUsableInOtherDish,
                row.usableProcessedScoop || null,
                row.qtyOfScoops != null && row.qtyOfScoops !== '' ? row.qtyOfScoops : null,
                row.comments || '',
                recipeVersion
            ]);
            lastId = res.rows[0].id;
        }

        if (dishcodeForVersion) {
            await client.query(
                `UPDATE public.recipe_entries re
                 SET scoop_id = x.scoop_id
                 FROM (
                    SELECT DISTINCT ON (re2.id)
                        re2.id,
                        COALESCE(rmw.scoop_id, dw.scoop_id) AS scoop_id
                    FROM public.recipe_entries re2
                    LEFT JOIN (
                        SELECT
                            TRIM(rmr.pg_no) AS pg_no,
                            rms.scoop_id,
                            rms.version,
                            LOWER(TRIM(
                                COALESCE(NULLIF(TRIM(rss.selected_scoop_name), ''), rms.scoop_item_name)
                                || '_' || LOWER(TRIM(rms.scoop_name))
                                || COALESCE(NULLIF(LOWER(TRIM(rmr.suffix)), ''), '_reciepe')
                            )) AS wire
                        FROM public.raw_materials_reciepe rmr
                        INNER JOIN public.raw_materials_scoop rms ON rms.scoop_id = rmr.scoop_id
                        LEFT JOIN public.raw_material_selected_scoop rss
                            ON TRIM(rss.pg_no_or_dishcode) = TRIM(rmr.pg_no)
                        WHERE LOWER(TRIM(rms.status)) = 'active'
                    ) rmw
                        ON TRIM(rmw.pg_no) = TRIM(re2."pgNo")
                       AND rmw.wire = LOWER(TRIM(re2.receipescoop))
                    LEFT JOIN public.v_dishes_scoop_lookup_wires dw
                        ON UPPER(TRIM(dw.dish_code)) = UPPER(TRIM(re2."pgNo"))
                       AND dw.lookup_key IN ('reciepe', 'out')
                       AND LOWER(TRIM(dw.status)) = 'active'
                       AND LOWER(TRIM(dw.wire)) = LOWER(TRIM(re2.receipescoop))
                    WHERE UPPER(TRIM(re2.dishcode)) = UPPER(TRIM($1))
                      AND re2.version = $2
                      AND COALESCE(rmw.scoop_id, dw.scoop_id) IS NOT NULL
                    ORDER BY re2.id, rmw.version DESC NULLS LAST, dw.version DESC NULLS LAST
                 ) x
                 WHERE re.id = x.id`,
                [dishcodeForVersion, recipeVersion]
            );
        }

        await client.query('COMMIT');
        return {
            id: lastId,
            count: data.rows.length,
            version: recipeVersion,
            dishcode: dishcodeForVersion
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

const INSERT_SCOOP_CONFIG_IF_MISSING = `
    INSERT INTO scoop_config
        (scoop_item_name, scoop_item_id, destination_unit, scoop_name, factor, conversion_chain,
         qty_in_grams, qty_in_ml, qty_in_piece, unused)
    SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10
    WHERE NOT EXISTS (
        SELECT 1 FROM scoop_config i
        WHERE LOWER(TRIM(i.scoop_name)) = LOWER(TRIM($4))
    )
    RETURNING id
`;

async function insertDefaultScoopConfigs(client, entityName, entityId, includePortion) {
    const configs = buildDefaultScoopConfigRows(entityName, entityId, { includePortion });
    let inserted = 0;
    for (const cfg of configs) {
        const res = await client.query(INSERT_SCOOP_CONFIG_IF_MISSING, [
            cfg.scoop_item_name,
            cfg.scoop_item_id,
            cfg.destination_unit,
            cfg.scoop_name,
            cfg.factor,
            cfg.conversion_chain,
            cfg.qty_in_grams,
            cfg.qty_in_ml,
            cfg.qty_in_piece,
            !!cfg.unused
        ]);
        if (res.rowCount > 0) inserted += res.rowCount;
    }
    return inserted;
}

const FIND_DISH_BY_CODE_NAME = `
    SELECT id FROM dishes
    WHERE TRIM(COALESCE(dish_code, '')) = TRIM(COALESCE($1, ''))
      AND LOWER(TRIM(dish_name)) = LOWER(TRIM($2))
    ORDER BY id DESC
    LIMIT 1`;

const FIND_RAW_MATERIAL_BY_PGNO_NAME = `
    SELECT id FROM raw_materials
    WHERE TRIM(COALESCE("pgNo", '')) = TRIM(COALESCE($1, ''))
      AND LOWER(TRIM(itemname)) = LOWER(TRIM($2))
    ORDER BY id DESC
    LIMIT 1`;

async function saveDishes(data) {
    const client = await pool.connect();
    try {
        await client.query('BEGIN');

        const insertQuery = `
            INSERT INTO dishes (dish_code, dish_name)
            VALUES ($1, $2)
            RETURNING id
        `;
        const updateQuery = `
            UPDATE dishes
            SET dish_code = $1, dish_name = $2
            WHERE id = $3
            RETURNING id
        `;

        let lastId = null;
        let scoopConfigCount = 0;
        let inserted = 0;
        let updated = 0;
        for (const row of data.rows) {
            const dishcode = row.dishcode != null ? String(row.dishcode).trim() : '';
            const dishname = row.dishname != null ? String(row.dishname).trim() : '';
            if (!dishname) continue;

            const existing = await client.query(FIND_DISH_BY_CODE_NAME, [dishcode || null, dishname]);
            let res;
            if (existing.rows[0]) {
                res = await client.query(updateQuery, [dishcode || null, dishname, existing.rows[0].id]);
                updated += 1;
            } else {
                res = await client.query(insertQuery, [dishcode || null, dishname]);
                inserted += 1;
            }
            lastId = res.rows[0].id;
            if (dishcode) {
                await ensureDishScoopDefaults(client, dishcode, dishname);
            }
        }

        await client.query('COMMIT');
        return {
            id: lastId,
            count: inserted + updated,
            inserted,
            updated,
            scoopConfigCount
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

async function listRawMaterialScoopNameGroups() {
    const res = await pool.query(`
        SELECT TRIM(rm."pgNo") AS pgno,
               MAX(sel.selected_scoop_name) AS selected_scoop_name,
               json_agg(
                   json_build_object(
                       'id', rm.id,
                       'itemname', TRIM(rm.itemname),
                       'comments', COALESCE(TRIM(rm.comments), '')
                   )
                   ORDER BY LOWER(TRIM(rm.itemname)), rm.id
               ) AS items
        FROM raw_materials rm
        LEFT JOIN raw_material_selected_scoop sel
          ON TRIM(sel.pg_no_or_dishcode) = TRIM(rm."pgNo")
        WHERE rm."pgNo" IS NOT NULL AND TRIM(rm."pgNo") <> ''
          AND rm.itemname IS NOT NULL AND TRIM(rm.itemname) <> ''
        GROUP BY TRIM(rm."pgNo")
        ORDER BY
            NULLIF(regexp_replace(TRIM(rm."pgNo"), '\\D.*', '', 'g'), '')::int NULLS LAST,
            TRIM(rm."pgNo")
    `);
    return res.rows.map(r => {
        const items = Array.isArray(r.items) ? r.items : [];
        const active = items.filter(
            i => String(i.comments || '').trim().toLowerCase() !== 'unused'
        );
        const itemnames = active.map(i => i.itemname);
        let selected = r.selected_scoop_name != null ? String(r.selected_scoop_name).trim() : '';
        if (selected && itemnames.length && !itemnames.some(n => n === selected)) {
            const ci = itemnames.find(n => n.toLowerCase() === selected.toLowerCase());
            selected = ci || '';
        }
        if (!selected && itemnames.length === 1) {
            selected = itemnames[0];
        }
        return {
            pgNo: r.pgno,
            itemnames,
            itemnameSelectedForScoop: selected,
            items
        };
    });
}

async function upsertRawMaterialSelectedScoop(pgNoOrDishcode, selectedScoopName) {
    const key = pgNoOrDishcode != null ? String(pgNoOrDishcode).trim() : '';
    const name = selectedScoopName != null ? String(selectedScoopName).trim() : '';
    if (!key || !name) {
        throw new Error('pg_no_or_dishcode and selected_scoop_name are required');
    }
    await pool.query(
        `INSERT INTO raw_material_selected_scoop (pg_no_or_dishcode, selected_scoop_name)
         VALUES (TRIM($1), TRIM($2))
         ON CONFLICT (pg_no_or_dishcode)
         DO UPDATE SET selected_scoop_name = EXCLUDED.selected_scoop_name`,
        [key, name]
    );
}

async function saveRawMaterialScoopNameSelections(data) {
    const client = await pool.connect();
    const rows = (data && data.rows) || [];
    try {
        await client.query('BEGIN');
        let updated = 0;
        for (const row of rows) {
            const pgNo = row.pgNo != null ? String(row.pgNo).trim() : '';
            const selected = row.itemnameSelectedForScoop != null
                ? String(row.itemnameSelectedForScoop).trim()
                : '';
            const chipList = Array.isArray(row.itemnames)
                ? row.itemnames.map(n => String(n || '').trim()).filter(Boolean)
                : [];
            const removedList = Array.isArray(row.removedItemnames)
                ? row.removedItemnames.map(n => String(n || '').trim()).filter(Boolean)
                : [];
            if (!pgNo || !selected) continue;

            if (removedList.length) {
                const resRemoved = await client.query(
                    `UPDATE raw_materials rm
                     SET comments = 'unused'
                     WHERE TRIM(rm."pgNo") = TRIM($1)
                       AND EXISTS (
                           SELECT 1 FROM unnest($2::text[]) AS rem(name)
                           WHERE LOWER(TRIM(rem.name)) = LOWER(TRIM(rm.itemname))
                       )`,
                    [pgNo, removedList]
                );
                updated += resRemoved.rowCount;
            }

            if (chipList.length) {
                const resActive = await client.query(
                    `UPDATE raw_materials rm
                     SET comments = ''
                     WHERE TRIM(rm."pgNo") = TRIM($1)
                       AND LOWER(TRIM(COALESCE(rm.comments, ''))) = 'unused'
                       AND EXISTS (
                           SELECT 1 FROM unnest($2::text[]) AS chip(name)
                           WHERE LOWER(TRIM(chip.name)) = LOWER(TRIM(rm.itemname))
                       )`,
                    [pgNo, chipList]
                );
                updated += resActive.rowCount;
            }

            await client.query(
                `INSERT INTO raw_material_selected_scoop (pg_no_or_dishcode, selected_scoop_name)
                 VALUES (TRIM($1), TRIM($2))
                 ON CONFLICT (pg_no_or_dishcode)
                 DO UPDATE SET selected_scoop_name = EXCLUDED.selected_scoop_name`,
                [pgNo, selected]
            );
        }
        await client.query('COMMIT');
        return { updated, count: rows.length };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

async function saveRawMaterials(data) {
    const client = await pool.connect();
    try {
        await client.query('BEGIN');

        const insertQuery = `
            INSERT INTO raw_materials ("pgNo", itemname, comments)
            VALUES ($1, $2, $3)
            RETURNING id
        `;
        const updateQuery = `
            UPDATE raw_materials
            SET "pgNo" = $1, itemname = $2, comments = $3
            WHERE id = $4
            RETURNING id
        `;

        let lastId = null;
        let inserted = 0;
        let updated = 0;
        for (const row of data.rows) {
            const pgNo = row.pgNo != null ? String(row.pgNo).trim() : '';
            const itemname = row.itemname != null ? String(row.itemname).trim() : '';
            if (!itemname) continue;

            const comments = row.comments || '';
            const existing = await client.query(FIND_RAW_MATERIAL_BY_PGNO_NAME, [pgNo || null, itemname]);
            let res;
            if (existing.rows[0]) {
                res = await client.query(updateQuery, [pgNo || null, itemname, comments, existing.rows[0].id]);
                updated += 1;
            } else {
                res = await client.query(insertQuery, [pgNo || null, itemname, comments]);
                inserted += 1;
            }
            lastId = res.rows[0].id;
            // Default scoop_config rows disabled for raw-materials save (manage via Scoop tab).
            // scoopConfigCount += await insertDefaultScoopConfigs(
            //     client,
            //     itemname,
            //     pgNo || null,
            //     false
            // );
        }

        await client.query('COMMIT');
        return {
            id: lastId,
            count: inserted + updated,
            inserted,
            updated,
            scoopConfigCount: 0
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

async function saveScoopConfig(data) {
    const client = await pool.connect();
    try {
        await client.query('BEGIN');

        // Append a new scoop_config row at bumped version (keep older versions for history).
        const insertQuery = `
            INSERT INTO scoop_config
                (scoop_item_name, scoop_item_id, destination_unit, scoop_name, factor, conversion_chain,
                 qty_in_grams, qty_in_ml, qty_in_piece, unused, version)
            VALUES
                ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
            RETURNING id
        `;

        let lastId = null;
        let inserted = 0;
        for (const row of data.rows) {
            const scoopName = row.scoopName || row.scoop_name || null;
            if (!scoopName || !String(scoopName).trim()) continue;

            const bumpRes = await client.query(
                'SELECT public.bump_item_version($1, $2) AS version',
                [scoopName, 'scoop_config']
            );
            const scoopVersion = bumpRes.rows[0]?.version ?? 1;

            const params = [
                row.scoopItemName || row.scoop_item_name || row.itemname || null,
                row.scoopItemId || row.scoop_item_id || row.pgNo || null,
                row.destinationUnit || row.destination_unit || null,
                scoopName,
                row.factor,
                row.chain || row.conversion_chain || null,
                row.qtyInGrams != null ? row.qtyInGrams : row.qty_in_grams,
                row.qtyInMl != null ? row.qtyInMl : row.qty_in_ml,
                row.qtyInPiece != null ? row.qtyInPiece : row.qty_in_piece,
                !!row.unused,
                scoopVersion
            ];

            const res = await client.query(insertQuery, params);
            lastId = res.rows[0].id;
            inserted += 1;
        }

        await client.query('COMMIT');
        return { id: lastId, count: data.rows.length, inserted, updated: 0 };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

/** One row per scoop_name: highest version, then newest id (historical rows kept in table). */
const SCOOP_CONFIG_LATEST_SELECT = `
    SELECT DISTINCT ON (LOWER(TRIM(scoop_name)))
           id, scoop_item_name, scoop_item_id, destination_unit, scoop_name, factor,
           conversion_chain, qty_in_grams, qty_in_ml, qty_in_piece, unused, version,
           created_at, last_updated_at
    FROM scoop_config`;

const SCOOP_CONFIG_LATEST_ORDER = `
    ORDER BY LOWER(TRIM(scoop_name)), version DESC, id DESC`;

async function loadScoopConfig(scoopItemName = null) {
    const name = typeof scoopItemName === 'string' ? scoopItemName.trim() : '';
    const res = name
        ? await pool.query(
            `${SCOOP_CONFIG_LATEST_SELECT}
             WHERE LOWER(TRIM(scoop_item_name)) = LOWER(TRIM($1))
               AND scoop_name IS NOT NULL AND TRIM(scoop_name) <> ''
             ${SCOOP_CONFIG_LATEST_ORDER}`,
            [name]
        )
        : await pool.query(
            `${SCOOP_CONFIG_LATEST_SELECT}
             WHERE scoop_name IS NOT NULL AND TRIM(scoop_name) <> ''
             ${SCOOP_CONFIG_LATEST_ORDER}`
        );
    return res.rows;
}

/** Dish scoops from dishes_scoop reciepe lookups. No scoop_config fallback. */
async function loadScoopConfigByDishCode(dishCode) {
    const code = typeof dishCode === 'string' ? dishCode.trim() : '';
    if (!code) return [];
    return loadDishScoopConfigByDishCode(pool, code);
}

const { fetchStaticDataBundle } = require('./staticDataQueries');
const { runRecipeCostQuery } = require('./recipeCostQueries');
const {
    validateAndQueryDishCost,
    runDishCostAllToStaging,
    runDishCostRecalculateChangedToStaging,
    runDishCostDishToStaging,
    listLatestDishCostLines
} = require('./dishCostWalk');
const { estimateRawMaterials } = require('./rawMaterialEstimator');

async function fetchStaticData() {
    return fetchStaticDataBundle(pool);
}

async function runQuery(sqlText) {
    const res = await pool.query(sqlText);
    return {
        columns: res.fields ? res.fields.map(f => f.name) : [],
        rows: res.rows || [],
        rowCount: res.rowCount
    };
}

/** YYYY-MM-DD or null if invalid */
function parseIsoDateOnly(value) {
    if (value == null || value === '') return null;
    const s = String(value).trim();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return null;
    const d = new Date(`${s}T12:00:00Z`);
    if (Number.isNaN(d.getTime())) return null;
    return s;
}

/**
 * Current stock from view current_stock_by_pgno_v2 (v2 scoops; legacy current_stock_by_pgno sunset later).
 * @param {string|null|undefined} pgNo optional filter
 */
async function fetchCurrentStockByPgno(pgNo) {
    const pgTrim = pgNo != null ? String(pgNo).trim() : '';
    const params = [];
    let sql = 'SELECT * FROM public.current_stock_by_pgno_v2';
    if (pgTrim) {
        sql += ' WHERE "pgNo" = $1';
        params.push(pgTrim);
    }
    sql += ' ORDER BY "pgNo"';
    const res = await pool.query(sql, params);
    return {
        pgNo: pgTrim || null,
        columns: res.fields ? res.fields.map(f => f.name) : [],
        rows: res.rows || [],
        rowCount: res.rowCount
    };
}

const UPSERT_RMC_FROM_ORDERS_SQL_PATH = path.join(
    __dirname,
    'scripts/useful_queries/raw_materials_cost_insert_from_orders.sql'
);

const UPSERT_DISH_COST_FROM_STAGING_SQL_PATH = path.join(
    __dirname,
    'scripts/useful_queries/upsert_dish_cost_from_lines.sql'
);

const RAW_MATERIALS_COST_PREVIEW_SQL = `
SELECT id, "pgNo", item_names, ratepergram, rateperml, rateperpiece,
       based_on_billno, comments, created_at, last_updated_at
FROM public.raw_materials_cost
ORDER BY last_updated_at DESC NULLS LAST, created_at DESC NULLS LAST, id DESC
LIMIT 500`;

const DISH_COST_PREVIEW_SQL = `
SELECT id, row_kind, dish_code, dishname, dish_cost, incomplete,
       cost_calculation, created_at, last_updated_at
FROM public.dish_cost
ORDER BY dishname NULLS LAST, dish_code NULLS LAST, id
LIMIT 500`;

/** Latest dish_total per dish_code (max dish_cost_version) from dish_cost_lines → dish_cost (ON CONFLICT dish_code). */
async function upsertDishCostFromStaging() {
    const upsertSql = fs.readFileSync(UPSERT_DISH_COST_FROM_STAGING_SQL_PATH, 'utf8');
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        const upsertRes = await client.query(upsertSql);
        const previewRes = await client.query(DISH_COST_PREVIEW_SQL);
        await client.query('COMMIT');
        return {
            upserted: upsertRes.rowCount || 0,
            columns: previewRes.fields ? previewRes.fields.map((f) => f.name) : [],
            rows: previewRes.rows || []
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

/** Upsert raw_materials_cost from all order_items (ON CONFLICT pgNo + bill). */
async function upsertRawMaterialsCostFromOrders() {
    const upsertSql = fs.readFileSync(UPSERT_RMC_FROM_ORDERS_SQL_PATH, 'utf8');
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        const upsertRes = await client.query(upsertSql);
        const previewRes = await client.query(RAW_MATERIALS_COST_PREVIEW_SQL);
        await client.query('COMMIT');
        return {
            upserted: upsertRes.rowCount || 0,
            columns: previewRes.fields ? previewRes.fields.map(f => f.name) : [],
            rows: previewRes.rows || []
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

const DEFAULT_SEED_FILES = [
    'scripts/seed_data.sql',
    'scripts/dish_scoops_seed.sql',
    'scripts/raw_materials_seed.sql',
    'scripts/raw_materials_custom_scoops_seed.sql',
    'scripts/raw_materials_v2_delta_seed.sql'
];

async function waitForDb(maxAttempts = 30, delayMs = 1000) {
    for (let attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
            await pool.query('SELECT 1');
            return;
        } catch (err) {
            if (attempt === maxAttempts) throw err;
            await new Promise(resolve => setTimeout(resolve, delayMs));
        }
    }
}

async function runSeedData() {
    if (process.env.RUN_SEED_ON_STARTUP === 'false') {
        console.log('[seed] skipped — RUN_SEED_ON_STARTUP=false');
        return { skipped: true, files: [] };
    }

    const fromEnv = (process.env.SEED_FILES || '')
        .split(',')
        .map(s => s.trim())
        .filter(Boolean);
    const seedFiles = fromEnv.length ? fromEnv : DEFAULT_SEED_FILES;
    const results = [];

    for (const rel of seedFiles) {
        const filePath = path.join(__dirname, rel);
        if (!fs.existsSync(filePath)) {
            console.warn(`[seed] missing file, skipped: ${rel}`);
            results.push({ file: rel, ok: false, error: 'file not found' });
            continue;
        }
        try {
            const sql = fs.readFileSync(filePath, 'utf8');
            await pool.query(sql);
            console.log(`[seed] applied: ${rel}`);
            results.push({ file: rel, ok: true });
        } catch (err) {
            console.error(`[seed] failed: ${rel} — ${err.message}`);
            results.push({ file: rel, ok: false, error: err.message });
        }
    }

    return { skipped: false, files: results };
}

const RECIPE_LATEST_BATCH_SQL = `
        SELECT dishname, dishcode, reciepeitemname, "pgNo", receipescoop, qty, "inGm", "inML", "inPiece",
               is_usable_in_other_dish, usable_processed_scoop, qty_of_scoops, comments
        FROM recipe_entries r
        WHERE {{WHERE}}
          AND r.version = COALESCE(
              (
                  SELECT iv.version
                  FROM public.item_versions iv
                  WHERE iv.item_type = 'dishes'
                    AND iv.item_code = UPPER(TRIM(r.dishcode))
                  LIMIT 1
              ),
              (
                  SELECT MAX(sub.version)
                  FROM recipe_entries sub
                  WHERE UPPER(TRIM(sub.dishcode)) = UPPER(TRIM(r.dishcode))
              ),
              1
          )
        ORDER BY r.id`;

async function loadRecipeByDish(dishname) {
    const sql = RECIPE_LATEST_BATCH_SQL
        .replace(/\{\{WHERE\}\}/g, 'LOWER(TRIM(r.dishname)) = LOWER(TRIM($1))')
        .replace(/\{\{WHERE_SUB\}\}/g, 'LOWER(TRIM(sub.dishname)) = LOWER(TRIM($1))');
    const res = await pool.query(sql, [dishname]);
    return res.rows;
}

async function loadRecipeByDishcode(dishcode) {
    const sql = RECIPE_LATEST_BATCH_SQL
        .replace(/\{\{WHERE\}\}/g, 'LOWER(TRIM(r.dishcode)) = LOWER(TRIM($1))')
        .replace(/\{\{WHERE_SUB\}\}/g, 'LOWER(TRIM(sub.dishcode)) = LOWER(TRIM($1))');
    let res = await pool.query(sql, [dishcode]);
    if (!res.rows.length) {
        const { resolveRecipeDishcodeAlias } = require('./recipeDishResolve');
        const aliasCode = await resolveRecipeDishcodeAlias(pool, dishcode);
        if (aliasCode) res = await pool.query(sql, [aliasCode]);
    }
    return res.rows;
}

async function runRecipeCostForDish(options) {
    return runRecipeCostQuery(pool, options);
}

async function runDishCostValidation(dishcode, dishname) {
    return validateAndQueryDishCost(pool, { dishcode, dishname });
}

async function calculateAllDishCostsToStaging() {
    return runDishCostAllToStaging(pool);
}

async function recalculateChangedDishCostsToStaging() {
    return runDishCostRecalculateChangedToStaging(pool);
}

async function calculateDishCostToStagingForDish(dishcode) {
    return runDishCostDishToStaging(pool, dishcode);
}

async function listDishCostLines(dishcode) {
    return listLatestDishCostLines(pool, { dishcode });
}

async function runRawMaterialEstimator(lines) {
    return estimateRawMaterials(pool, lines);
}

/** Dishes with a saved recipe, same order as Dishes tab (dish_name), then recipe-only codes. */
const DISHES_FOR_COST_LIST_SQL = `
WITH has_recipe AS (
    SELECT DISTINCT UPPER(TRIM(dishcode)) AS dish_code
    FROM recipe_entries
    WHERE dishcode IS NOT NULL AND TRIM(dishcode) <> ''
),
from_catalog AS (
    SELECT UPPER(TRIM(d.dish_code)) AS dish_code,
           TRIM(d.dish_name) AS dishname,
           1 AS sort_key,
           LOWER(TRIM(d.dish_name)) AS sort_name
    FROM dishes d
    INNER JOIN has_recipe h ON UPPER(TRIM(d.dish_code)) = h.dish_code
),
recipe_names AS (
    SELECT DISTINCT ON (UPPER(TRIM(dishcode)))
        UPPER(TRIM(dishcode)) AS dish_code,
        TRIM(dishname) AS dishname
    FROM recipe_entries
    WHERE dishcode IS NOT NULL AND TRIM(dishcode) <> ''
    ORDER BY UPPER(TRIM(dishcode)), created_at DESC, id DESC
),
orphan AS (
    SELECT r.dish_code,
           r.dishname,
           2 AS sort_key,
           LOWER(r.dishname) AS sort_name
    FROM recipe_names r
    WHERE NOT EXISTS (
        SELECT 1 FROM dishes d WHERE UPPER(TRIM(d.dish_code)) = r.dish_code
    )
)
SELECT dish_code, dishname
FROM (
    SELECT dish_code, dishname, sort_key, sort_name FROM from_catalog
    UNION ALL
    SELECT dish_code, dishname, sort_key, sort_name FROM orphan
) combined
ORDER BY sort_key, sort_name, dish_code`;

async function listDishesForCostCalculation() {
    const res = await pool.query(DISHES_FOR_COST_LIST_SQL);
    return (res.rows || []).map(r => ({
        dishcode: r.dish_code,
        dishname: r.dishname || r.dish_code
    }));
}

const ITEM_REPORT_ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '12_item_report.sql'),
        'utf8'
    ),
    'item_report_staging',
    'item_report_lines'
);

async function ensureItemReportTable() {
    await pool.query(ITEM_REPORT_ENSURE_SQL);
}

const ITEM_REPORT_STAGING_INSERT_SQL = `
INSERT INTO public.item_report_staging (
    load_id, report_date, invoice_no, item_name, area, qty,
    event_timestamp, payment_type, order_type, price, sub_total, discount, tax,
    final_total, status, table_no, server_name, covers, variation, category,
    group_name, hsn, phone, customer_name, address, gst, assign_to,
    non_taxable, line_total
) VALUES (
    $1::uuid, $2::date, $3, $4, $5, $6,
    $7::timestamptz, $8, $9, $10, $11, $12, $13,
    $14, $15, $16, $17, $18, $19, $20,
    $21, $22, $23, $24, $25, $26, $27,
    $28, $29
)
`;

function itemReportRowParams(loadId, row) {
    return [
        loadId,
        row.report_date,
        row.invoice_no,
        row.item_name,
        row.area,
        row.qty,
        row.event_timestamp,
        row.payment_type,
        row.order_type,
        row.price,
        row.sub_total,
        row.discount,
        row.tax,
        row.final_total,
        row.status,
        row.table_no,
        row.server_name,
        row.covers,
        row.variation,
        row.category,
        row.group_name,
        row.hsn,
        row.phone,
        row.customer_name,
        row.address,
        row.gst,
        row.assign_to,
        row.non_taxable,
        row.line_total
    ];
}

async function upsertItemReportLines(rows) {
    await ensureItemReportTable();
    const loadId = require('crypto').randomUUID();
    const failed = [];
    const valid = [];
    const dateSet = new Set();

    for (const row of rows) {
        const reportDate = row.report_date;
        const invoiceNo = row.invoice_no == null ? '' : String(row.invoice_no).trim();
        const itemName = row.item_name == null ? '' : String(row.item_name).trim();
        const area = row.area == null ? '' : String(row.area).trim();
        const qty = row.qty;
        const issues = [];
        if (!reportDate) issues.push('Date is missing or invalid');
        if (!invoiceNo) issues.push('Invoice No. is missing');
        if (!itemName) issues.push('Item Name is missing');
        if (!area) issues.push('Area is missing');
        if (qty == null || qty === '') issues.push('Qty is missing or invalid');
        if (issues.length) {
            failed.push({
                csv_row: row.csv_row != null ? row.csv_row : row.excel_row,
                report_date: reportDate,
                invoice_no: invoiceNo,
                item_name: itemName,
                area,
                qty,
                reason: issues.join('; ')
            });
            continue;
        }
        dateSet.add(String(reportDate).slice(0, 10));
        valid.push({
            ...row,
            invoice_no: invoiceNo,
            item_name: itemName,
            area
        });
    }

    const dates = [...dateSet].sort();
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        if (dates.length) {
            await client.query(
                'DELETE FROM public.item_report_staging WHERE report_date = ANY($1::date[])',
                [dates]
            );
        }
        for (const row of valid) {
            await client.query(ITEM_REPORT_STAGING_INSERT_SQL, itemReportRowParams(loadId, row));
        }
        const refresh = dates.length
            ? await client.query(
                'SELECT * FROM public.refresh_item_report_lines_for_dates($1::date[])',
                [dates]
            )
            : { rows: [{}] };
        await client.query('COMMIT');
        const stats = refresh.rows[0] || {};
        return {
            inserted: Number(stats.lines_rows) || 0,
            updated: 0,
            staging_rows: Number(stats.staging_rows) || valid.length,
            lines_rows: Number(stats.lines_rows) || 0,
            sum_qty: stats.sum_qty != null ? Number(stats.sum_qty) : null,
            sum_final_total: stats.sum_final_total != null ? Number(stats.sum_final_total) : null,
            dates,
            load_id: loadId,
            failed
        };
    } catch (err) {
        await client.query('ROLLBACK');
        throw err;
    } finally {
        client.release();
    }
}

function normalizeItemReportChannel(raw) {
    const c = String(raw || 'zomato').trim().toLowerCase();
    if (c === 'zomato') return 'zomato';
    if (c === 'dinein' || c === 'dine_in' || c === 'dine-in') return 'dinein';
    if (c === 'swiggy') return 'swiggy';
    throw new Error('channel is required: zomato, swiggy, or dinein');
}

function itemReportAreaFilterSql(channel) {
    const ch = normalizeItemReportChannel(channel);
    if (ch === 'swiggy') return `UPPER(TRIM(area)) = 'SWIGGY'`;
    if (ch === 'zomato') return `UPPER(TRIM(area)) = 'ZOMATO'`;
    return `UPPER(TRIM(area)) NOT IN ('SWIGGY', 'ZOMATO')`;
}

const DINEIN_MENU_ENSURE_SQL = withAppRoleEnsure(
    fs.readFileSync(
        path.join(__dirname, 'scripts', '26_dinein_menu.sql'),
        'utf8'
    ),
    'dinein_menu'
);

async function ensureDineinMenuTable() {
    await pool.query(DINEIN_MENU_ENSURE_SQL);
}

const ITEM_REPORT_ANALYSIS_SQL_TEMPLATE = fs.readFileSync(
    path.join(__dirname, 'scripts', 'itemReportSummary.sql'),
    'utf8'
);

/** $3 area block in scripts/itemReportSummary.sql — indentation may vary between copies. */
const ITEM_REPORT_ANALYSIS_AREA_FILTER_RE =
    /^(\s*)AND\s*\(\s*\n\s*UPPER\s*\(\s*TRIM\s*\(\s*\$3\s*\)\s*\)\s*=\s*'ALL'\s*\n\s*OR\s+area\s+ILIKE\s+TRIM\s*\(\s*\$3\s*\)\s*\n\s*\)/m;

function buildItemReportAnalysisSql(channel) {
    const areaFilter = itemReportAreaFilterSql(channel);
    if (!ITEM_REPORT_ANALYSIS_AREA_FILTER_RE.test(ITEM_REPORT_ANALYSIS_SQL_TEMPLATE)) {
        throw new Error('itemReportSummary.sql area filter block changed; update dbqueries.js');
    }
    return ITEM_REPORT_ANALYSIS_SQL_TEMPLATE.replace(
        ITEM_REPORT_ANALYSIS_AREA_FILTER_RE,
        `$1AND (${areaFilter})`
    );
}

async function getItemReportDateBounds() {
    await ensureItemReportTable();
    const res = await pool.query(
        `SELECT MIN(report_date)::text AS min_date, MAX(report_date)::text AS max_date
         FROM public.item_report_lines`
    );
    const row = res.rows[0] || {};
    return { min_date: row.min_date || null, max_date: row.max_date || null };
}

async function getItemReportAnalysis(opts) {
    opts = opts || {};
    await ensureItemReportTable();
    await ensureDineinMenuTable();
    const channel = normalizeItemReportChannel(opts.channel);
    const startDate = opts.startDate;
    const endDate = opts.endDate;
    if (!startDate || !endDate) {
        throw new Error('startDate and endDate are required (YYYY-MM-DD)');
    }
    const sql = buildItemReportAnalysisSql(channel);
    const res = await pool.query(sql, [startDate, endDate]);
    const chLabel = channel === 'swiggy'
        ? 'Swiggy'
        : channel === 'zomato'
            ? 'Zomato'
            : 'Dine-in';
    return {
        channel,
        channel_label: chLabel,
        start_date: startDate,
        end_date: endDate,
        rows: res.rows || []
    };
}

async function getItemReportSummary(channel) {
    await ensureItemReportTable();
    const ch = normalizeItemReportChannel(channel);
    const areaFilter = ch === 'swiggy'
        ? `UPPER(TRIM(area)) = 'SWIGGY'`
        : ch === 'zomato'
            ? `UPPER(TRIM(area)) = 'ZOMATO'`
            : `UPPER(TRIM(area)) NOT IN ('SWIGGY', 'ZOMATO')`;

    const res = await pool.query(
        `
        WITH lines AS (
            SELECT id, item_name, report_date, qty, area
            FROM public.item_report_lines
            WHERE ${areaFilter}
        ),
        lines_enriched AS (
            SELECT
                l.item_name,
                l.report_date,
                l.qty,
                l.id,
                dc.dish_cost
            FROM lines l
            LEFT JOIN LATERAL (
                SELECT m.dishcode
                FROM public.dinein_menu m
                WHERE (
                    UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
                    AND (
                        (
                            TRIM(COALESCE(m.online_display_name, '')) <> ''
                            AND LOWER(TRIM(m.online_display_name)) = LOWER(TRIM(l.item_name))
                        )
                        OR LOWER(TRIM(m.dishname)) = LOWER(TRIM(l.item_name))
                        OR public.normalize_pos_item_name(m.online_display_name)
                            = public.normalize_pos_item_name(l.item_name)
                        OR public.normalize_pos_item_name(m.dishname)
                            = public.normalize_pos_item_name(l.item_name)
                    )
                )
                OR (
                    UPPER(TRIM(l.area)) NOT IN ('ZOMATO', 'SWIGGY')
                    AND LOWER(TRIM(m.dishname)) = LOWER(TRIM(l.item_name))
                )
                ORDER BY
                    CASE
                        WHEN UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
                         AND TRIM(COALESCE(m.online_display_name, '')) <> ''
                         AND LOWER(TRIM(m.online_display_name)) = LOWER(TRIM(l.item_name))
                        THEN 0
                        WHEN UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
                         AND TRIM(COALESCE(m.online_display_name, '')) <> ''
                         AND public.normalize_pos_item_name(m.online_display_name)
                             = public.normalize_pos_item_name(l.item_name)
                        THEN 1
                        WHEN UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
                         AND LOWER(TRIM(m.dishname)) = LOWER(TRIM(l.item_name))
                        THEN 2
                        WHEN UPPER(TRIM(l.area)) IN ('ZOMATO', 'SWIGGY')
                         AND public.normalize_pos_item_name(m.dishname)
                             = public.normalize_pos_item_name(l.item_name)
                        THEN 3
                        ELSE 4
                    END,
                    m.version DESC,
                    m.last_updated_at DESC NULLS LAST,
                    m.id DESC
                LIMIT 1
            ) menu ON TRUE
            LEFT JOIN LATERAL (
                SELECT d.dish_cost
                FROM public.dish_cost d
                WHERE UPPER(TRIM(d.dish_code)) = UPPER(TRIM(menu.dishcode))
                  AND TRIM(COALESCE(menu.dishcode, '')) <> ''
                ORDER BY d.last_updated_at DESC NULLS LAST, d.id DESC
                LIMIT 1
            ) dc ON TRUE
        ),
        grouped AS (
            SELECT
                item_name,
                report_date,
                SUM(qty)::numeric AS sum_qty,
                COALESCE(
                    (
                        array_agg(dish_cost ORDER BY qty DESC NULLS LAST, id DESC)
                        FILTER (WHERE dish_cost IS NOT NULL)
                    )[1],
                    0::numeric
                ) AS dish_cost
            FROM lines_enriched
            GROUP BY item_name, report_date
        )
        SELECT
            item_name,
            report_date,
            sum_qty,
            dish_cost,
            ROUND(sum_qty * dish_cost, 4) AS total_dish_cost
        FROM grouped
        ORDER BY report_date DESC, item_name
        `
    );

    const rows = res.rows || [];
    const totals = rows.reduce(
        (acc, r) => {
            acc.sum_qty += Number(r.sum_qty) || 0;
            acc.total_dish_cost += Number(r.total_dish_cost) || 0;
            return acc;
        },
        { sum_qty: 0, total_dish_cost: 0 }
    );

    return {
        channel: ch,
        channel_label: ch === 'swiggy' ? 'Swiggy' : ch === 'zomato' ? 'Zomato' : 'Dine-in',
        rows,
        totals: {
            sum_qty: Math.round(totals.sum_qty * 10000) / 10000,
            total_dish_cost: Math.round(totals.total_dish_cost * 10000) / 10000
        }
    };
}

async function listItemReportLines(opts) {
    opts = opts || {};
    const limit = Math.min(Math.max(Number(opts.limit) || 500, 1), 5000);
    const offset = Math.max(Number(opts.offset) || 0, 0);
    const status = String(opts.status || '').trim().toLowerCase();
    const startDate = String(opts.startDate || '').trim().slice(0, 10);
    const endDate = String(opts.endDate || '').trim().slice(0, 10);
    const parts = [];
    const params = [];
    if (status === 'success') {
        parts.push(`LOWER(TRIM(COALESCE(status, ''))) = 'success'`);
    } else if (status === 'other' || status === 'not_success' || status === 'non_success') {
        parts.push(`LOWER(TRIM(COALESCE(status, ''))) <> 'success'`);
    }
    if (/^\d{4}-\d{2}-\d{2}$/.test(startDate)) {
        params.push(startDate);
        parts.push(`report_date >= $${params.length}::date`);
    }
    if (/^\d{4}-\d{2}-\d{2}$/.test(endDate)) {
        params.push(endDate);
        parts.push(`report_date <= $${params.length}::date`);
    }
    const where = parts.length ? `WHERE ${parts.join(' AND ')}` : '';
    await ensureItemReportTable();
    const listParams = params.concat([limit, offset]);
    const limitIdx = params.length + 1;
    const offsetIdx = params.length + 2;
    const res = await pool.query(
        `
        SELECT id, report_date::text AS report_date, invoice_no, item_name, area, qty,
               event_timestamp, payment_type, order_type, price, category, status,
               created_at, last_updated_at
        FROM public.item_report_lines
        ${where}
        ORDER BY report_date DESC, invoice_no DESC, id DESC
        LIMIT $${limitIdx} OFFSET $${offsetIdx}
        `,
        listParams
    );
    const dateWhere = [];
    const dateParams = [];
    if (/^\d{4}-\d{2}-\d{2}$/.test(startDate)) {
        dateParams.push(startDate);
        dateWhere.push(`report_date >= $${dateParams.length}::date`);
    }
    if (/^\d{4}-\d{2}-\d{2}$/.test(endDate)) {
        dateParams.push(endDate);
        dateWhere.push(`report_date <= $${dateParams.length}::date`);
    }
    const dw = dateWhere.length ? `WHERE ${dateWhere.join(' AND ')}` : '';
    const dwAnd = dateWhere.length ? ` AND ${dateWhere.join(' AND ')}` : '';
    const countRes = await pool.query(
        `SELECT
            (SELECT COUNT(*)::int FROM public.item_report_lines ${dw}) AS total,
            (SELECT COUNT(*)::int FROM public.item_report_lines
             WHERE LOWER(TRIM(COALESCE(status, ''))) = 'success'${dwAnd}) AS success_total,
            (SELECT COUNT(*)::int FROM public.item_report_lines
             WHERE LOWER(TRIM(COALESCE(status, ''))) <> 'success'${dwAnd}) AS other_total,
            (SELECT COUNT(*)::int FROM public.item_report_staging) AS staging_total`,
        dateParams
    );
    const counts = countRes.rows[0] || {};
    const filteredTotal = status === 'success'
        ? counts.success_total
        : (status === 'other' || status === 'not_success' || status === 'non_success')
            ? counts.other_total
            : counts.total;
    return {
        rows: res.rows,
        total: filteredTotal || 0,
        all_total: counts.total || 0,
        success_total: counts.success_total || 0,
        other_total: counts.other_total || 0,
        staging_total: counts.staging_total || 0,
        startDate: startDate || null,
        endDate: endDate || null
    };
}

/** Rack/storage per pg_no from raw_materials_storage (scoop-ScoopConfig Rack). */
async function listRawMaterialsStorage() {
    const res = await pool.query(
        `SELECT pg_no, storage, source
         FROM public.raw_materials_storage
         ORDER BY storage NULLS LAST`
    );
    return res.rows || [];
}

module.exports = {
    saveOrder,
    loadOrderByBillNo,
    listOrdersByDate,
    listInventoryOutByDate,
    loadInventoryOutById,
    deleteInventoryOutById,
    saveInventoryOut,
    saveRecipe,
    saveDishes,
    saveRawMaterials,
    listRawMaterialScoopNameGroups,
    upsertRawMaterialSelectedScoop,
    saveRawMaterialScoopNameSelections,
    saveScoopConfig,
    loadScoopConfig,
    loadScoopConfigByDishCode,
    fetchStaticData,
    runQuery,
    fetchCurrentStockByPgno,
    upsertRawMaterialsCostFromOrders,
    upsertDishCostFromStaging,
    waitForDb,
    applyAppRoles: () => applyAppRoles((sql) => pool.query(sql)),
    runSeedData,
    getDbInfo,
    checkDbConnection,
    pgClientEnv,
    recreateDatabaseFromDump,
    loadRecipeByDish,
    loadRecipeByDishcode,
    runRecipeCostForDish,
    runDishCostValidation,
    calculateAllDishCostsToStaging,
    recalculateChangedDishCostsToStaging,
    calculateDishCostToStagingForDish,
    listDishCostLines,
    runRawMaterialEstimator,
    listDishesForCostCalculation,
    ensureItemReportTable,
    upsertItemReportLines,
    listItemReportLines,
    getItemReportSummary,
    getItemReportAnalysis,
    getItemReportDateBounds,
    listRawMaterialsStorage
};