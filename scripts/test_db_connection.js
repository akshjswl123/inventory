#!/usr/bin/env node
'use strict';

const path = require('path');
const fs = require('fs');
const { Pool } = require('pg');
const { createPoolConfig, dbEnv } = require('../pgPoolConfig');

function loadDotEnv() {
    const envPath = path.join(__dirname, '..', '.env1');
    if (!fs.existsSync(envPath)) return;
    for (const line of fs.readFileSync(envPath, 'utf8').split('\n')) {
        const trimmed = line.trim();
        if (!trimmed || trimmed.startsWith('#')) continue;
        const eq = trimmed.indexOf('=');
        if (eq <= 0) continue;
        const key = trimmed.slice(0, eq).trim();
        let val = trimmed.slice(eq + 1).trim();
        if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
            val = val.slice(1, -1);
        }
        if (process.env[key] === undefined) process.env[key] = val;
    }
}

async function main() {
    loadDotEnv();
    if (!process.env.PGPASSWORD && process.env.MCP_READER_PASSWORD && process.env.PGUSER === 'mcp_reader') {
        process.env.PGPASSWORD = process.env.MCP_READER_PASSWORD;
    }
    const cfg = dbEnv();
    if (!cfg.password) {
        console.error('PGPASSWORD (or MCP_READER_PASSWORD for mcp_reader) is not set in .env1');
        process.exit(1);
    }
    const pool = new Pool(createPoolConfig());
    try {
        const res = await pool.query(
            'SELECT current_database() AS db, current_user AS usr, version() AS version'
        );
        const row = res.rows[0];
        console.log('OK — connected');
        console.log('  host:', cfg.host);
        console.log('  database:', row.db);
        console.log('  user:', row.usr);
        console.log('  ssl:', Boolean(require('../pgPoolConfig').sslOptionsFromEnv()));
        console.log('  server:', String(row.version).split('\n')[0]);
    } catch (e) {
        console.error('FAILED —', e.message);
        console.error('  host:', cfg.host, 'db:', cfg.database, 'user:', cfg.user);
        process.exit(1);
    } finally {
        await pool.end();
    }
}

main();