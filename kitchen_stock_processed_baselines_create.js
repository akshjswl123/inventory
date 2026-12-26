'use strict';

const KitchenProcessedBaselineCreate = (function () {
    let deps = {};
    /** @type {Array<{ dish_code: string, dish_name: string, destination_unit: string, qty: string }>} */
    let rows = [];

    const API = '/api/kitchen-stock-processed-baselines-page';

    function escapeHtml(s) {
        return String(s)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    function renderTable() {
        const tbody = document.getElementById('createTbody');
        if (!tbody) return;
        if (!rows.length) {
            tbody.innerHTML =
                '<tr><td colspan="6" class="hint">No processed dishes in catalog (dishes where dish_code does not start with D).</td></tr>';
            return;
        }
        tbody.innerHTML = rows
            .map((r, i) => {
                return (
                    '<tr data-i="' +
                    i +
                    '">' +
                    '<td>' +
                    escapeHtml(r.dish_code) +
                    '</td>' +
                    '<td>' +
                    escapeHtml(r.dish_name) +
                    '</td>' +
                    '<td class="num">' +
                    '<input type="text" class="qty-in" data-i="' +
                    i +
                    '" value="' +
                    escapeHtml(r.qty || '') +
                    '" placeholder="gm" />' +
                    '</td>' +
                    '<td>' +
                    escapeHtml(r.destination_unit || 'gm') +
                    '</td>' +
                    '<td>' +
                    escapeHtml(r.inventory_scoop_wire || '') +
                    '</td>' +
                    '<td class="num">' +
                    escapeHtml(r.dish_cost != null ? r.dish_cost : '') +
                    '</td>' +
                    '</tr>'
                );
            })
            .join('');
    }

    function onTableInput(ev) {
        const t = ev.target;
        if (!t || !t.classList.contains('qty-in')) return;
        const i = Number(t.dataset.i);
        if (!rows[i]) return;
        rows[i].qty = t.value;
    }

    async function openCreate() {
        deps.showErr('');
        const browse = document.getElementById('browseSection');
        const create = document.getElementById('createSection');
        if (browse) browse.style.display = 'none';
        if (create) create.style.display = 'block';
        const tbody = document.getElementById('createTbody');
        if (tbody) {
            tbody.innerHTML = '<tr><td colspan="6" class="hint">Loading catalog…</td></tr>';
        }
        try {
            const res = await fetch(deps.url(API + '/catalog'));
            const data = await res.json();
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            rows = (data.rows || []).map((r) => ({
                dish_code: r.dish_code,
                dish_name: r.dish_name,
                destination_unit: r.destination_unit || 'gm',
                inventory_scoop_wire: r.inventory_scoop_wire || '',
                dish_cost: r.dish_cost,
                qty: ''
            }));
            if (!rows.length) {
                deps.showErr('No processed dishes found in dishes table.');
                if (create) create.style.display = 'none';
                if (browse) browse.style.display = 'block';
                return;
            }
        } catch (e) {
            deps.showErr(e.message || String(e));
            if (create) create.style.display = 'none';
            if (browse) browse.style.display = 'block';
            return;
        }
        const dateEl = document.getElementById('createBaselineDate');
        const mainDate = document.getElementById('baselineDate');
        if (dateEl && mainDate && mainDate.value) dateEl.value = mainDate.value;
        renderTable();
    }

    function closeCreate() {
        const browse = document.getElementById('browseSection');
        const create = document.getElementById('createSection');
        if (browse) browse.style.display = 'block';
        if (create) create.style.display = 'none';
    }

    async function saveBatch() {
        const dateEl = document.getElementById('createBaselineDate');
        const verifierEl = document.getElementById('createVerifier');
        const baseline_date = dateEl && dateEl.value;
        const verified_by = verifierEl && verifierEl.value;
        if (!baseline_date) {
            deps.showErr('Baseline date is required.');
            return;
        }
        const payload = rows
            .filter((r) => String(r.qty || '').trim() !== '')
            .map((r) => ({
                dish_code: r.dish_code,
                dish_name: r.dish_name,
                qty: r.qty,
                destination_unit: r.destination_unit || 'gm'
            }));
        if (!payload.length) {
            deps.showErr('Enter qty (gm) for at least one dish.');
            return;
        }
        const btn = document.getElementById('saveCreateBtn');
        if (btn) btn.disabled = true;
        try {
            const res = await fetch(deps.url(API + '/create-batch'), {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ baseline_date, verified_by, rows: payload })
            });
            const data = await res.json();
            if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
            if (data.failed && data.failed.length) {
                deps.showFailurePopup(
                    data.failed.map((f) => ({ id: f.dish_code, error: f.error })),
                    data.createdCount || 0
                );
            }
            if (data.createdCount > 0) {
                closeCreate();
                if (deps.onSaved) await deps.onSaved(baseline_date);
            }
        } catch (e) {
            deps.showErr(e.message || String(e));
        } finally {
            if (btn) btn.disabled = false;
        }
    }

    function init(depsIn) {
        deps = depsIn || {};
        const tbody = document.getElementById('createTbody');
        if (tbody) {
            tbody.addEventListener('input', onTableInput);
            tbody.addEventListener('change', onTableInput);
        }
    }

    return { init, openCreate, closeCreate, saveBatch };
})();

globalThis.KitchenProcessedBaselineCreate = KitchenProcessedBaselineCreate;