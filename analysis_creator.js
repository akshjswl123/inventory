'use strict';

const AnalysisCreator = (function () {
    const C = SavedSqlAnalysesClient;
    let draftRows = [];

    function setMsg(text, kind) {
        const el = document.getElementById('creatorMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function blankRow() {
        return {
            id: null,
            analysisName: '',
            analysisDescription: '',
            sqlQuery: ''
        };
    }

    function readRowFromDom(tr) {
        const idRaw = tr.querySelector('[data-field="id"]')?.textContent?.trim();
        const id = idRaw ? Number(idRaw) : null;
        return {
            id: id && Number.isFinite(id) ? id : null,
            analysisName: tr.querySelector('[data-field="analysisName"]')?.value?.trim() || '',
            analysisDescription:
                tr.querySelector('[data-field="analysisDescription"]')?.value?.trim() || '',
            sqlQuery: tr.querySelector('[data-field="sqlQuery"]')?.value?.trim() || ''
        };
    }

    function collectRowsFromDom() {
        return Array.from(document.querySelectorAll('#creatorBody tr[data-row]')).map(readRowFromDom);
    }

    function renderTable(rows) {
        draftRows = rows.map((r) => ({ ...r }));
        const tbody = document.getElementById('creatorBody');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML =
                '<tr><td colspan="5" class="empty">No rows. Click Add row or Reload from DB.</td></tr>';
            return;
        }
        tbody.innerHTML = rows
            .map((row, idx) => {
                const idCell = row.id != null && row.id !== '' ? C.esc(String(row.id)) : '—';
                return (
                    '<tr data-row="' +
                    idx +
                    '">' +
                    '<td class="id-cell" data-field="id">' +
                    idCell +
                    '</td>' +
                    '<td><input type="text" data-field="analysisName" value="' +
                    C.esc(row.analysisName || '') +
                    '" /></td>' +
                    '<td><input type="text" data-field="analysisDescription" value="' +
                    C.esc(row.analysisDescription || '') +
                    '" /></td>' +
                    '<td><textarea data-field="sqlQuery" rows="3">' +
                    C.esc(row.sqlQuery || '') +
                    '</textarea></td>' +
                    '<td class="actions-cell">' +
                    '<button type="button" class="danger mini" data-action="delete" title="Delete from DB if saved">Delete</button>' +
                    '</td>' +
                    '</tr>'
                );
            })
            .join('');
    }

    async function load() {
        setMsg('Loading…', '');
        try {
            const res = await fetch(C.url('/api/saved-sql-analyses'));
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            const rows = data.rows || [];
            renderTable(rows.length ? rows : [blankRow()]);
            setMsg(rows.length ? `Loaded ${rows.length} analysis(s).` : 'No analyses yet — add a row.', 'ok');
        } catch (e) {
            setMsg(e.message, 'err');
            const tbody = document.getElementById('creatorBody');
            if (tbody) {
                tbody.innerHTML =
                    '<tr><td colspan="5" class="empty">' + C.esc(e.message) + '</td></tr>';
            }
        }
    }

    function addRow() {
        const current = collectRowsFromDom();
        if (document.querySelector('#creatorBody tr.empty-row')) {
            renderTable([blankRow()]);
            return;
        }
        current.push(blankRow());
        renderTable(current);
    }

    async function save() {
        const rows = collectRowsFromDom().filter((r) => r.analysisName || r.sqlQuery);
        if (!rows.length) {
            setMsg('Nothing to save — enter analysisName and sqlQuery.', 'err');
            return;
        }
        for (const r of rows) {
            if (!r.analysisName || !r.sqlQuery) {
                setMsg('Each saved row needs analysisName and sqlQuery.', 'err');
                return;
            }
        }
        setMsg('Saving…', '');
        const btn = document.getElementById('saveBtn');
        if (btn) btn.disabled = true;
        try {
            const res = await fetch(C.url('/api/saved-sql-analyses/upsert'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ rows })
            });
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            renderTable(data.rows || []);
            setMsg(`Saved ${(data.rows || []).length} analysis(s).`, 'ok');
        } catch (e) {
            setMsg(e.message, 'err');
        } finally {
            if (btn) btn.disabled = false;
        }
    }

    async function deleteRow(tr) {
        const row = readRowFromDom(tr);
        if (!row.id) {
            const trs = Array.from(document.querySelectorAll('#creatorBody tr[data-row]'));
            const idx = trs.indexOf(tr);
            const rows = collectRowsFromDom().filter((_, i) => i !== idx);
            renderTable(rows.length ? rows : [blankRow()]);
            return;
        }
        if (!confirm('Delete analysis "' + row.analysisName + '" (id ' + row.id + ')?')) return;
        setMsg('Deleting…', '');
        try {
            const res = await fetch(C.url('/api/saved-sql-analyses/' + row.id), {
                method: 'DELETE'
            });
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            await load();
            setMsg('Deleted.', 'ok');
        } catch (e) {
            setMsg(e.message, 'err');
        }
    }

    function onTableClick(ev) {
        const btn = ev.target.closest('[data-action="delete"]');
        if (!btn) return;
        const tr = btn.closest('tr[data-row]');
        if (tr) deleteRow(tr);
    }

    function init() {
        C.initApiBar();
        const connectBtn = document.getElementById('connectBtn');
        if (connectBtn) {
            connectBtn.addEventListener('click', () => {
                C.saveApiBase();
                load();
            });
        }
        document.getElementById('reloadBtn')?.addEventListener('click', load);
        document.getElementById('addRowBtn')?.addEventListener('click', addRow);
        document.getElementById('saveBtn')?.addEventListener('click', save);
        document.getElementById('creatorBody')?.addEventListener('click', onTableClick);
        load();
    }

    return { init, load };
})();

document.addEventListener('DOMContentLoaded', () => AnalysisCreator.init());