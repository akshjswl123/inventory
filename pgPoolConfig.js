'use strict';

/**
 * Shared node-pg pool options from env (local Docker, host, or Neon).
 * Set PGSSLMODE=require (or PGSSL=true) for Neon / managed Postgres.
 * Optional: DATABASE_URL or PG_CONNECTION_STRING instead of PGHOST/PGUSER/...
 */
function dbEnv() {
    return {
        host: process.env.PGHOST || 'localhost',
        port: Number(process.env.PGPORT) || 5432,
        database: process.env.PGDATABASE || 'poc',
        user: process.env.PGUSER || 'poc',
        password: process.env.PGPASSWORD || 'poc_secret',
        maintenanceDatabase: process.env.PGMAINTDATABASE || 'postgres'
    };
}

function sslOptionsFromEnv() {
    const explicit = (process.env.PGSSL || '').trim().toLowerCase();
    if (explicit === '1' || explicit === 'true' || explicit === 'yes') {
        return { rejectUnauthorized: true };
    }
    const mode = (process.env.PGSSLMODE || '').trim().toLowerCase();
    if (mode === 'disable' || mode === 'allow' || mode === 'prefer') {
        return undefined;
    }
    if (mode === 'require' || mode === 'verify-ca' || mode === 'verify-full') {
        return { rejectUnauthorized: true };
    }
    const host = (process.env.PGHOST || '').toLowerCase();
    const url = (process.env.DATABASE_URL || process.env.PG_CONNECTION_STRING || '').toLowerCase();
    if (host.includes('neon.tech') || url.includes('neon.tech')) {
        return { rejectUnauthorized: true };
    }
    return undefined;
}

function createPoolConfig() {
    const connUrl = process.env.DATABASE_URL || process.env.PG_CONNECTION_STRING;
    const ssl = sslOptionsFromEnv();
    if (connUrl && String(connUrl).trim()) {
        const cfg = { connectionString: String(connUrl).trim() };
        if (ssl) cfg.ssl = ssl;
        return cfg;
    }
    const env = dbEnv();
    const cfg = {
        host: env.host,
        port: env.port,
        database: env.database,
        user: env.user,
        password: env.password
    };
    if (ssl) cfg.ssl = ssl;
    return cfg;
}

function createPgPool(Pool) {
    return new Pool(createPoolConfig());
}

module.exports = {
    dbEnv,
    sslOptionsFromEnv,
    createPoolConfig,
    createPgPool
};