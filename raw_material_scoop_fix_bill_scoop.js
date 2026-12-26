'use strict';

const ScoopFixBillReview = (function () {
    const C = SavedSqlAnalysesClient;
    const SQL_PATH = '/scripts/useful_queries/order_items_v2_scoop_in_gaps.sql';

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
        const problemsOnly = opts.problemsOnly ? 'true' : 'false';
        const block = `WITH filter_params AS (
    SELECT
        ${billno} AS billno,
        ${pgno} AS pgno,
        ${problemsOnly} AS problems_only
),`;
        return sql.replace(/WITH filter_params AS \([\s\S]*?\),\s*\n/, block + '\n');
    }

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

    function isProblemRow(row) {
        return Boolean(row.gap_reason);
    }

    function filterRows(rows, problemsOnly) {
        if (!problemsOnly) return rows.slice();
        return rows.filter(isProblemRow);
    }

    function pickDisplayColumns(allColumns) {
        const preferred = [
            'fix_bill',
            'billno',
            'bill_dt',
            'vendor',
            'pgNo',
            'purchase_itemname',
            'scoop_used_on_bill',
            'parsed_core_key',
            'v2_active_core_keys',
            'gap_reason',
            'has_raw_materials_in',
            'qty',
            'itemtotal',
            'scoop_catalog_name',
            'v2_scoop_id',
            'order_item_id'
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

    function renderBillSummary(rows) {
        const el = document.getElementById('billSummary');
        if (!el) return;
        const byBill = new Map();
        rows.forEach((row) => {
            if (!isProblemRow(row)) return;
            const billno = row.billno != null ? String(row.billno).trim() : '';
            const dt = toBillDateOnly(row.bill_dt);
            const key = billno + '|' + dt;
            if (!byBill.has(key)) {
                byBill.set(key, { billno, dt, vendor: row.vendor, lines: 0, href: buildFixBillHref(row) });
            }
            byBill.get(key).lines += 1;
        });
        if (!byBill.size) {
            el.innerHTML = '';
            return;
        }
        const parts = [];
        byBill.forEach((b) => {
            const label = (b.billno || '?') + ' · ' + (b.dt || '?') +
                (b.vendor ? ' · ' + b.vendor : '') +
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
        el.innerHTML = '<strong>Bills with gaps:</strong> ' + parts.join(' · ');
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
        if (!res.ok) {
            throw new Error('Failed to load SQL (' + res.status + '). Open this page from the app server.');
        }
        return res.text();
    }

    async function run() {
        const billno = document.getElementById('filterBillno')?.value || '';
        const pgno = document.getElementById('filterPgno')?.value || '';
        const problemsOnly = Boolean(document.getElementById('filterProblemsOnly')?.checked);

        setStatus('Loading SQL…', '');
        C.showErr(document.getElementById('resultError'), '');
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastExport = null;
        renderBillSummary([]);

        const t0 = Date.now();
        try {
            let sql = await loadSqlTemplate();
            sql = patchFilterParams(sql, { billno, pgno, problemsOnly });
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
            renderBillSummary(rows);

            const distinctBills = new Set(
                rows.filter(isProblemRow).map((r) => String(r.billno) + '|' + toBillDateOnly(r.bill_dt))
            ).size;

            const elapsed = Date.now() - t0;
            const extra =
                problemsOnly && totalFromDb !== rows.length
                    ? ` (${rows.length} shown of ${totalFromDb} from DB)`
                    : '';
            setStatus(
                `${rows.length} line${rows.length !== 1 ? 's' : ''}, ` +
                `${distinctBills} bill${distinctBills !== 1 ? 's' : ''} with gaps — ${elapsed}ms${extra}.`,
                rows.length ? 'ok' : 'ok'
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
            C.showErr(document.getElementById('resultError'), e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
            renderBillSummary([]);
        }
    }

    function exportCsv() {
        if (!lastExport || !lastExport.columns.length) {
            alert('Run the query first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastExport.columns, lastExport.rows, `scoop_v2_bill_gaps_${stamp}.csv`);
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

globalThis.ScoopFixBillReview = ScoopFixBillReview;