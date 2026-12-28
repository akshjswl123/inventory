'use strict';

(function () {
  const API_KEY = 'materialConsumptionApiBase';
  const DEFAULT_BASE = 'http://localhost:3050';

  let lastRows = [];
  let lastMeta = {};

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

  function initApiBar() {
    const bar = document.getElementById('apiBar');
    if (!bar) return;
    if (isServer()) {
      bar.style.display = 'none';
      return;
    }
    bar.style.display = 'flex';
    const el = document.getElementById('apiBase');
    if (el) {
      try {
        el.value = localStorage.getItem(API_KEY) || DEFAULT_BASE;
      } catch (e) {
        el.value = DEFAULT_BASE;
      }
    }
    const btn = document.getElementById('connectBtn');
    if (btn) {
      btn.addEventListener('click', function () {
        const inp = document.getElementById('apiBase');
        const v = inp && String(inp.value || '').trim().replace(/\/$/, '');
        try {
          if (v) localStorage.setItem(API_KEY, v);
        } catch (e) { /* ignore */ }
        loadSaved();
      });
    }
  }

  function setMsg(text, kind) {
    const el = document.getElementById('msg');
    if (!el) return;
    el.textContent = text || '';
    el.className = kind || '';
  }

  function esc(v) {
    return String(v == null ? '' : v)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function fmt(n, digits) {
    if (n == null || n === '' || !Number.isFinite(Number(n))) return '';
    return Number(n).toLocaleString('en-IN', {
      minimumFractionDigits: digits,
      maximumFractionDigits: digits
    });
  }

  function dates() {
    const s = document.getElementById('startDate');
    const e = document.getElementById('endDate');
    return {
      startDate: s ? s.value : '',
      endDate: e ? e.value : ''
    };
  }

  function render(data) {
    lastRows = data.rows || [];
    lastMeta = data.totals || {};
    const tbody = document.getElementById('body');
    const tfoot = document.getElementById('foot');
    const meta = document.getElementById('meta');
    const stats = document.getElementById('stats');
    if (!tbody) return;
    tbody.innerHTML = '';
    if (!lastRows.length) {
      tbody.innerHTML = '<tr><td colspan="9" class="empty">No rows for this window. Click Run report to compute.</td></tr>';
      if (tfoot) tfoot.innerHTML = '';
      if (stats) stats.innerHTML = '';
      if (meta) meta.textContent = data.startDate + ' to ' + data.endDate + ' — 0 rows.';
      return;
    }
    lastRows.forEach(function (r) {
      const tr = document.createElement('tr');
      tr.innerHTML =
        '<td>' + esc(r.pgNo) + '</td>' +
        '<td>' + esc(r.itemName) + '</td>' +
        '<td>' + esc(r.destinationUnit) + '</td>' +
        '<td class="num">' + esc(fmt(r.initialStock, 2)) + '</td>' +
        '<td class="num">' + esc(fmt(r.purchases, 2)) + '</td>' +
        '<td class="num">' + esc(fmt(r.finalStock, 2)) + '</td>' +
        '<td class="num">' + esc(fmt(r.consumedQty, 2)) + '</td>' +
        '<td class="num">' + esc(fmt(r.ratePerUnit, 4)) + '</td>' +
        '<td class="num">' + esc(fmt(r.consumedValue, 2)) + '</td>';
      tbody.appendChild(tr);
    });
    const totalVal = lastMeta.consumedValue != null ? lastMeta.consumedValue : 0;
    if (tfoot) {
      tfoot.innerHTML =
        '<tr><td colspan="8">Total consumed value</td>' +
        '<td class="num">' + esc(fmt(totalVal, 2)) + '</td></tr>';
    }
    if (stats) {
      stats.innerHTML =
        '<div>Total cost consumed<br><strong>₹ ' + esc(fmt(totalVal, 2)) + '</strong></div>' +
        '<div>Materials<br><strong>' + lastRows.length + '</strong></div>';
    }
    if (meta) {
      meta.textContent =
        data.startDate + ' to ' + data.endDate +
        ' — ' + lastRows.length + ' material(s). ' +
        'Qty is in each pg destination unit (do not sum mixed units).';
    }
  }

  async function runRefresh() {
    const d = dates();
    setMsg('Computing…', '');
    const btn = document.getElementById('runBtn');
    if (btn) btn.disabled = true;
    try {
      const res = await fetch(url('/api/material-consumption/refresh'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(d)
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
      render(data);
      setMsg('Saved to material_consumption_report.', 'ok');
    } catch (e) {
      setMsg(e.message, 'err');
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  async function loadSaved() {
    const d = dates();
    setMsg('Loading…', '');
    try {
      const q = '?startDate=' + encodeURIComponent(d.startDate) +
        '&endDate=' + encodeURIComponent(d.endDate);
      const res = await fetch(url('/api/material-consumption' + q));
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || data.detail || res.statusText);
      render(data);
      setMsg(data.rows && data.rows.length ? '' : 'No saved rows — click Run report.', '');
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  function exportCsv() {
    if (!lastRows.length) {
      setMsg('Nothing to export.', 'err');
      return;
    }
    const headers = [
      'pgNo', 'itemName', 'destinationUnit', 'initialStock', 'purchases',
      'finalStock', 'consumedQty', 'ratePerUnit', 'consumedValue'
    ];
    function cell(v) {
      const s = v == null ? '' : String(v);
      if (/[",\n]/.test(s)) return '"' + s.replace(/"/g, '""') + '"';
      return s;
    }
    const lines = [headers.join(',')];
    lastRows.forEach(function (r) {
      lines.push(headers.map(function (h) { return cell(r[h]); }).join(','));
    });
    lines.push('Total consumed value,,,,,,,,' + (lastMeta.consumedValue != null ? lastMeta.consumedValue : ''));
    const blob = new Blob([lines.join('\n')], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'material_consumption_' + (dates().startDate) + '_' + (dates().endDate) + '.csv';
    a.click();
    URL.revokeObjectURL(a.href);
  }

  function bind() {
    initApiBar();
    const runBtn = document.getElementById('runBtn');
    const loadBtn = document.getElementById('loadBtn');
    const exportBtn = document.getElementById('exportBtn');
    if (runBtn) runBtn.addEventListener('click', runRefresh);
    if (loadBtn) loadBtn.addEventListener('click', loadSaved);
    if (exportBtn) exportBtn.addEventListener('click', exportCsv);
    loadSaved();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', bind);
  } else {
    bind();
  }
})();
