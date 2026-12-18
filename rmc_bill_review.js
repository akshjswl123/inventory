'use strict';

const RmcBillReview = (function () {
    const C = SavedSqlAnalysesClient;
    const SQL_PATH = '/scripts/useful_queries/raw_materials_cost_line_detail.sql';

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

    function patchFilterParams(sql, opts) {
        const billno = sqlTextParam(opts.billno);
        const pgno = sqlTextParam(opts.pgno);
        const activeOnly = opts.activeOnly ? 'true' : 'false';
        const block = `WITH filter_params AS (
    SELECT
        ${billno} AS billno,
        ${pgno} AS pgno,
        NULL::text AS itemname,
        ${activeOnly} AS active_only
),`;
        return sql.replace(/WITH filter_params AS \([\s\S]*?\),\s*\n/, block + '\n');
    }

    /** Always YYYY-MM-DD for URLs and date inputs (never full ISO / timezone strings). */
    function toBillDateOnly(value) {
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

    function buildFixBillHref(row) {
        const billno = row.billno != null ? String(row.billno).trim() : '';
        const dt = toBillDateOnly(row.bill_dt);
        const pgNo = row.pgNo != null ? String(row.pgNo).trim() : '';
        if (!billno || !dt) return '';
        const params = new URLSearchParams({ tab: 'in', billNo: billno, dt });
        if (pgNo) params.set('pgNo', pgNo);
        return 'index.html?' + params.toString();
    }

    function truthyJoinOk(value) {
        if (value === true || value === 't' || value === 'true' || value === 1) return true;
        if (value === false || value === 'f' || value === 'false' || value === 0) return false;
        return Boolean(value);
    }

    function numOrNull(v) {
        if (v == null || v === '') return null;
        const n = Number(v);
        return Number.isFinite(n) ? n : null;
    }

    function storedRateForRow(row) {
        const col = row.rate_column != null ? String(row.rate_column).trim() : '';
        if (col === 'ratepergram') return numOrNull(row.stored_ratepergram);
        if (col === 'rateperml') return numOrNull(row.stored_rateperml);
        if (col === 'rateperpiece') return numOrNull(row.stored_rateperpiece);
        return null;
    }

    function ratesDiffer(a, b) {
        if (a == null && b == null) return false;
        if (a == null || b == null) return true;
        return Math.abs(a - b) > 0.0001;
    }

    function isProblemRow(row) {
        if (!truthyJoinOk(row.scoop_join_ok)) return true;
        const calc = numOrNull(row.calc_rate);
        if (calc == null && row.itemtotal != null && numOrNull(row.qty) > 0) return true;
        const stored = storedRateForRow(row);
        if (calc != null && stored != null && ratesDiffer(calc, stored)) return true;
        return false;
    }

    function filterRows(rows, problemsOnly) {
        if (!problemsOnly) return rows.slice();
        return rows.filter(isProblemRow);
    }

    function pickDisplayColumns(allColumns) {
        const preferred = [
            'fix_bill',
            'pgNo',
            'purchase_itemname',
            'scoop_used_on_bill',
            'line_rate',
            'factor',
            'stored_ratepergram',
            'stored_rateperml',
            'stored_rateperpiece',
            'qty',
            'itemtotal',
            'calc_rate',
            'rate_column',
            'units_per_scoop',
            'Active',
            'scoop_join_ok',
            'bill_dt',
            'billno',
            'vendor',
            'stored_based_on_billno'
        ];
        const set = new Set(allColumns);
        const cols = ['fix_bill'];
        preferred.forEach((c) => {
            if (c !== 'fix_bill' && set.has(c)) cols.push(c);
        });
        allColumns.forEach((c) => {
            if (!cols.includes(c)) cols.push(c);
        });
        return cols;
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
                    if (c === 'fix_bill') {
                        const href = buildFixBillHref(row);
                        if (!href) return '<td></td>';
                        return (
                            '<td><a class="fix-link" href="' +
                            C.esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix bill</a></td>'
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
        if (!res.ok) throw new Error('Failed to load SQL (' + res.status + '). Open this page from the app server.');
        return res.text();
    }

    async function run() {
        const billno = document.getElementById('filterBillno')?.value || '';
        const pgno = document.getElementById('filterPgno')?.value || '';
        const activeOnly = Boolean(document.getElementById('filterActiveOnly')?.checked);
        const problemsOnly = Boolean(document.getElementById('filterProblemsOnly')?.checked);

        setStatus('Loading SQL…', '');
        C.showErr(document.getElementById('resultError'), '');
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastExport = null;

        const t0 = Date.now();
        try {
            let sql = await loadSqlTemplate();
            sql = patchFilterParams(sql, { billno, pgno, activeOnly });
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
            const elapsed = Date.now() - t0;
            const extra =
                problemsOnly && totalFromDb !== rows.length
                    ? ` (${rows.length} shown of ${totalFromDb} from DB)`
                    : '';
            setStatus(
                `${rows.length} row${rows.length !== 1 ? 's' : ''} in ${elapsed}ms${extra}. Fix bill opens Inventory In in a new tab.`,
                'ok'
            );

            const exportCols = pickDisplayColumns(columns);
            const exportRows = rows.map((row) => {
                const copy = { ...row };
                copy.fix_bill = buildFixBillHref(row);
                return copy;
            });
            lastExport = { columns: exportCols, rows: exportRows };
            if (exportBtn) exportBtn.disabled = !exportRows.length;
        } catch (e) {
            const errEl = document.getElementById('resultError');
            C.showErr(errEl, e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
        }
    }

    function exportCsv() {
        if (!lastExport || !lastExport.columns.length) {
            alert('Run the query first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastExport.columns, lastExport.rows, `rmc_bill_review_${stamp}.csv`);
    }

    function init() {
        C.initApiBar();
        document.getElementById('connectBtn')?.addEventListener('click', () => {
            C.saveApiBase();
            setStatus('API base saved.', 'ok');
        });
        document.getElementById('runBtn')?.addEventListener('click', () => run());
        document.getElementById('exportCsvBtn')?.addEventListener('click', () => exportCsv());
    }

    document.addEventListener('DOMContentLoaded', init);
    return { run };
})();

globalThis.RmcBillReview = RmcBillReview;