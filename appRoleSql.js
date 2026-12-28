'use strict';

const fs = require('fs');
const path = require('path');

const APP_ROLE_SQL = fs.readFileSync(
    path.join(__dirname, 'scripts', '00_app_role.sql'),
    'utf8'
);

function quoteTableName(name) {
    if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(name)) {
        throw new Error(`Invalid table name for apply_app_table_role: ${name}`);
    }
    return `'${name}'`;
}

/** DDL for CREATE TABLE … plus role grants from 00_app_role.sql (no per-table GRANT poc). */
function withAppRoleEnsure(tableSql, ...tableNames) {
    const calls = tableNames
        .map((n) => `SELECT public.apply_app_table_role(${quoteTableName(n)});`)
        .join('\n');
    return `${APP_ROLE_SQL}\n${tableSql}\n${calls}`;
}

async function applyAppRoles(query) {
    await query(APP_ROLE_SQL);
    await query('SELECT public.apply_app_roles()');
}

module.exports = {
    APP_ROLE_SQL,
    withAppRoleEnsure,
    applyAppRoles
};
