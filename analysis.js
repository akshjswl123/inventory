'use strict';

const AnalysisRunner = (function () {
    const C = SavedSqlAnalysesClient;
    let analyses = [];
    let activeId = null;
    /** @type {{ columns: string[], rows: object[], analysisName: string }|null} */
    let lastResult = null;

    function setExportEnabled(enabled) {
        const btn = document.getElementById('exportCsvBtn');
        if (btn) btn.disabled = !enabled;
    }

    function exportLastResultCsv() {
        if (!lastResult || !lastResult.columns.length) {
            alert('No result rows to export. Run an analysis first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        const base = lastResult.analysisName || 'analysis';
        C.downloadCsv(lastResult.columns, lastResult.rows, `${base}_${stamp}.csv`);
    }

    function setMsg(text, kind) {
        const el = document.getElementById('analysisMsg');
        if (!el) return;
        el.textContent = text || '';
        el.className = kind || '';
    }

    function renderButtons(rows) {
        analyses = rows || [];
        const wrap = document.getElementById('analysisButtons');
        if (!wrap) return;
        if (!analyses.length) {
            wrap.innerHTML = '<p class="empty">No analyses yet. Add them in <a href="analysis_creator.html">Analysis creator</a>.</p>';
            return;
        }
        wrap.innerHTML = analyses
            .map((a) => {
                const title = C.esc(a.analysisDescription || a.sqlQuery || '');
                return (
                    '<button type="button" class="analysis-btn" data-id="' +
                    a.id +
                    '" title="' +
                    title +
                    '">' +
                    C.esc(a.analysisName) +
                    '</button>'
                );
            })
            .join('');
    }

    function setActiveButton(id) {
        document.querySelectorAll('.analysis-btn').forEach((btn) => {
            btn.classList.toggle('active', Number(btn.dataset.id) === Number(id));
        });
    }

    async function loadList() {
        setMsg('Loading analyses…', '');
        try {
            const res = await fetch(C.url('/api/saved-sql-analyses'));
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            renderButtons(data.rows || []);
            setMsg(
                (data.rows || []).length
                    ? `${data.rows.length} analysis(s) ready.`
                    : 'No saved analyses.',
                'ok'
            );
        } catch (e) {
            setMsg(e.message, 'err');
        }
    }

    async function runAnalysis(id) {
        const item = analyses.find((a) => Number(a.id) === Number(id));
        activeId = id;
        setActiveButton(id);

        const card = document.getElementById('resultCard');
        if (card) card.style.display = '';

        const titleEl = document.getElementById('activeTitle');
        const descEl = document.getElementById('activeDescription');
        const sqlEl = document.getElementById('activeSql');
        const metaEl = document.getElementById('resultMeta');
        const tableEl = document.getElementById('resultTable');
        const errEl = document.getElementById('resultError');

        if (titleEl) titleEl.textContent = item ? item.analysisName : '';
        if (descEl) {
            descEl.textContent = item && item.analysisDescription ? item.analysisDescription : '';
            descEl.style.display = item && item.analysisDescription ? 'block' : 'none';
        }
        if (sqlEl) sqlEl.textContent = item ? item.sqlQuery : '';

        C.showErr(errEl, '');
        if (metaEl) metaEl.textContent = '';
        if (tableEl) tableEl.innerHTML = '';
        lastResult = null;
        setExportEnabled(false);

        const t0 = Date.now();
        setMsg('Running…', '');
        try {
            const res = await fetch(C.url('/api/saved-sql-analyses/' + id + '/run'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' }
            });
            const data = await C.readJson(res);
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            const elapsed = Date.now() - t0;
            C.renderResultTable(tableEl, metaEl, errEl, data, elapsed);
            const columns = data.columns || [];
            const rows = data.rows || [];
            if (columns.length) {
                lastResult = {
                    columns,
                    rows,
                    analysisName: item ? item.analysisName : 'analysis'
                };
                setExportEnabled(true);
            }
            setMsg('', '');
        } catch (e) {
            C.showErr(errEl, e.message);
            lastResult = null;
            setExportEnabled(false);
            setMsg('', '');
        }
    }

    function onButtonsClick(ev) {
        const btn = ev.target.closest('.analysis-btn[data-id]');
        if (!btn) return;
        runAnalysis(btn.dataset.id);
    }

    function init() {
        C.initApiBar();
        document.getElementById('connectBtn')?.addEventListener('click', () => {
            C.saveApiBase();
            loadList();
        });
        document.getElementById('reloadBtn')?.addEventListener('click', loadList);
        document.getElementById('exportCsvBtn')?.addEventListener('click', exportLastResultCsv);
        document.getElementById('analysisButtons')?.addEventListener('click', onButtonsClick);
        loadList();
    }

    return { init, loadList, runAnalysis };
})();

document.addEventListener('DOMContentLoaded', () => AnalysisRunner.init());