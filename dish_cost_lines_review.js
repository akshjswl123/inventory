'use strict';

const DishCostLinesReview = (function () {
    function esc(v) {
        return String(v == null ? '' : v)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    function setStatus(text, kind) {
        const el = document.getElementById('statusMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function showErr(msg) {
        const el = document.getElementById('resultError');
        if (!el) return;
        if (!msg) {
            el.style.display = 'none';
            el.textContent = '';
            el.className = '';
            return;
        }
        el.style.display = 'block';
        el.className = 'is-err';
        el.textContent = msg;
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
        const billno = String(row.billno || '').trim();
        if (!billno) return '';
        const dt = toBillDateOnly(row.bill_dt);
        const pgNo = String(row.pgNo_or_dishCode || '').trim();
        const kind = String(row.line_kind || '').toLowerCase();
        const params = new URLSearchParams({ tab: 'in', billNo: billno });
        if (dt) params.set('dt', dt);
        if (pgNo && kind === 'raw') params.set('pgNo', pgNo);
        return 'index.html?' + params.toString();
    }

    function isProblemRow(row) {
        if (String(row.row_kind || '').toLowerCase() === 'dish_total') {
            const inc = row.incomplete;
            return inc === true || inc === 't' || String(inc).toLowerCase() === 'true';
        }
        return row.line_cost == null || String(row.line_cost).trim() === '';
    }

    function pickDisplayColumns(allColumns) {
        const preferred = [
            'fix_bill',
            'dish_code',
            'dishname',
            'row_kind',
            'itemname',
            'pgNo_or_dishCode',
            'receipescoop',
            'line_cost',
            'billno',
            'bill_dt',
            'scoop_source',
            'cost_calculation',
            'incomplete',
            'dish_cost_version'
        ];
        const set = new Set(allColumns || []);
        const cols = ['fix_bill'];
        preferred.forEach((c) => {
            if (c !== 'fix_bill' && set.has(c)) cols.push(c);
        });
        (allColumns || []).forEach((c) => {
            if (!cols.includes(c)) cols.push(c);
        });
        return cols;
    }

    function renderTable(columns, rows) {
        const tableEl = document.getElementById('resultTable');
        if (!tableEl) return;
        tableEl.innerHTML = '';
        const displayCols = pickDisplayColumns(columns);
        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' + displayCols.map((c) => '<th>' + esc(c) + '</th>').join('') + '</tr>';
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
                            esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix bill</a></td>'
                        );
                    }
                    return '<td>' + esc(row[c] == null ? '' : row[c]) + '</td>';
                })
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
    }

    async function run() {
        const dishcode = document.getElementById('filterDishcode')?.value || '';
        const problemsOnly = Boolean(document.getElementById('filterProblemsOnly')?.checked);
        showErr('');
        setStatus('Loading…', '');
        const t0 = Date.now();
        try {
            const params = new URLSearchParams();
            if (dishcode.trim()) params.set('dishcode', dishcode.trim());
            const res = await fetch('/api/dish-cost/lines?' + params.toString());
            const data = await res.json().catch(() => ({}));
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            const columns = data.columns || [];
            let rows = data.rows || [];
            const total = rows.length;
            if (problemsOnly) rows = rows.filter(isProblemRow);
            renderTable(columns, rows);
            setStatus(
                rows.length + ' row(s) in ' + (Date.now() - t0) + 'ms'
                    + (problemsOnly && total !== rows.length ? ' (' + rows.length + ' of ' + total + ')' : '')
                    + '. Fix bill opens Inventory In.',
                'ok'
            );
        } catch (e) {
            showErr(e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
        }
    }

    function init() {
        document.getElementById('runBtn')?.addEventListener('click', () => run());
        run();
    }

    document.addEventListener('DOMContentLoaded', init);
    return { run };
})();

globalThis.DishCostLinesReview = DishCostLinesReview;
