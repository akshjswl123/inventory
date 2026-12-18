'use strict';

const PetpoojaExpenses = (function () {
    const API_KEY = 'petpoojaExpensesApiBase';
    const DEFAULT_BASE = 'http://localhost:3050';

    const HEADER = ['Date', 'Reason', 'Amount (₹)', 'Explanation', 'Employee', 'Paid From'];

    let parsedRows = [];

    function isServer() {
        return location.protocol === 'http:' || location.protocol === 'https:';
    }

    function getApiBase() {
        if (isServer()) return '';
        const el = document.getElementById('apiBase');
        const fromInput = el && String(el.value || '').trim();
        if (fromInput) return fromInput.replace(/\/$/, '');
        try {
            const stored = localStorage.getItem(API_KEY);
            if (stored) return String(stored).replace(/\/$/, '');
        } catch (e) { /* ignore */ }
        return DEFAULT_BASE;
    }

    function url(path) {
        const base = getApiBase();
        const p = path.startsWith('/') ? path : '/' + path;
        return base + p;
    }

    function saveApiBase() {
        const el = document.getElementById('apiBase');
        const v = el && String(el.value || '').trim().replace(/\/$/, '');
        try {
            if (v) localStorage.setItem(API_KEY, v);
            else localStorage.removeItem(API_KEY);
        } catch (e) { /* ignore */ }
    }

    function initApiBar() {
        const bar = document.getElementById('apiBar');
        if (!bar) return;
        if (isServer()) {
            bar.style.display = 'none';
            return;
        }
        bar.style.display = 'flex';
        const el = document.getElementById('apiBase');
        if (!el) return;
        try {
            el.value = localStorage.getItem(API_KEY) || DEFAULT_BASE;
        } catch (e) {
            el.value = DEFAULT_BASE;
        }
    }

    function setMsg(text, kind) {
        const el = document.getElementById('expMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function esc(v) {
        return String(v)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    function splitCsvLine(line) {
        const out = [];
        let cur = '';
        let inQ = false;
        for (let i = 0; i < line.length; i++) {
            const ch = line[i];
            if (inQ) {
                if (ch === '"') {
                    if (line[i + 1] === '"') {
                        cur += '"';
                        i++;
                    } else inQ = false;
                } else cur += ch;
            } else if (ch === '"') {
                inQ = true;
            } else if (ch === ',') {
                out.push(cur.trim());
                cur = '';
            } else cur += ch;
        }
        out.push(cur.trim());
        return out;
    }

    function parsePetpoojaDate(value) {
        const s = String(value || '').trim();
        if (!s) return null;
        if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
        const d = new Date(s);
        if (Number.isNaN(d.getTime())) return null;
        return d.toISOString().slice(0, 10);
    }

    function findDetailHeaderIndex(lines) {
        for (let i = 0; i < lines.length; i++) {
            const cols = splitCsvLine(lines[i]);
            if (
                cols.length >= 6 &&
                cols[0].trim() === 'Date' &&
                cols[1].trim() === 'Reason' &&
                cols[2].trim().startsWith('Amount')
            ) {
                return i;
            }
        }
        return -1;
    }

    function parseExpenseCsvText(text) {
        const lines = String(text || '')
            .split(/\r?\n/)
            .map((l) => l.trimEnd())
            .filter((l) => l.length > 0);
        const headerIdx = findDetailHeaderIndex(lines);
        if (headerIdx < 0) {
            throw new Error(
                'Could not find detail header row: Date, Reason, Amount (₹), Explanation, Employee, Paid From'
            );
        }
        const rows = [];
        const skipped = [];
        for (let i = headerIdx + 1; i < lines.length; i++) {
            const cols = splitCsvLine(lines[i]);
            if (!cols[0] || !cols[1]) continue;
            const date = parsePetpoojaDate(cols[0]);
            const reason = cols[1].trim();
            const amount = parseFloat(String(cols[2] || '').replace(/,/g, ''));
            if (!date) {
                skipped.push({ line: i + 1, raw: lines[i], error: 'bad date' });
                continue;
            }
            if (!reason || !Number.isFinite(amount)) {
                skipped.push({ line: i + 1, raw: lines[i], error: 'bad reason/amount' });
                continue;
            }
            rows.push({
                date,
                reason,
                amountInr: Math.round(amount * 100) / 100,
                explanation: (cols[3] || '').trim(),
                employee: (cols[4] || '').trim(),
                paidFrom: (cols[5] || '').trim()
            });
        }
        return { rows, headerLine: headerIdx + 1, skipped };
    }

    function renderPreview(rows) {
        const tbody = document.getElementById('previewBody');
        const meta = document.getElementById('previewMeta');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML = '<tr><td colspan="6" class="empty">No rows parsed.</td></tr>';
            if (meta) meta.textContent = '';
            return;
        }
        tbody.innerHTML = rows
            .slice(0, 500)
            .map(
                (r) =>
                    '<tr>' +
                    '<td>' +
                    esc(r.date) +
                    '</td>' +
                    '<td>' +
                    esc(r.reason) +
                    '</td>' +
                    '<td class="num">' +
                    esc(r.amountInr.toFixed(2)) +
                    '</td>' +
                    '<td>' +
                    esc(r.explanation) +
                    '</td>' +
                    '<td>' +
                    esc(r.employee) +
                    '</td>' +
                    '<td>' +
                    esc(r.paidFrom) +
                    '</td>' +
                    '</tr>'
            )
            .join('');
        const more = rows.length > 500 ? ' (showing first 500)' : '';
        if (meta) {
            meta.textContent = rows.length + ' row(s) ready to import' + more + '.';
        }
    }

    function renderDbRows(rows, total) {
        const tbody = document.getElementById('dbBody');
        const meta = document.getElementById('dbMeta');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML = '<tr><td colspan="7" class="empty">No rows in DB yet.</td></tr>';
            if (meta) meta.textContent = '';
            return;
        }
        tbody.innerHTML = rows
            .map(
                (r) =>
                    '<tr>' +
                    '<td>' +
                    esc(r.id) +
                    '</td>' +
                    '<td>' +
                    esc(r.date) +
                    '</td>' +
                    '<td>' +
                    esc(r.reason) +
                    '</td>' +
                    '<td class="num">' +
                    esc(Number(r.amountInr).toFixed(2)) +
                    '</td>' +
                    '<td>' +
                    esc(r.explanation) +
                    '</td>' +
                    '<td>' +
                    esc(r.employee) +
                    '</td>' +
                    '<td>' +
                    esc(r.paidFrom) +
                    '</td>' +
                    '</tr>'
            )
            .join('');
        if (meta) meta.textContent = 'Showing ' + rows.length + ' of ' + (total || rows.length) + ' in DB.';
    }

    async function readJson(res) {
        const text = await res.text();
        if (!text) return {};
        try {
            return JSON.parse(text);
        } catch (e) {
            throw new Error('Server returned invalid JSON.');
        }
    }

    async function loadFromDb() {
        setMsg('Loading DB…', '');
        try {
            const res = await fetch(url('/api/petpooja-expenses?limit=2000'));
            const data = await readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            renderDbRows(data.rows || [], data.total);
            setMsg('', '');
        } catch (e) {
            setMsg(e.message, 'err');
        }
    }

    function onFileSelected(ev) {
        const file = ev.target.files && ev.target.files[0];
        const importBtn = document.getElementById('importBtn');
        parsedRows = [];
        renderPreview([]);
        if (!file) {
            if (importBtn) importBtn.disabled = true;
            setMsg('Choose a Petpooja expense CSV.', '');
            return;
        }
        const reader = new FileReader();
        reader.onload = () => {
            try {
                const result = parseExpenseCsvText(reader.result);
                parsedRows = result.rows;
                renderPreview(parsedRows);
                const skipNote =
                    result.skipped.length > 0
                        ? ' Skipped ' + result.skipped.length + ' line(s).'
                        : '';
                setMsg(
                    'Parsed from line ' +
                        (result.headerLine + 1) +
                        ' (after header). ' +
                        parsedRows.length +
                        ' row(s).' +
                        skipNote,
                    'ok'
                );
                if (importBtn) importBtn.disabled = parsedRows.length === 0;
            } catch (e) {
                setMsg(e.message, 'err');
                if (importBtn) importBtn.disabled = true;
            }
        };
        reader.onerror = () => setMsg('Could not read file.', 'err');
        reader.readAsText(file, 'UTF-8');
    }

    async function importToDb() {
        if (!parsedRows.length) {
            setMsg('Parse a CSV first.', 'err');
            return;
        }
        const btn = document.getElementById('importBtn');
        if (btn) btn.disabled = true;
        setMsg('Importing…', '');
        try {
            const res = await fetch(url('/api/petpooja-expenses/upsert'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ rows: parsedRows })
            });
            const data = await readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            const failN = (data.failed || []).length;
            setMsg(
                'Import done: ' +
                    data.inserted +
                    ' inserted, ' +
                    data.updated +
                    ' updated' +
                    (failN ? ', ' + failN + ' failed' : '') +
                    '.',
                failN ? 'err' : 'ok'
            );
            await loadFromDb();
        } catch (e) {
            setMsg(e.message, 'err');
        } finally {
            if (btn) btn.disabled = !parsedRows.length;
        }
    }

    function init() {
        initApiBar();
        document.getElementById('connectBtn')?.addEventListener('click', () => {
            saveApiBase();
            loadFromDb();
        });
        document.getElementById('csvFile')?.addEventListener('change', onFileSelected);
        document.getElementById('importBtn')?.addEventListener('click', importToDb);
        document.getElementById('reloadDbBtn')?.addEventListener('click', loadFromDb);
        document.getElementById('importBtn').disabled = true;
        loadFromDb();
    }

    return { init, parseExpenseCsvText, HEADER };
})();

document.addEventListener('DOMContentLoaded', () => PetpoojaExpenses.init());