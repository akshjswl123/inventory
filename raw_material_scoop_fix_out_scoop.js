'use strict';

const ScoopFixOutReview = (function () {
    const C = SavedSqlAnalysesClient;
    const SQL_PATH = '/scripts/useful_queries/inventory_out_v2_scoop_out_gaps.sql';

    /** @type {{ columns: string[], rows: object[] }|null} */
    let lastExport = null;

    function setStatus(text, kind) {
        const el = document.getElementById('statusMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function sqlTextParam(value) {
        const t = value != null ? String(value).trim() : '';
        if (!t) return 'NULL::text';
        return "'" + t.replace(/'/g, "''") + "'::text";
    }

    function sqlDateParam(value) {
        const d = toDateOnly(value);
        if (!d) return 'NULL::date';
        return "'" + d.replace(/'/g, "''") + "'::date";
    }

    function sqlBigintParam(value) {
        const t = value != null ? String(value).trim() : '';
        if (!t || !/^\d+$/.test(t)) return 'NULL::bigint';
        return t + '::bigint';
    }

    function patchFilterParams(sql, opts) {
        const dt = sqlDateParam(opts.dt);
        const category = sqlTextParam(opts.category);
        const pgno = sqlTextParam(opts.pgno);
        const inventoryOutId = sqlBigintParam(opts.outId);
        const problemsOnly = opts.problemsOnly ? 'true' : 'false';
        const block = `WITH filter_params AS (
    SELECT
        ${dt} AS dt,
        ${category} AS category,
        ${pgno} AS pgno,
        ${inventoryOutId} AS inventory_out_id,
        ${problemsOnly} AS problems_only
),`;
        return sql.replace(/WITH filter_params AS \([\s\S]*?\),\s*\n/, block + '\n');
    }

    function toDateOnly(value) {
        if (value == null || value === '') return '';
        if (value instanceof Date && !Number.isNaN(value.getTime())) {
            return value.toISOString().slice(0, 10);
        }
        const s = String(value).trim();
        const m = s.match(/(19|20)\d{2}-\d{2}-\d{2}/);
        if (m) return m[0];
        const d = new Date(s);
        if (!Number.isNaN(d.getTime())) return d.toISOString().slice(0, 10);
        return '';
    }

    function buildFixOutHref(row) {
        const outId = row.inventory_out_id != null ? String(row.inventory_out_id).trim() : '';
        const dt = toDateOnly(row.out_dt);
        const category = row.category != null ? String(row.category).trim() : '';
        const pgNo = row.pgNo != null ? String(row.pgNo).trim() : '';
        if (!outId) return '';
        const params = new URLSearchParams({ tab: 'out', outId });
        if (dt) params.set('dt', dt);
        if (category) params.set('category', category);
        if (pgNo) params.set('pgNo', pgNo);
        return 'index.html?' + params.toString();
    }

    function isProblemRow(row) {
        return Boolean(row.gap_reason);
    }

    function filterRows(rows, problemsOnly) {
        if (!problemsOnly) return rows.slice();
        return rows.filter(isProblemRow);
    }

    function pickDisplayColumns(allColumns) {
        const preferred = [
            'fix_out',
            'inventory_out_id',
            'out_dt',
            'out_tm',
            'category',
            'pgNo',
            'itemname',
            'scoop_used_on_out',
            'parsed_core_key',
            'v2_active_core_keys',
            'gap_reason',
            'has_raw_materials_out',
            'qty',
            'scoop_catalog_name',
            'v2_scoop_id',
            'inventory_out_item_id'
        ];
        const set = new Set(allColumns);
        const cols = ['fix_out'];
        preferred.forEach((c) => {
            if (c !== 'fix_out' && set.has(c)) cols.push(c);
        });
        allColumns.forEach((c) => {
            if (!cols.includes(c)) cols.push(c);
        });
        return cols;
    }

    function renderOutSummary(rows) {
        const el = document.getElementById('outSummary');
        if (!el) return;
        const byOut = new Map();
        rows.forEach((row) => {
            if (!isProblemRow(row)) return;
            const id = row.inventory_out_id != null ? String(row.inventory_out_id).trim() : '';
            const dt = toDateOnly(row.out_dt);
            const key = id + '|' + dt;
            if (!byOut.has(key)) {
                byOut.set(key, {
                    id,
                    dt,
                    category: row.category,
                    lines: 0,
                    href: buildFixOutHref(row)
                });
            }
            byOut.get(key).lines += 1;
        });
        if (!byOut.size) {
            el.innerHTML = '';
            return;
        }
        const parts = [];
        byOut.forEach((b) => {
            const label = '#' + (b.id || '?') + ' · ' + (b.dt || '?') +
                (b.category ? ' · ' + b.category : '') +
                ' (' + b.lines + ' problem line' + (b.lines !== 1 ? 's' : '') + ')';
            if (b.href) {
                parts.push(
                    '<a href="' + C.esc(b.href) + '" target="_blank" rel="noopener noreferrer">' +
                    C.esc(label) + '</a>'
                );
            } else {
                parts.push(C.esc(label));
            }
        });
        el.innerHTML = '<strong>Out entries with gaps:</strong> ' + parts.join(' · ');
    }

    function renderTable(columns, rows) {
        const tableEl = document.getElementById('resultTable');
        const errEl = document.getElementById('resultError');
        C.showErr(errEl, '');
        if (!tableEl) return;
        tableEl.innerHTML = '';

        const displayCols = pickDisplayColumns(columns);
        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' + displayCols.map((c) => '<th>' + C.esc(c) + '</th>').join('') + '</tr>';
        tableEl.appendChild(thead);

        const tbody = document.createElement('tbody');
        rows.forEach((row) => {
            const tr = document.createElement('tr');
            if (isProblemRow(row)) tr.classList.add('row-problem');
            tr.innerHTML = displayCols
                .map((c) => {
                    if (c === 'fix_out') {
                        const href = buildFixOutHref(row);
                        if (!href) return '<td></td>';
                        return (
                            '<td><a class="fix-link" href="' +
                            C.esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix out</a></td>'
                        );
                    }
                    return '<td>' + C.esc(row[c] == null ? '' : row[c]) + '</td>';
                })
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
    }

    async function loadSqlTemplate() {
        const res = await fetch(C.url(SQL_PATH));
        if (!res.ok) {
            throw new Error('Failed to load SQL (' + res.status + '). Open this page from the app server.');
        }
        return res.text();
    }

    async function run() {
        const dt = document.getElementById('filterDt')?.value || '';
        const category = document.getElementById('filterCategory')?.value || '';
        const pgno = document.getElementById('filterPgno')?.value || '';
        const outId = document.getElementById('filterOutId')?.value || '';
        const problemsOnly = Boolean(document.getElementById('filterProblemsOnly')?.checked);

        setStatus('Loading SQL…', '');
        C.showErr(document.getElementById('resultError'), '');
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastExport = null;
        renderOutSummary([]);

        const t0 = Date.now();
        try {
            let sql = await loadSqlTemplate();
            sql = patchFilterParams(sql, { dt, category, pgno, outId, problemsOnly });
            setStatus('Running query…', '');
            const res = await fetch(C.url('/api/query'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ sql })
            });
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);

            const columns = data.columns || [];
            let rows = data.rows || [];
            const totalFromDb = rows.length;
            rows = filterRows(rows, problemsOnly);

            renderTable(columns, rows);
            renderOutSummary(rows);

            const distinctOut = new Set(
                rows.filter(isProblemRow).map((r) => String(r.inventory_out_id))
            ).size;

            const elapsed = Date.now() - t0;
            const extra =
                problemsOnly && totalFromDb !== rows.length
                    ? ` (${rows.length} shown of ${totalFromDb} from DB)`
                    : '';
            setStatus(
                `${rows.length} line${rows.length !== 1 ? 's' : ''}, ` +
                `${distinctOut} out record${distinctOut !== 1 ? 's' : ''} with gaps — ${elapsed}ms${extra}.`,
                rows.length ? 'ok' : 'ok'
            );

            const exportCols = pickDisplayColumns(columns);
            const exportRows = rows.map((row) => {
                const copy = { ...row };
                copy.fix_out = buildFixOutHref(row);
                return copy;
            });
            lastExport = { columns: exportCols, rows: exportRows };
            if (exportBtn) exportBtn.disabled = !exportRows.length;
        } catch (e) {
            C.showErr(document.getElementById('resultError'), e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
            renderOutSummary([]);
        }
    }

    function exportCsv() {
        if (!lastExport || !lastExport.columns.length) {
            alert('Run the query first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastExport.columns, lastExport.rows, `scoop_v2_out_gaps_${stamp}.csv`);
    }

    function init() {
        C.initApiBar();
        document.getElementById('connectBtn')?.addEventListener('click', () => {
            C.saveApiBase();
            setStatus('API base saved.', 'ok');
        });
        document.getElementById('runBtn')?.addEventListener('click', () => run());
        document.getElementById('exportCsvBtn')?.addEventListener('click', () => exportCsv());
        run();
    }

    document.addEventListener('DOMContentLoaded', init);
    return { run };
})();

globalThis.ScoopFixOutReview = ScoopFixOutReview;