'use strict';

const PetpoojaExecutiveSummary = (function () {
    const API_KEY = 'petpoojaExecutiveSummaryApiBase';
    const DEFAULT_BASE = 'http://localhost:3050';

    const TARGET_SECTIONS = new Set([
        'Billing Source',
        'Billing Cancel',
        'Payment Mode',
        'Online Orders'
    ]);

    let parsedRows = [];
    let parsedMeta = null;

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
        const el = document.getElementById('sumMsg');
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
        while (out.length < 5) out.push('');
        return out.slice(0, 5);
    }

    function isSectionHeader(cols) {
        const name = String(cols[0] || '').trim();
        if (!name || name.endsWith(':')) return false;
        const restEmpty = cols.slice(1, 5).every((c) => !String(c || '').trim());
        return restEmpty;
    }

    function parseDateRange(lines) {
        for (const line of lines) {
            const cols = splitCsvLine(line);
            const label = cols[0].replace(/\s/g, '').toLowerCase();
            if (label === 'date:' || label === 'date') {
                const range = String(cols[1] || '').trim();
                const m = range.match(/(\d{4}-\d{2}-\d{2})\s+to\s+(\d{4}-\d{2}-\d{2})/i);
                if (m) {
                    return { periodStart: m[1], periodEnd: m[2], raw: range };
                }
            }
        }
        throw new Error('Date range not found (expected: Date:,YYYY-MM-DD to YYYY-MM-DD)');
    }

    function rowIsEmpty(cols) {
        return cols.every((c) => !String(c || '').trim());
    }

    function parseExecutiveSummaryCsvText(text) {
        const lines = String(text || '')
            .split(/\r?\n/)
            .map((l) => l.trimEnd())
            .filter((l) => l.length > 0);
        const { periodStart, periodEnd, raw } = parseDateRange(lines);
        const rows = [];
        const counts = {};
        let currentSection = null;

        for (const line of lines) {
            const cols = splitCsvLine(line);
            if (isSectionHeader(cols)) {
                const name = cols[0].trim();
                if (TARGET_SECTIONS.has(name)) {
                    currentSection = name;
                } else {
                    currentSection = null;
                }
                continue;
            }
            if (!currentSection || rowIsEmpty(cols)) continue;
            rows.push({
                periodStart,
                periodEnd,
                section: currentSection,
                column1: cols[0] || '',
                column2: cols[1] || '',
                column3: cols[2] || '',
                column4: cols[3] || '',
                column5: cols[4] || ''
            });
            counts[currentSection] = (counts[currentSection] || 0) + 1;
        }
        if (!rows.length) {
            throw new Error('No rows parsed for target sections.');
        }
        return { periodStart, periodEnd, dateRangeRaw: raw, rows, counts };
    }

    function renderPreview(rows, meta) {
        const tbody = document.getElementById('previewBody');
        const metaEl = document.getElementById('previewMeta');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML = '<tr><td colspan="8" class="empty">No rows parsed.</td></tr>';
            if (metaEl) metaEl.textContent = '';
            return;
        }
        tbody.innerHTML = rows
            .map(
                (r) =>
                    '<tr>' +
                    '<td>' +
                    esc(r.periodStart + ' … ' + r.periodEnd) +
                    '</td>' +
                    '<td>' +
                    esc(r.section) +
                    '</td>' +
                    '<td>' +
                    esc(r.column1) +
                    '</td>' +
                    '<td>' +
                    esc(r.column2) +
                    '</td>' +
                    '<td>' +
                    esc(r.column3) +
                    '</td>' +
                    '<td>' +
                    esc(r.column4) +
                    '</td>' +
                    '<td>' +
                    esc(r.column5) +
                    '</td>' +
                    '</tr>'
            )
            .join('');
        if (metaEl && meta) {
            const parts = Object.keys(meta.counts || {})
                .sort()
                .map((k) => k + ': ' + meta.counts[k]);
            metaEl.textContent =
                'Period ' +
                meta.periodStart +
                ' to ' +
                meta.periodEnd +
                ' — ' +
                rows.length +
                ' row(s). ' +
                parts.join('; ');
        }
    }

    function renderDbRows(rows, total) {
        const tbody = document.getElementById('dbBody');
        const meta = document.getElementById('dbMeta');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML = '<tr><td colspan="9" class="empty">No rows in DB yet.</td></tr>';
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
                    esc(r.periodStart) +
                    ' … ' +
                    esc(r.periodEnd) +
                    '</td>' +
                    '<td>' +
                    esc(r.section) +
                    '</td>' +
                    '<td>' +
                    esc(r.column1) +
                    '</td>' +
                    '<td>' +
                    esc(r.column2) +
                    '</td>' +
                    '<td>' +
                    esc(r.column3) +
                    '</td>' +
                    '<td>' +
                    esc(r.column4) +
                    '</td>' +
                    '<td>' +
                    esc(r.column5) +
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
            const res = await fetch(url('/api/petpooja-executive-summary?limit=2000'));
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
        parsedMeta = null;
        renderPreview([], null);
        if (!file) {
            if (importBtn) importBtn.disabled = true;
            return;
        }
        const reader = new FileReader();
        reader.onload = () => {
            try {
                const result = parseExecutiveSummaryCsvText(reader.result);
                parsedRows = result.rows;
                parsedMeta = result;
                renderPreview(parsedRows, result);
                setMsg('Ready to import ' + parsedRows.length + ' row(s).', 'ok');
                if (importBtn) importBtn.disabled = false;
            } catch (e) {
                setMsg(e.message, 'err');
                if (importBtn) importBtn.disabled = true;
            }
        };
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
            const res = await fetch(url('/api/petpooja-executive-summary/upsert'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ rows: parsedRows })
            });
            const data = await readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            const failN = (data.failed || []).length;
            setMsg(
                'Import: ' +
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
        const importBtn = document.getElementById('importBtn');
        if (importBtn) importBtn.disabled = true;
        loadFromDb();
    }

    return { init, parseExecutiveSummaryCsvText, TARGET_SECTIONS };
})();

document.addEventListener('DOMContentLoaded', () => PetpoojaExecutiveSummary.init());