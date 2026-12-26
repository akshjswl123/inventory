'use strict';

const ScoopFixDishRecipeReview = (function () {
    const C = SavedSqlAnalysesClient;
    const SQL_PATH = '/scripts/useful_queries/recipe_entries_v2_dish_scoop_gaps.sql';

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
        const dishname = sqlTextParam(opts.dishname);
        const dishcode = sqlTextParam(opts.dishcode);
        const pgno = sqlTextParam(opts.pgno);
        const problemsOnly = opts.problemsOnly ? 'true' : 'false';
        const block = `WITH filter_params AS (
    SELECT
        ${dishname} AS dishname,
        ${dishcode} AS dishcode,
        ${pgno} AS pgno,
        ${problemsOnly} AS problems_only
),`;
        return sql.replace(/WITH filter_params AS \([\s\S]*?\),\s*\n/, block + '\n');
    }

    function isUsableProcessedRow(row) {
        const kind = row.line_kind != null ? String(row.line_kind).trim() : '';
        if (kind === 'dish_out_usable_processed') return true;
        const flag = row.is_usable_in_other_dish;
        return flag === true || flag === 't' || flag === 'true';
    }

    function buildFixRecipeHref(row) {
        const dishName = row.dishname != null ? String(row.dishname).trim() : '';
        const dishCode = row.dishcode != null ? String(row.dishcode).trim() : '';
        if (!dishName && !dishCode) return '';
        const params = new URLSearchParams({ tab: 'recipe' });
        if (dishCode) params.set('dishCode', dishCode);
        if (dishName) params.set('dishName', dishName);
        if (isUsableProcessedRow(row)) {
            params.set('usableProcessed', '1');
        } else {
            const pgNo = (row.pgNo != null && String(row.pgNo).trim())
                ? String(row.pgNo).trim()
                : (row.ingredient_dish_code != null ? String(row.ingredient_dish_code).trim() : '');
            if (pgNo) params.set('pgNo', pgNo);
        }
        return 'index.html?' + params.toString();
    }

    function isProblemRow(row) {
        return Boolean(row.gap_reason);
    }

    function filterRows(rows, problemsOnly) {
        if (!problemsOnly) return rows.slice();
        return rows.filter(isProblemRow);
    }

    function pickDisplayColumns(allColumns, usableSection) {
        const preferred = usableSection
            ? [
                'fix_recipe',
                'dishname',
                'dishcode',
                'usable_processed_scoop',
                'scoop_used_on_recipe',
                'parsed_core_key',
                'v2_active_core_keys',
                'gap_reason',
                'qty_of_scoops',
                'qty',
                'scoop_catalog_name',
                'v2_scoop_id',
                'recipe_version',
                'recipe_entry_id'
            ]
            : [
                'fix_recipe',
                'dishname',
                'dishcode',
                'pgNo',
                'ingredient_itemname',
                'scoop_used_on_recipe',
                'parsed_core_key',
                'v2_active_core_keys',
                'gap_reason',
                'ingredient_dish_code',
                'has_dish_context_lookup',
                'qty',
                'scoop_catalog_name',
                'v2_scoop_id',
                'recipe_version',
                'recipe_entry_id'
            ];
        const set = new Set(allColumns);
        const cols = ['fix_recipe'];
        preferred.forEach((c) => {
            if (c !== 'fix_recipe' && set.has(c)) cols.push(c);
        });
        if (!usableSection) {
            allColumns.forEach((c) => {
                if (!cols.includes(c)) cols.push(c);
            });
        }
        return cols;
    }

    function renderDishSummary(rows, elId) {
        const el = document.getElementById(elId || 'dishSummary');
        if (!el) return;
        const byDish = new Map();
        rows.forEach((row) => {
            if (!isProblemRow(row)) return;
            const code = row.dishcode != null ? String(row.dishcode).trim() : '';
            const name = row.dishname != null ? String(row.dishname).trim() : '';
            const key = code.toUpperCase() + '|' + name.toLowerCase();
            if (!byDish.has(key)) {
                byDish.set(key, {
                    code,
                    name,
                    lines: 0,
                    href: buildFixRecipeHref(row)
                });
            }
            byDish.get(key).lines += 1;
        });
        if (!byDish.size) {
            el.innerHTML = '';
            return;
        }
        const parts = [];
        byDish.forEach((b) => {
            const label = (b.code || '?') + (b.name ? ' · ' + b.name : '') +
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
        el.innerHTML = '<strong>Dishes with gaps:</strong> ' + parts.join(' · ');
    }

    function renderTable(columns, rows, tableId, usableSection) {
        const tableEl = document.getElementById(tableId || 'resultTable');
        const errEl = document.getElementById('resultError');
        C.showErr(errEl, '');
        if (!tableEl) return;
        tableEl.innerHTML = '';

        const displayCols = pickDisplayColumns(columns, usableSection);
        const thead = document.createElement('thead');
        thead.innerHTML =
            '<tr>' + displayCols.map((c) => '<th>' + C.esc(c) + '</th>').join('') + '</tr>';
        tableEl.appendChild(thead);

        const tbody = document.createElement('tbody');
        if (!rows.length) {
            const tr = document.createElement('tr');
            tr.innerHTML =
                '<td colspan="' +
                displayCols.length +
                '">' +
                C.esc(usableSection ? 'No usable-processed dish-out rows.' : 'No processed / dish-out rows.') +
                '</td>';
            tbody.appendChild(tr);
        }
        rows.forEach((row) => {
            const tr = document.createElement('tr');
            if (isProblemRow(row)) tr.classList.add('row-problem');
            tr.innerHTML = displayCols
                .map((c) => {
                    if (c === 'fix_recipe') {
                        const href = buildFixRecipeHref(row);
                        if (!href) return '<td></td>';
                        return (
                            '<td><a class="fix-link" href="' +
                            C.esc(href) +
                            '" target="_blank" rel="noopener noreferrer">Fix recipe</a></td>'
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
        const dishname = document.getElementById('filterDishname')?.value || '';
        const dishcode = document.getElementById('filterDishcode')?.value || '';
        const pgno = document.getElementById('filterPgno')?.value || '';
        const problemsOnly = Boolean(document.getElementById('filterProblemsOnly')?.checked);

        setStatus('Loading SQL…', '');
        C.showErr(document.getElementById('resultError'), '');
        const exportBtn = document.getElementById('exportCsvBtn');
        if (exportBtn) exportBtn.disabled = true;
        lastExport = null;
        renderDishSummary([], 'dishSummary');
        renderDishSummary([], 'usableSummary');

        const t0 = Date.now();
        try {
            let sql = await loadSqlTemplate();
            sql = patchFilterParams(sql, { dishname, dishcode, pgno, problemsOnly });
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

            const recipeRows = rows.filter((r) => !isUsableProcessedRow(r));
            const usableRows = rows.filter(isUsableProcessedRow);

            renderTable(columns, recipeRows, 'resultTable', false);
            renderTable(columns, usableRows, 'usableTable', true);
            renderDishSummary(recipeRows, 'dishSummary');
            renderDishSummary(usableRows, 'usableSummary');

            const recipeProblems = recipeRows.filter(isProblemRow).length;
            const usableProblems = usableRows.filter(isProblemRow).length;
            const elapsed = Date.now() - t0;
            const extra =
                problemsOnly && totalFromDb !== rows.length
                    ? ` (${rows.length} shown of ${totalFromDb} from DB)`
                    : '';
            setStatus(
                `Processed/dish-out: ${recipeRows.length} line${recipeRows.length !== 1 ? 's' : ''} ` +
                `(${recipeProblems} problem${recipeProblems !== 1 ? 's' : ''}). ` +
                `Usable processed: ${usableRows.length} line${usableRows.length !== 1 ? 's' : ''} ` +
                `(${usableProblems} problem${usableProblems !== 1 ? 's' : ''}) — ${elapsed}ms${extra}.`,
                'ok'
            );

            const exportCols = pickDisplayColumns(columns, false);
            const exportRows = rows.map((row) => {
                const copy = { ...row };
                copy.fix_recipe = buildFixRecipeHref(row);
                return copy;
            });
            lastExport = { columns: exportCols, rows: exportRows };
            if (exportBtn) exportBtn.disabled = !exportRows.length;
        } catch (e) {
            C.showErr(document.getElementById('resultError'), e.message);
            setStatus(e.message, 'err');
            const tableEl = document.getElementById('resultTable');
            if (tableEl) tableEl.innerHTML = '';
            const usableEl = document.getElementById('usableTable');
            if (usableEl) usableEl.innerHTML = '';
            renderDishSummary([], 'dishSummary');
            renderDishSummary([], 'usableSummary');
        }
    }

    function exportCsv() {
        if (!lastExport || !lastExport.columns.length) {
            alert('Run the query first.');
            return;
        }
        const stamp = new Date().toISOString().slice(0, 10);
        C.downloadCsv(lastExport.columns, lastExport.rows, `scoop_v2_dish_recipe_gaps_${stamp}.csv`);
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

globalThis.ScoopFixDishRecipeReview = ScoopFixDishRecipeReview;