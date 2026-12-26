'use strict';

const CurrentStockPage = (function () {
    const C = SavedSqlAnalysesClient;
    const SQL_PATH = '/scripts/useful_queries/current_stock_with_cost.sql';
    const LEDGER_SQL_PATH = '/scripts/useful_queries/current_stock_pg_ledger.sql';
    const KITCHEN_SQL_PATH = '/scripts/useful_queries/kitchen_stock_with_cost.sql';

    /** @type {{ columns: string[], rows: object[] }|null} */
    let lastExport = null;
    /** @type {object[]} */
    let listRows = [];
    /** @type {{ columns: string[], rows: object[], pgNo: string }|null} */
    let lastLedger = null;
    /** @type {{ columns: string[], rows: object[] }|null} */
    let lastKitchenExport = null;
    let kitchenLoaded = false;
    let selectedPgNo = '';
    /** @type {string[]} */
    let storeColumns = [];
    /** @type {object[]} */
    let kitchenRows = [];
    /** @type {string[]} */
    let kitchenColumns = [];
    let storeSort = { col: 'line_value_inr', dir: 'desc' };
    let kitchenSort = { col: 'line_value_inr', dir: 'desc' };
    const SORTABLE_COLS = ['line_value_inr', 'pgNo', 'rate_per_unit'];

    function setStatus(text, kind) {
        const el = document.getElementById('statusMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function setDetailStatus(text, kind) {
        const el = document.getElementById('detailStatus');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function sqlTextParam(value) {
        const t = value != null ? String(value).trim() : '';
        if (!t) return 'NULL::text';
        return "'" + t.replace(/'/g, "''") + "'::text";
    }

    function patchLedgerPgno(sql, pgno) {
        const block = `WITH filter_params AS (
    SELECT
        ${sqlTextParam(pgno)} AS pgno
),`;
        return sql.replace(/WITH filter_params AS \([\s\S]*?\),\s*\n/, block + '\n');
    }

    function toBillDateOnly(value) {
        if (value == null || value === '') return '';
        if (value instanceof Date && !Number.isNaN(value.getTime())) {
            const m = String(value).match(/(19|20)\d{2}-\d{2}-\d{2}/);
            if (m) return m[0];
            return value.toISOString().slice(0, 10);
        }
        const s = String(value).trim();
        const m = s.match(/(19|20)\d{2}-\d{2}-\d{2}/);
        if (m) return m[0];
        const d = new Date(s);
        if (!Number.isNaN(d.getTime())) return d.toISOString().slice(0, 10);
        return '';
    }

    function rowPgNo(row) {
        return String(row.pgNo != null ? row.pgNo : row.pgno || '').trim();
    }

    function buildFixBillHref(row) {
        if (row.link && /^index\.html\?/i.test(String(row.link).trim())) {
            return String(row.link).trim();
        }
        const billno = row.billno != null ? String(row.billno).trim() : '';
        const dt = toBillDateOnly(row.bill_dt);
        const pgNo = rowPgNo(row);
        if (!billno || !dt) return '';
        if (/^(recipe|initail)$/i.test(billno)) return '';
        const params = new URLSearchParams({ tab: 'in', billNo: billno, dt });
        if (pgNo) params.set('pgNo', pgNo);
        return 'index.html?' + params.toString();
    }

    function pickDisplayColumns(allColumns) {
        const preferred = [
            'details',
            'fix_bill',
            'pgNo',
            'itemnames',
            'destination_unit',
            'qty_in_dest_unit',
            'rate_per_unit',
            'line_value_inr',
            'rate_source',
            'billno',
            'bill_dt',
            'inventory_scoop_wire',
            'current_stock_gm',
            'current_stock_ml',
            'current_stock_piece'
        ];
        const set = new Set(allColumns);
        const cols = ['details', 'fix_bill'];
        preferred.forEach((c) => {
            if (c !== 'details' && c !== 'fix_bill' && set.has(c)) cols.push(c);
        });
        allColumns.forEach((c) => {
            if (c === 'link' && cols.includes('fix_bill')) return;
            if (!cols.includes(c)) cols.push(c);
        });
        return cols;
    }

    function pickKitchenColumns(allColumns) {
        const preferred = [
            'fix_bill',
            'pgNo',
            'itemnames',
            'destination_unit',
            'qty_in_dest_unit',
            'rate_per_unit',
            'line_value_inr',
            'kitchen_baseline_date',
            'rate_source',
            'billno',
            'bill_dt',
            'kitchen_gm',
            'kitchen_ml',
            'kitchen_piece'
        ];
        const set = new Set(allColumns);
        const cols = ['fix_bill'];
        preferred.forEach((c) => {
            if (c !== 'fix_bill' && set.has(c)) cols.push(c);
        });
        allColumns.forEach((c) => {
            if (c === 'link' && cols.includes('fix_bill')) return;
            if (!cols.includes(c)) cols.push(c);
        });
        return cols;
    }

    function isNumericCol(name) {
        return /qty|rate|value|stock|gm|ml|piece|factor|running/i.test(name);
    }

    function num(v) {
        if (v == null || v === '') return 0;
        const n = Number(v);
        return Number.isFinite(n) ? n : 0;
    }

    function fmtNum(v) {
        if (v == null || v === '') return '';
        const n = Number(v);
        if (!Number.isFinite(n)) return String(v);
        return String(n);
    }

    function truthy(value) {
        return value === true || value === 't' || value === 'true' || value === 1 || value === '1';
    }

    function comparePgNo(a, b) {
        const S = globalThis.StockQtyDisplay;
        if (S && typeof S.enhancedOrderByCompare === 'function') {
            return S.enhancedOrderByCompare(a, b);
        }
        return String(a || '').localeCompare(String(b || ''), undefined, {
            numeric: true,
            sensitivity: 'base'
        });
    }

    function compareNum(a, b) {
        const na = a == null || a === '' ? NaN : Number(a);
        const nb = b == null || b === '' ? NaN : Number(b);
        const fa = Number.isFinite(na);
        const fb = Number.isFinite(nb);
        if (!fa && !fb) return 0;
        if (!fa) return 1;
        if (!fb) return -1;
        return na - nb;
    }

    function sortRows(rows, spec) {
        const col = spec && spec.col;
        const dir = spec && spec.dir === 'asc' ? 1 : -1;
        const list = (rows || []).slice();
        list.sort((x, y) => {
            let cmp = 0;
            if (col === 'pgNo') {
                cmp = comparePgNo(rowPgNo(x), rowPgNo(y)) * dir;
            } else if (col === 'line_value_inr' || col === 'rate_per_unit') {
                const na = x[col] == null || x[col] === '' ? NaN : Number(x[col]);
                const nb = y[col] == null || y[col] === '' ? NaN : Number(y[col]);
                const fa = Number.isFinite(na);
                const fb = Number.isFinite(nb);
                if (!fa && !fb) cmp = 0;
                else if (!fa) cmp = 1;
                else if (!fb) cmp = -1;
                else cmp = (na - nb) * dir;
            }
            if (cmp === 0 && col !== 'pgNo') {
                cmp = comparePgNo(rowPgNo(x), rowPgNo(y));
            }
            return cmp;
        });
        return list;
    }

    function sortHeaderLabel(col, spec) {
        if (!SORTABLE_COLS.includes(col)) return C.esc(col);
        let mark = '';
        if (spec && spec.col === col) mark = spec.dir === 'asc' ? ' ▲' : ' ▼';
        return (
            '<button type="button" class="th-sort" data-sort="' +
            C.esc(col) +
            '">' +
            C.esc(col) +
            mark +
            '</button>'
        );
    }

    function cycleSort(spec, col) {
        if (spec.col === col) {
            spec.dir = spec.dir === 'asc' ? 'desc' : 'asc';
            return spec;
        }
        spec.col = col;
        spec.dir = col === 'pgNo' ? 'asc' : 'desc';
        return spec;
    }

    function setStoreExport(rows) {
        const exportCols = pickDisplayColumns(storeColumns);
        lastExport = {
            columns: exportCols,
            rows: (rows || []).map((row) => {
                const copy = { ...row };
                copy.details = rowPgNo(row);
                copy.fix_bill = buildFixBillHref(row);
                return copy;
            })
        };
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = !lastExport.rows.length;
    }

    function setKitchenExport(rows) {
        const exportCols = pickKitchenColumns(kitchenColumns);
        lastKitchenExport = {
            columns: exportCols,
            rows: (rows || []).map((row) => {
                const copy = { ...row };
                copy.fix_bill = buildFixBillHref(row);
                return copy;
            })
        };
        const exportBtn = document.getElementById('exportKitchenCsvBtn');
        if (exportBtn) exportBtn.disabled = !lastKitchenExport.rows.length;
    }

    function renderTable(columns, rows) {
        const tableEl = document.getElementById('resultTable');
        const errEl = document.getElementById('resultError');
        C.showErr(errEl, '');
        if (!tableEl) return;
        tableEl.innerHTML = '';

        const displayCols = pickDisplayColumns(columns);
        const sorted = sortRows(rows, storeSort);
        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' +
            displayCols.map((c) => '<th>' + sortHeaderLabel(c, storeSort) + '</th>').join('') +
            '</tr>';
        tableEl.appendChild(thead);

        const tbody = document.createElement('tbody');
        sorted.forEach((row) => {
            const pg = rowPgNo(row);
            const tr = document.createElement('tr');
            tr.dataset.pgno = pg;
            if (pg && pg === selectedPgNo) tr.classList.add('selected');
            tr.innerHTML = displayCols
                .map((c) => {
                    if (c === 'details') {
                        return (
                            '<td><button type="button" class="mini primary details-btn" data-pgno="' +
                            C.esc(pg) +
                            '">Details</button></td>'
                        );
                    }
                    if (c === 'fix_bill') {
                        const href = buildFixBillHref(row);
                        if (!href) return '<td></td>';
                        return (
                            '<td><a class="fix-link" href="' +
                            C.esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix bill</a></td>'
                        );
                    }
                    const tdClass = isNumericCol(c) ? ' class="num"' : '';
                    return (
                        '<td' +
                        tdClass +
                        '>' +
                        C.esc(row[c] == null ? '' : row[c]) +
                        '</td>'
                    );
                })
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
    }

    function setKitchenStatus(text, kind) {
        const el = document.getElementById('kitchenStatus');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function renderKitchenTable(columns, rows) {
        const tableEl = document.getElementById('kitchenTable');
        const errEl = document.getElementById('kitchenError');
        C.showErr(errEl, '');
        if (!tableEl) return;
        tableEl.innerHTML = '';
        const displayCols = pickKitchenColumns(columns);
        const sorted = sortRows(rows, kitchenSort);
        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' +
            displayCols.map((c) => '<th>' + sortHeaderLabel(c, kitchenSort) + '</th>').join('') +
            '</tr>';
        tableEl.appendChild(thead);
        const tbody = document.createElement('tbody');
        sorted.forEach((row) => {
            const tr = document.createElement('tr');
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
                    const tdClass = isNumericCol(c) ? ' class="num"' : '';
                    return (
                        '<td' +
                        tdClass +
                        '>' +
                        C.esc(row[c] == null ? '' : row[c]) +
                        '</td>'
                    );
                })
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
    }

    function setKitchenOpen(open) {
        const body = document.getElementById('kitchenBody');
        const btn = document.getElementById('kitchenToggle');
        const chev = document.getElementById('kitchenChev');
        if (body) body.hidden = !open;
        if (btn) btn.setAttribute('aria-expanded', open ? 'true' : 'false');
        if (chev) chev.textContent = open ? '▾' : '▸';
    }

    async function loadKitchen() {
        const pgno = String(document.getElementById('filterPgno')?.value || '').trim();
        const nonzero = Boolean(document.getElementById('filterNonzero')?.checked);
        setKitchenStatus('Loading kitchen SQL…', '');
        C.showErr(document.getElementById('kitchenError'), '');
        const exportBtn = document.getElementById('exportKitchenCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastKitchenExport = null;
        const t0 = Date.now();
        try {
            const sql = await loadSql(KITCHEN_SQL_PATH);
            setKitchenStatus('Running kitchen query…', '');
            const data = await postQuery(sql);
            const columns = data.columns || [];
            let rows = data.rows || [];
            const totalFromDb = rows.length;
            if (pgno) rows = rows.filter((r) => rowPgNo(r) === pgno);
            if (nonzero) {
                rows = rows.filter((r) => {
                    const q = Number(r.qty_in_dest_unit);
                    return Number.isFinite(q) && q !== 0;
                });
            }
            kitchenColumns = columns;
            kitchenRows = rows;
            renderKitchenTable(kitchenColumns, kitchenRows);
            setKitchenExport(sortRows(kitchenRows, kitchenSort));
            kitchenLoaded = true;
            const elapsed = Date.now() - t0;
            const extra =
                totalFromDb !== rows.length ? ` (${rows.length} shown of ${totalFromDb})` : '';
            setKitchenStatus(
                `${rows.length} kitchen row${rows.length !== 1 ? 's' : ''} in ${elapsed}ms${extra}. Qty is kitchen baseline only. Click headers to sort.`,
                'ok'
            );
        } catch (e) {
            C.showErr(document.getElementById('kitchenError'), e.message);
            setKitchenStatus(e.message, 'err');
            const tableEl = document.getElementById('kitchenTable');
            if (tableEl) tableEl.innerHTML = '';
        }
    }

    function toggleKitchen() {
        const body = document.getElementById('kitchenBody');
        const open = Boolean(body && body.hidden);
        setKitchenOpen(open);
        if (open && !kitchenLoaded) loadKitchen();
    }

    function exportKitchenCsv() {
        if (!lastKitchenExport || !lastKitchenExport.columns.length) {
            alert('Load kitchen stock first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastKitchenExport.columns, lastKitchenExport.rows, `kitchen_stock_${stamp}.csv`);
    }

    function groupDaily(rows) {
        const map = new Map();
        rows.forEach((row) => {
            const dt = toBillDateOnly(row.event_dt) || '';
            if (!map.has(dt)) {
                map.set(dt, {
                    event_dt: dt,
                    baseline: 0,
                    has_baseline: false,
                    in_qty: 0,
                    out_qty: 0,
                    running_stock: null,
                    counts_in: 0,
                    excluded: 0
                });
            }
            const d = map.get(dt);
            const signed = num(row.dest_qty_signed);
            const counts = truthy(row.counts_in_current);
            if (!counts) d.excluded += 1;
            else d.counts_in += 1;
            if (row.event_kind === 'baseline' && counts) {
                d.baseline = num(row.dest_qty);
                d.has_baseline = true;
            } else if (row.event_kind === 'in' && counts) {
                d.in_qty += signed;
            } else if (row.event_kind === 'out' && counts) {
                d.out_qty += Math.abs(signed);
            }
            if (counts) d.running_stock = row.running_stock;
        });
        return Array.from(map.values());
    }

    function renderDaily(rows) {
        const tableEl = document.getElementById('dailyTable');
        if (!tableEl) return;
        const days = groupDaily(rows);
        if (!days.length) {
            tableEl.innerHTML = '<tbody><tr><td>No dates.</td></tr></tbody>';
            return;
        }
        tableEl.innerHTML =
            '<thead><tr>' +
            ['date', 'baseline (set)', 'in (+)', 'out (−)', 'running', 'excluded lines'].map((h) => '<th>' + h + '</th>').join('') +
            '</tr></thead><tbody>' +
            days
                .map((d) => {
                    return (
                        '<tr>' +
                        '<td>' +
                        C.esc(d.event_dt) +
                        '</td>' +
                        '<td class="num">' +
                        C.esc(d.has_baseline ? fmtNum(d.baseline) : '') +
                        '</td>' +
                        '<td class="num">' +
                        C.esc(d.in_qty ? fmtNum(d.in_qty) : '') +
                        '</td>' +
                        '<td class="num">' +
                        C.esc(d.out_qty ? fmtNum(d.out_qty) : '') +
                        '</td>' +
                        '<td class="num">' +
                        C.esc(d.running_stock == null ? '' : fmtNum(d.running_stock)) +
                        '</td>' +
                        '<td class="num">' +
                        C.esc(d.excluded ? String(d.excluded) : '') +
                        '</td>' +
                        '</tr>'
                    );
                })
                .join('') +
            '</tbody>';
    }

    function renderLedger(rows) {
        const tableEl = document.getElementById('ledgerTable');
        if (!tableEl) return;
        const cols = [
            'event_dt',
            'event_kind',
            'counts_in_current',
            'scoop_qty',
            'scoop_name',
            'dest_qty_signed',
            'running_stock',
            'ref',
            'itemname',
            'link',
            'source_table',
            'notes'
        ];
        tableEl.innerHTML =
            '<thead><tr>' + cols.map((c) => '<th>' + C.esc(c) + '</th>').join('') + '</tr></thead>';
        const tbody = document.createElement('tbody');
        rows.forEach((row) => {
            const tr = document.createElement('tr');
            const kind = String(row.event_kind || '');
            tr.classList.add('kind-' + kind);
            if (!truthy(row.counts_in_current)) tr.classList.add('excluded');
            tr.innerHTML = cols
                .map((c) => {
                    if (c === 'event_kind') {
                        const label =
                            kind === 'in' ? 'in (+)' : kind === 'out' ? 'out (−)' : kind === 'baseline' ? 'baseline (set)' : kind;
                        return '<td class="kind">' + C.esc(label) + '</td>';
                    }
                    if (c === 'link') {
                        const href = row.link ? String(row.link).trim() : '';
                        if (!href) return '<td></td>';
                        return (
                            '<td><a class="fix-link" href="' +
                            C.esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix bill</a></td>'
                        );
                    }
                    if (c === 'counts_in_current') {
                        return '<td>' + (truthy(row.counts_in_current) ? 'yes' : 'no') + '</td>';
                    }
                    const tdClass = isNumericCol(c) ? ' class="num"' : '';
                    return (
                        '<td' +
                        tdClass +
                        '>' +
                        C.esc(row[c] == null ? '' : row[c]) +
                        '</td>'
                    );
                })
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
    }

    async function loadSql(path) {
        const res = await fetch(C.url(path));
        if (!res.ok) {
            throw new Error(
                'Failed to load SQL (' + res.status + '). Open this page from the app server.'
            );
        }
        return res.text();
    }

    async function postQuery(sql) {
        const res = await fetch(C.url('/api/query'), {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ sql })
        });
        const data = await C.readJson(res);
        if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
        return data;
    }

    function markSelected(pgNo) {
        selectedPgNo = pgNo;
        document.querySelectorAll('#resultTable tbody tr').forEach((tr) => {
            tr.classList.toggle('selected', tr.dataset.pgno === pgNo);
        });
    }

    function closeDetail() {
        selectedPgNo = '';
        lastLedger = null;
        const card = document.getElementById('detailCard');
        if (card) card.style.display = 'none';
        markSelected('');
        const exportBtn = document.getElementById('exportLedgerCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
    }

    async function openDetails(pgNo) {
        const pg = String(pgNo || '').trim();
        if (!pg) return;
        markSelected(pg);
        const card = document.getElementById('detailCard');
        if (card) card.style.display = '';
        const title = document.getElementById('detailTitle');
        const meta = document.getElementById('detailMeta');
        const listRow = listRows.find((r) => rowPgNo(r) === pg);
        if (title) title.textContent = 'pgNo ' + pg;
        if (meta) {
            const unit = listRow && listRow.destination_unit ? String(listRow.destination_unit) : '';
            const qty = listRow && listRow.qty_in_dest_unit != null ? String(listRow.qty_in_dest_unit) : '';
            const names = listRow && listRow.itemnames ? String(listRow.itemnames) : '';
            meta.textContent = [names, unit && qty ? qty + ' ' + unit : '', 'current = active baseline + in after − out after']
                .filter(Boolean)
                .join(' · ');
        }
        C.showErr(document.getElementById('detailError'), '');
        setDetailStatus('Loading ledger…', '');
        const exportBtn = document.getElementById('exportLedgerCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastLedger = null;
        try {
            const template = await loadSql(LEDGER_SQL_PATH);
            const sql = patchLedgerPgno(template, pg);
            const data = await postQuery(sql);
            const rows = data.rows || [];
            renderDaily(rows);
            renderLedger(rows);
            lastLedger = { columns: data.columns || [], rows, pgNo: pg };
            if (exportBtn) exportBtn.disabled = !rows.length;
            const counted = rows.filter((r) => truthy(r.counts_in_current)).length;
            setDetailStatus(
                `${rows.length} line${rows.length !== 1 ? 's' : ''} (${counted} count toward current stock).`,
                'ok'
            );
            card.scrollIntoView({ behavior: 'smooth', block: 'start' });
        } catch (e) {
            C.showErr(document.getElementById('detailError'), e.message);
            setDetailStatus(e.message, 'err');
            const daily = document.getElementById('dailyTable');
            const ledger = document.getElementById('ledgerTable');
            if (daily) daily.innerHTML = '';
            if (ledger) ledger.innerHTML = '';
        }
    }

    async function run() {
        const pgno = String(document.getElementById('filterPgno')?.value || '').trim();
        const nonzero = Boolean(document.getElementById('filterNonzero')?.checked);

        setStatus('Loading SQL…', '');
        C.showErr(document.getElementById('resultError'), '');
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastExport = null;
        listRows = [];
        kitchenLoaded = false;

        const t0 = Date.now();
        try {
            const sql = await loadSql(SQL_PATH);
            setStatus('Running query…', '');
            const data = await postQuery(sql);
            const columns = data.columns || [];
            let rows = data.rows || [];
            const totalFromDb = rows.length;
            if (pgno) {
                rows = rows.filter((r) => rowPgNo(r) === pgno);
            }
            if (nonzero) {
                rows = rows.filter((r) => {
                    const q = Number(r.qty_in_dest_unit);
                    return Number.isFinite(q) && q !== 0;
                });
            }
            storeColumns = columns;
            listRows = rows;
            renderTable(storeColumns, listRows);
            setStoreExport(sortRows(listRows, storeSort));
            const elapsed = Date.now() - t0;
            const extra =
                totalFromDb !== rows.length ? ` (${rows.length} shown of ${totalFromDb})` : '';
            setStatus(
                `${rows.length} pgNo row${rows.length !== 1 ? 's' : ''} in ${elapsed}ms${extra}. Click line_value_inr, pgNo, or rate_per_unit to sort.`,
                'ok'
            );

            if (selectedPgNo && rows.some((r) => rowPgNo(r) === selectedPgNo)) {
                markSelected(selectedPgNo);
            }
            const kitchenBody = document.getElementById('kitchenBody');
            if (kitchenBody && !kitchenBody.hidden) loadKitchen();
        } catch (e) {
            C.showErr(document.getElementById('resultError'), e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
        }
    }

    function exportCsv() {
        if (!lastExport || !lastExport.columns.length) {
            alert('Load stock first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastExport.columns, lastExport.rows, `current_stock_${stamp}.csv`);
    }

    function exportLedgerCsv() {
        if (!lastLedger || !lastLedger.rows.length) {
            alert('Open a pgNo details first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(
            lastLedger.columns,
            lastLedger.rows,
            `current_stock_${lastLedger.pgNo}_ledger_${stamp}.csv`
        );
    }

    function onListClick(ev) {
        const sortBtn = ev.target.closest('.th-sort[data-sort]');
        if (sortBtn) {
            ev.preventDefault();
            cycleSort(storeSort, sortBtn.dataset.sort);
            renderTable(storeColumns, listRows);
            setStoreExport(sortRows(listRows, storeSort));
            return;
        }
        const fix = ev.target.closest('a.fix-link');
        if (fix) return;
        const btn = ev.target.closest('.details-btn');
        const tr = ev.target.closest('tr[data-pgno]');
        const pg = (btn && btn.dataset.pgno) || (tr && tr.dataset.pgno);
        if (pg) openDetails(pg);
    }

    function onKitchenTableClick(ev) {
        const sortBtn = ev.target.closest('.th-sort[data-sort]');
        if (!sortBtn) return;
        ev.preventDefault();
        cycleSort(kitchenSort, sortBtn.dataset.sort);
        renderKitchenTable(kitchenColumns, kitchenRows);
        setKitchenExport(sortRows(kitchenRows, kitchenSort));
    }

    function init() {
        C.initApiBar();
        document.getElementById('connectBtn')?.addEventListener('click', () => {
            C.saveApiBase();
            setStatus('API base saved.', 'ok');
        });
        document.getElementById('runBtn')?.addEventListener('click', () => run());
        document.getElementById('exportCsvBtn')?.addEventListener('click', () => exportCsv());
        document.getElementById('exportLedgerCsvBtn')?.addEventListener('click', () => exportLedgerCsv());
        document.getElementById('closeDetailBtn')?.addEventListener('click', () => closeDetail());
        document.getElementById('resultTable')?.addEventListener('click', onListClick);
        document.getElementById('kitchenTable')?.addEventListener('click', onKitchenTableClick);
        document.getElementById('kitchenToggle')?.addEventListener('click', () => toggleKitchen());
        document.getElementById('loadKitchenBtn')?.addEventListener('click', () => loadKitchen());
        document.getElementById('exportKitchenCsvBtn')?.addEventListener('click', () => exportKitchenCsv());
        const params = new URLSearchParams(location.search);
        const qPg = String(params.get('pgNo') || params.get('pgno') || '').trim();
        if (qPg) {
            const input = document.getElementById('filterPgno');
            if (input && !input.value) input.value = qPg;
            selectedPgNo = qPg;
        }
        run().then(() => {
            if (qPg) return openDetails(qPg);
        });
    }

    document.addEventListener('DOMContentLoaded', init);
    return { run, openDetails };
})();

globalThis.CurrentStockPage = CurrentStockPage;
