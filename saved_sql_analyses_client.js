'use strict';

const SavedSqlAnalysesClient = (function () {
    const API_KEY = 'savedSqlAnalysesApiBase';
    const DEFAULT_BASE = 'http://localhost:3050';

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

    async function readJson(res) {
        const text = await res.text();
        if (!text) return {};
        try {
            return JSON.parse(text);
        } catch (e) {
            throw new Error('Server returned invalid JSON.');
        }
    }

    function esc(v) {
        return String(v)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    /** Relative app pages and http(s) only — never javascript:/data:. */
    function safeHref(value) {
        const s = value == null ? '' : String(value).trim();
        if (!s) return '';
        if (/^(javascript|data|vbscript):/i.test(s)) return '';
        if (/^https?:\/\//i.test(s)) return s;
        if (/^[\w.-]+\.html(\?|#|$)/i.test(s)) return s;
        if (/^\/[\w./-]+\.html(\?|#|$)/i.test(s)) return s;
        return '';
    }

    function cellHtml(col, value) {
        if (value == null || value === '') return '';
        const href = safeHref(value);
        if (!href) return esc(value);
        const colName = col == null ? '' : String(col);
        const label = /^(link|fix_bill|href|url)$/i.test(colName) ? 'Fix bill' : String(value);
        return (
            '<a href="' +
            esc(href) +
            '" target="_blank" rel="noopener noreferrer">' +
            esc(label) +
            '</a>'
        );
    }

    function renderResultTable(tableEl, metaEl, errEl, data, elapsedMs) {
        if (errEl) {
            errEl.className = '';
            errEl.style.display = 'none';
            errEl.textContent = '';
        }
        if (metaEl) metaEl.textContent = '';
        if (tableEl) tableEl.innerHTML = '';

        const columns = data.columns || [];
        const rows = data.rows || [];
        if (!columns.length) {
            const extra = data.rowCount != null ? ` (${data.rowCount} row(s) affected)` : '';
            if (metaEl) {
                metaEl.textContent = `Query executed successfully (${elapsedMs} ms). No result rows returned${extra}.`;
            }
            return;
        }

        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' + columns.map((c) => '<th>' + esc(c) + '</th>').join('') + '</tr>';
        tableEl.appendChild(thead);

        const tbody = document.createElement('tbody');
        rows.forEach((row) => {
            const tr = document.createElement('tr');
            tr.innerHTML = columns
                .map((c) => '<td>' + cellHtml(c, row[c]) + '</td>')
                .join('');
            tbody.appendChild(tr);
        });
        tableEl.appendChild(tbody);
        if (metaEl) {
            metaEl.textContent = `${rows.length} row${rows.length !== 1 ? 's' : ''} in ${elapsedMs}ms`;
        }
    }

    function showErr(errEl, msg) {
        if (!errEl) return;
        const text = msg == null ? '' : String(msg);
        if (!text.trim()) {
            errEl.className = '';
            errEl.style.display = 'none';
            errEl.textContent = '';
            return;
        }
        errEl.className = 'is-err';
        errEl.style.display = 'block';
        errEl.textContent = text;
    }

    function csvCell(v) {
        const s = v == null ? '' : String(v);
        if (/[",\n\r]/.test(s)) return '"' + s.replace(/"/g, '""') + '"';
        return s;
    }

    function resultToCsv(columns, rows) {
        const cols = columns || [];
        const lines = [cols.map(csvCell).join(',')];
        (rows || []).forEach((row) => {
            lines.push(cols.map((c) => csvCell(row[c])).join(','));
        });
        return '\uFEFF' + lines.join('\r\n');
    }

    function downloadCsv(columns, rows, filename) {
        const cols = columns || [];
        if (!cols.length) return false;
        const name =
            String(filename || 'analysis_export')
                .replace(/[^\w.-]+/g, '_')
                .replace(/_+/g, '_') || 'analysis_export';
        const blob = new Blob([resultToCsv(cols, rows)], { type: 'text/csv;charset=utf-8' });
        const a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = name.endsWith('.csv') ? name : name + '.csv';
        a.click();
        URL.revokeObjectURL(a.href);
        return true;
    }

    return {
        API_KEY,
        DEFAULT_BASE,
        isServer,
        getApiBase,
        url,
        saveApiBase,
        initApiBar,
        readJson,
        esc,
        renderResultTable,
        showErr,
        resultToCsv,
        downloadCsv
    };
})();

globalThis.SavedSqlAnalysesClient = SavedSqlAnalysesClient;