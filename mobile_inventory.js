'use strict';

(function () {
  const state = {
    mode: 'in',
    editing: false,
    isNew: false,
    catalog: null,
    inSourceIds: null,
    outId: null,
    inHeader: { vendor: '', dt: '', billNo: '', billTotal: '' },
    outHeader: { category: '', dt: '', tm: '', issuedTo: '', commonTag: '', totalQty: 0 },
    lines: []
  };

  const el = {
    tabIn: document.getElementById('tabIn'),
    tabOut: document.getElementById('tabOut'),
    dt: document.getElementById('dt'),
    loadBtn: document.getElementById('loadBtn'),
    newBtn: document.getElementById('newBtn'),
    msg: document.getElementById('msg'),
    list: document.getElementById('list'),
    sheet: document.getElementById('sheet'),
    sheetTitle: document.getElementById('sheetTitle'),
    sheetHint: document.getElementById('sheetHint'),
    headerFields: document.getElementById('headerFields'),
    lines: document.getElementById('lines'),
    addLineBtn: document.getElementById('addLineBtn'),
    sheetBar: document.getElementById('sheetBar'),
    closeBtn: document.getElementById('closeBtn'),
    editBtn: document.getElementById('editBtn'),
    saveBtn: document.getElementById('saveBtn'),
    deleteBtn: document.getElementById('deleteBtn'),
    picker: document.getElementById('picker'),
    pickerTitle: document.getElementById('pickerTitle'),
    pickerSearch: document.getElementById('pickerSearch'),
    pickerOpts: document.getElementById('pickerOpts'),
    pickerClose: document.getElementById('pickerClose')
  };

  let pickerCtx = null;

  function todayIso() {
    const d = new Date();
    const m = String(d.getMonth() + 1).padStart(2, '0');
    const day = String(d.getDate()).padStart(2, '0');
    return d.getFullYear() + '-' + m + '-' + day;
  }

  function setMsg(text, kind) {
    el.msg.textContent = text || '';
    el.msg.className = kind || '';
  }

  function esc(v) {
    return String(v == null ? '' : v)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function num(v) {
    const n = Number(v);
    return Number.isFinite(n) ? n : 0;
  }

  async function readJson(res) {
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.detail || data.error || res.statusText);
    return data;
  }

  async function ensureCatalog() {
    if (state.catalog) return state.catalog;
    const res = await fetch('/api/static-data');
    state.catalog = await readJson(res);
    return state.catalog;
  }

  function pickerOptions() {
    const kind = pickerCtx && pickerCtx.kind;
    const q = String((el.pickerSearch && el.pickerSearch.value) || '')
      .trim()
      .toLowerCase();
    let rows = [];
    if (kind === 'vendor') {
      rows = ((state.catalog && state.catalog.VENDORS) || []).map((v) => ({
        value: v,
        label: v
      }));
    } else if (kind === 'category') {
      rows = ((state.catalog && state.catalog.CATEGORIES) || []).map((v) => ({
        value: v,
        label: v
      }));
    } else if (kind === 'item') {
      rows = ((state.catalog && state.catalog.CATALOG) || []).map((r) => ({
        value: r.itemname,
        label: r.itemname,
        sec: r.pgNo,
        pgNo: r.pgNo
      }));
    } else if (kind === 'scoop') {
      const i = pickerCtx.lineIndex;
      const pg = state.lines[i] ? state.lines[i].pgNo : '';
      rows = scoopsForPg(pg, state.mode).map((v) => ({ value: v, label: v, sec: pg }));
    }
    if (!q) return rows.slice(0, 200);
    return rows
      .filter((r) => {
        const hay = (r.label + ' ' + (r.sec || '')).toLowerCase();
        return hay.indexOf(q) !== -1;
      })
      .slice(0, 200);
  }

  function renderPicker() {
    if (!el.pickerOpts) return;
    if (!state.catalog) {
      el.pickerOpts.innerHTML = '<p class="picker-empty">Loading catalog…</p>';
      return;
    }
    const rows = pickerOptions();
    if (!rows.length) {
      const kind = pickerCtx && pickerCtx.kind;
      const extra =
        kind === 'scoop'
          ? ' Pick an item with a pgNo first, or type a scoop name after Close.'
          : '';
      el.pickerOpts.innerHTML = '<p class="picker-empty">No matches.' + extra + '</p>';
      return;
    }
    el.pickerOpts.innerHTML = rows
      .map((r, idx) => {
        return (
          '<button type="button" class="picker-opt" data-idx="' +
          idx +
          '"><span>' +
          esc(r.label) +
          '</span>' +
          (r.sec ? '<span class="sec">' + esc(r.sec) + '</span>' : '') +
          '</button>'
        );
      })
      .join('');
    el.pickerOpts.querySelectorAll('.picker-opt').forEach((btn) => {
      btn.addEventListener('click', () => {
        const opt = rows[Number(btn.getAttribute('data-idx'))];
        if (opt) applyPick(opt);
      });
    });
  }

  async function openPicker(kind, lineIndex) {
    pickerCtx = { kind: kind, lineIndex: lineIndex };
    const titles = {
      vendor: 'Vendor',
      category: 'Category',
      item: 'Item',
      scoop: state.mode === 'out' ? 'Scoop Out' : 'Scoop In'
    };
    el.pickerTitle.textContent = titles[kind] || 'Choose';
    el.pickerSearch.value = '';
    el.picker.hidden = false;
    el.pickerSearch.focus();
    renderPicker();
    try {
      await ensureCatalog();
      renderPicker();
    } catch (e) {
      el.pickerOpts.innerHTML = '<p class="picker-empty">' + esc(e.message) + '</p>';
    }
  }

  function closePicker() {
    el.picker.hidden = true;
    pickerCtx = null;
  }

  function applyPick(opt) {
    const kind = pickerCtx && pickerCtx.kind;
    const i = pickerCtx && pickerCtx.lineIndex;
    closePicker();
    if (kind === 'vendor') {
      state.inHeader.vendor = opt.value;
      const inp = document.getElementById('fVendor');
      if (inp) inp.value = opt.value;
      return;
    }
    if (kind === 'category') {
      state.outHeader.category = opt.value;
      const inp = document.getElementById('fCategory');
      if (inp) inp.value = opt.value;
      return;
    }
    const line = state.lines[i];
    if (!line) return;
    if (kind === 'item') {
      line.itemname = opt.value;
      if (opt.pgNo) line.pgNo = opt.pgNo;
      const scoops = scoopsForPg(line.pgNo, state.mode);
      if (scoops.length === 1) {
        if (state.mode === 'in') line.scoopIn = scoops[0];
        else line.scoopOut = scoops[0];
      }
    } else if (kind === 'scoop') {
      if (state.mode === 'in') line.scoopIn = opt.value;
      else line.scoopOut = opt.value;
    }
    renderLines();
  }

  function bindPickButtons(root) {
    if (!root) return;
    root.querySelectorAll('[data-pick]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const kind = btn.getAttribute('data-pick');
        const idx = btn.getAttribute('data-i');
        openPicker(kind, idx == null || idx === '' ? null : Number(idx));
      });
    });
  }

  function catalogEntry(itemname) {
    const name = String(itemname || '').trim().toLowerCase();
    const list = (state.catalog && state.catalog.CATALOG) || [];
    return list.find((r) => String(r.itemname || '').trim().toLowerCase() === name) || null;
  }

  function scoopsForPg(pgNo, kind) {
    const pg = String(pgNo || '').trim().toLowerCase();
    const key = kind === 'out' ? 'scoop_out' : 'scoop_in';
    const list =
      kind === 'out'
        ? (state.catalog && state.catalog.SCOOP_OUT_CATALOG) || []
        : (state.catalog && state.catalog.SCOOP_IN_CATALOG) || [];
    return list
      .filter((r) => String(r.pgNo || '').trim().toLowerCase() === pg)
      .map((r) => r[key])
      .filter(Boolean);
  }

  function setMode(mode) {
    state.mode = mode === 'out' ? 'out' : 'in';
    el.tabIn.classList.toggle('active', state.mode === 'in');
    el.tabOut.classList.toggle('active', state.mode === 'out');
    el.newBtn.textContent = state.mode === 'in' ? 'New bill' : 'New out';
    closeSheet();
    loadList();
  }

  async function loadList() {
    const dt = el.dt.value.trim();
    if (!dt) {
      setMsg('Pick a date.', 'err');
      return;
    }
    setMsg('Loading…');
    el.list.innerHTML = '';
    try {
      if (state.mode === 'in') {
        const res = await fetch('/api/orders?' + new URLSearchParams({ dt }));
        const data = await readJson(res);
        renderInList(data.records || []);
        setMsg((data.records || []).length + ' bill(s) for ' + dt);
      } else {
        const res = await fetch('/api/inventory-out?' + new URLSearchParams({ dt }));
        const data = await readJson(res);
        renderOutList(data.records || []);
        setMsg((data.records || []).length + ' issuance(s) for ' + dt);
      }
      ensureCatalog().catch(() => {});
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  function renderInList(records) {
    if (!records.length) {
      el.list.innerHTML = '<p class="empty">No bills for this date.</p>';
      return;
    }
    el.list.innerHTML = '';
    records.forEach((rec) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'card';
      btn.innerHTML =
        '<strong>' +
        esc(rec.billNo || '(no bill no)') +
        '</strong><div class="meta">' +
        esc(rec.vendor || '') +
        ' · ' +
        esc(rec.lineCount) +
        ' line(s) · total ' +
        esc(rec.billTotal != null ? rec.billTotal : '') +
        '</div>';
      btn.addEventListener('click', () => openIn(rec.billNo, rec.dt));
      el.list.appendChild(btn);
    });
  }

  function renderOutList(records) {
    if (!records.length) {
      el.list.innerHTML = '<p class="empty">No issuances for this date.</p>';
      return;
    }
    el.list.innerHTML = '';
    records.forEach((rec) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'card';
      btn.innerHTML =
        '<strong>#' +
        esc(rec.id) +
        ' ' +
        esc(rec.category || '') +
        '</strong><div class="meta">' +
        esc(rec.tm || 'no time') +
        ' · ' +
        esc(rec.lineCount) +
        ' line(s) · qty ' +
        esc(rec.totalQty != null ? rec.totalQty : '') +
        '</div>';
      btn.addEventListener('click', () => openOut(rec.id));
      el.list.appendChild(btn);
    });
  }

  function openSheet() {
    el.sheet.hidden = false;
    el.sheet.classList.add('open');
    el.sheetBar.hidden = false;
    window.scrollTo(0, 0);
  }

  function closeSheet() {
    el.sheet.classList.remove('open');
    el.sheet.hidden = true;
    el.sheetBar.hidden = true;
    state.editing = false;
    state.isNew = false;
  }

  function setEditing(on) {
    state.editing = !!on;
    el.editBtn.hidden = state.editing;
    el.saveBtn.hidden = !state.editing;
    el.addLineBtn.hidden = !state.editing;
    el.deleteBtn.hidden = !(state.mode === 'out' && state.editing && state.outId && !state.isNew);
    renderHeader();
    renderLines();
  }

  function emptyInLine() {
    return { itemname: '', pgNo: '', scoopIn: '', qty: '', rate: '', itemTotal: '', comments: '' };
  }

  function emptyOutLine() {
    return { itemname: '', pgNo: '', scoopOut: '', qty: '', comments: '' };
  }

  function renderHeader() {
    const disabled = state.editing ? '' : ' disabled';
    const badge = state.editing
      ? '<span class="badge edit">edit</span>'
      : '<span class="badge">view</span>';
    if (state.mode === 'in') {
      const h = state.inHeader;
      el.sheetTitle.innerHTML = 'Bill ' + esc(h.billNo || (state.isNew ? '(new)' : '')) + badge;
      el.headerFields.innerHTML =
        '<div class="grid">' +
        '<div class="span2"><label>Vendor</label><div class="pickwrap"><input id="fVendor" value="' +
        esc(h.vendor) +
        '"' +
        disabled +
        ' />' +
        (state.editing
          ? '<button type="button" class="pick" data-pick="vendor">Pick</button>'
          : '') +
        '</div></div>' +
        '<div><label>Date</label><input type="date" id="fDt" value="' +
        esc(h.dt) +
        '"' +
        disabled +
        ' /></div>' +
        '<div><label>Bill No</label><input id="fBillNo" value="' +
        esc(h.billNo) +
        '"' +
        disabled +
        ' /></div>' +
        '<div class="span2"><label>Bill total</label><input id="fBillTotal" inputmode="decimal" value="' +
        esc(h.billTotal) +
        '"' +
        disabled +
        ' /></div>' +
        '</div>';
    } else {
      const h = state.outHeader;
      el.sheetTitle.innerHTML =
        'Out #' + esc(state.outId || (state.isNew ? 'new' : '')) + ' ' + badge;
      el.headerFields.innerHTML =
        '<div class="grid">' +
        '<div class="span2"><label>Category</label><div class="pickwrap"><input id="fCategory" value="' +
        esc(h.category) +
        '"' +
        disabled +
        ' />' +
        (state.editing
          ? '<button type="button" class="pick" data-pick="category">Pick</button>'
          : '') +
        '</div></div>' +
        '<div><label>Date</label><input type="date" id="fDt" value="' +
        esc(h.dt) +
        '"' +
        disabled +
        ' /></div>' +
        '<div><label>Time</label><input type="time" id="fTm" value="' +
        esc(h.tm || '') +
        '"' +
        disabled +
        ' /></div>' +
        '<div class="span2"><label>Issued to</label><input id="fIssuedTo" value="' +
        esc(h.issuedTo || '') +
        '"' +
        disabled +
        ' /></div>' +
        '<div class="span2"><label>Common tag / comments</label><input id="fCommonTag" value="' +
        esc(h.commonTag || '') +
        '"' +
        disabled +
        ' /></div>' +
        '</div>';
    }
    if (state.editing) bindPickButtons(el.headerFields);
  }

  function bindLineInputs(i, wrap) {
    wrap.querySelectorAll('[data-k]').forEach((inp) => {
      inp.addEventListener('input', () => onLineInput(i, inp));
      inp.addEventListener('change', () => onLineChange(i, inp, wrap));
    });
    const rm = wrap.querySelector('[data-remove]');
    if (rm) rm.addEventListener('click', () => {
      state.lines.splice(i, 1);
      renderLines();
    });
  }

  function onLineInput(i, inp) {
    const line = state.lines[i];
    if (!line) return;
    line[inp.getAttribute('data-k')] = inp.value;
  }

  function onLineChange(i, inp, wrap) {
    const line = state.lines[i];
    if (!line) return;
    const k = inp.getAttribute('data-k');
    line[k] = inp.value;
    if (k === 'itemname') {
      const hit = catalogEntry(inp.value);
      if (hit) {
        line.itemname = hit.itemname;
        line.pgNo = hit.pgNo;
        const pg = wrap.querySelector('[data-k="pgNo"]');
        if (pg) pg.value = hit.pgNo;
      }
    }
    if (state.mode === 'in' && (k === 'qty' || k === 'rate')) {
      const q = num(line.qty);
      const r = num(line.rate);
      if (q && r) {
        line.itemTotal = String(Math.round(q * r * 10000) / 10000);
        const tot = wrap.querySelector('[data-k="itemTotal"]');
        if (tot) tot.value = line.itemTotal;
      }
    }
  }

  function renderLines() {
    const disabled = state.editing ? '' : ' disabled';
    el.lines.innerHTML = '';
    state.lines.forEach((line, i) => {
      const wrap = document.createElement('div');
      wrap.className = 'line';
      wrap.innerHTML =
        '<h3>#' +
        (i + 1) +
        '</h3>' +
        '<div class="grid">' +
        '<div class="span2"><label>Item</label><div class="pickwrap"><input data-i="' +
        i +
        '" data-k="itemname" value="' +
        esc(line.itemname) +
        '"' +
        disabled +
        ' />' +
        (state.editing
          ? '<button type="button" class="pick" data-pick="item" data-i="' + i + '">Pick</button>'
          : '') +
        '</div></div>' +
        '<div><label>Pg No</label><input data-i="' +
        i +
        '" data-k="pgNo" value="' +
        esc(line.pgNo) +
        '"' +
        disabled +
        ' /></div>' +
        '<div><label>' +
        (state.mode === 'in' ? 'Scoop In' : 'Scoop Out') +
        '</label><div class="pickwrap"><input data-i="' +
        i +
        '" data-k="' +
        (state.mode === 'in' ? 'scoopIn' : 'scoopOut') +
        '" value="' +
        esc(state.mode === 'in' ? line.scoopIn : line.scoopOut) +
        '"' +
        disabled +
        ' />' +
        (state.editing
          ? '<button type="button" class="pick" data-pick="scoop" data-i="' + i + '">Pick</button>'
          : '') +
        '</div></div>' +
        '<div><label>Qty</label><input data-i="' +
        i +
        '" data-k="qty" inputmode="decimal" value="' +
        esc(line.qty) +
        '"' +
        disabled +
        ' /></div>' +
        (state.mode === 'in'
          ? '<div><label>Rate</label><input data-i="' +
            i +
            '" data-k="rate" inputmode="decimal" value="' +
            esc(line.rate) +
            '"' +
            disabled +
            ' /></div>' +
            '<div class="span2"><label>Item total</label><input data-i="' +
            i +
            '" data-k="itemTotal" inputmode="decimal" value="' +
            esc(line.itemTotal) +
            '"' +
            disabled +
            ' /></div>'
          : '') +
        '<div class="span2"><label>Comments</label><input data-i="' +
        i +
        '" data-k="comments" value="' +
        esc(line.comments) +
        '"' +
        disabled +
        ' /></div>' +
        '</div>' +
        (state.editing
          ? '<div class="line-actions"><button type="button" class="danger" data-remove>Remove</button></div>'
          : '');
      el.lines.appendChild(wrap);
      if (state.editing) {
        bindLineInputs(i, wrap);
        bindPickButtons(wrap);
      }
    });
    if (!state.lines.length) {
      el.lines.innerHTML = '<p class="empty">No lines.</p>';
    }
  }

  function readLinesFromDom() {
    el.lines.querySelectorAll('.line').forEach((wrap, i) => {
      const line = state.lines[i];
      if (!line) return;
      wrap.querySelectorAll('[data-k]').forEach((inp) => {
        line[inp.getAttribute('data-k')] = inp.value;
      });
    });
  }

  function readHeaderFromDom() {
    if (state.mode === 'in') {
      state.inHeader = {
        vendor: (document.getElementById('fVendor') || {}).value || '',
        dt: (document.getElementById('fDt') || {}).value || '',
        billNo: (document.getElementById('fBillNo') || {}).value || '',
        billTotal: (document.getElementById('fBillTotal') || {}).value || ''
      };
    } else {
      state.outHeader = {
        category: (document.getElementById('fCategory') || {}).value || '',
        dt: (document.getElementById('fDt') || {}).value || '',
        tm: (document.getElementById('fTm') || {}).value || '',
        issuedTo: (document.getElementById('fIssuedTo') || {}).value || '',
        commonTag: (document.getElementById('fCommonTag') || {}).value || '',
        totalQty: state.lines.reduce((s, l) => s + num(l.qty), 0)
      };
    }
  }

  async function openIn(billNo, dt) {
    try {
      const params = new URLSearchParams({ billNo: String(billNo || '').trim() });
      const date = String(dt || el.dt.value || '').slice(0, 10);
      if (date) params.set('dt', date);
      const res = await fetch('/api/orders/by-bill?' + params);
      const data = await readJson(res);
      const o = data.order || {};
      state.isNew = false;
      state.inSourceIds = data.sourceOrderIds || null;
      state.inHeader = {
        vendor: o.vendor || '',
        dt: String(o.dt || date).slice(0, 10),
        billNo: o.billNo || billNo,
        billTotal: ''
      };
      state.lines = (o.items || []).map((r) => ({
        itemname: r.itemname || '',
        pgNo: r.pgNo || r.pgno || '',
        scoopIn: r.scoopIn || '',
        qty: r.qty != null ? String(r.qty) : '',
        rate: r.rate != null ? String(r.rate) : '',
        itemTotal: r.itemTotal != null ? String(r.itemTotal) : '',
        comments: r.comments || ''
      }));
      const sum = state.lines.reduce((s, l) => s + num(l.itemTotal), 0);
      state.inHeader.billTotal = String(sum);
      el.sheetHint.textContent = state.inSourceIds
        ? 'Loaded order(s) #' + state.inSourceIds.join(', ') + '. View only until Edit.'
        : 'View only until Edit.';
      openSheet();
      setEditing(false);
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  async function openOut(id) {
    try {
      const res = await fetch('/api/inventory-out/' + encodeURIComponent(id));
      const data = await readJson(res);
      state.isNew = false;
      state.outId = data.id;
      state.outHeader = {
        category: data.category || '',
        dt: String(data.dt || '').slice(0, 10),
        tm: data.tm || '',
        issuedTo: data.issuedTo || '',
        commonTag: data.commonTag || '',
        totalQty: data.totalQty
      };
      state.lines = (data.items || []).map((r) => ({
        itemname: r.itemname || '',
        pgNo: r.pgNo || r.pgno || '',
        scoopOut: r.scoopOut || '',
        qty: r.qty != null ? String(r.qty) : '',
        comments: r.comments || ''
      }));
      el.sheetHint.textContent = 'Issuance #' + data.id + '. View only until Edit.';
      openSheet();
      setEditing(false);
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  async function startNew() {
    try {
      ensureCatalog().catch(() => {});
      const dt = el.dt.value || todayIso();
      state.isNew = true;
      if (state.mode === 'in') {
        state.inSourceIds = null;
        state.inHeader = { vendor: '', dt: dt, billNo: '', billTotal: '' };
        state.lines = [emptyInLine()];
        el.sheetHint.textContent = 'New bill. Fill vendor, date, bill no, and lines.';
      } else {
        state.outId = null;
        state.outHeader = { category: '', dt: dt, tm: '', issuedTo: '', commonTag: '', totalQty: 0 };
        state.lines = [emptyOutLine()];
        el.sheetHint.textContent = 'New issuance. Fill category, date, and lines.';
      }
      openSheet();
      setEditing(true);
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  async function save() {
    readHeaderFromDom();
    readLinesFromDom();
    try {
      if (state.mode === 'in') {
        const h = state.inHeader;
        if (!h.vendor.trim() || !h.dt || !h.billNo.trim()) {
          throw new Error('Vendor, date, and bill no are required.');
        }
        const items = state.lines
          .filter((l) => String(l.itemname || '').trim())
          .map((l) => ({
            itemname: String(l.itemname).trim(),
            pgNo: String(l.pgNo || '').trim(),
            scoopIn: String(l.scoopIn || '').trim(),
            qty: num(l.qty),
            rate: l.rate === '' || l.rate == null ? null : num(l.rate),
            itemTotal: num(l.itemTotal),
            comments: String(l.comments || '').trim()
          }));
        if (!items.length) throw new Error('At least one item is required.');
        const billTotal = h.billTotal === '' ? items.reduce((s, i) => s + num(i.itemTotal), 0) : num(h.billTotal);
        const payload = {
          vendor: h.vendor.trim(),
          dt: h.dt,
          billNo: h.billNo.trim(),
          billTotal,
          items
        };
        if (state.inSourceIds && state.inSourceIds.length) {
          payload.consolidateOrderIds = state.inSourceIds;
        }
        const res = await fetch('/api/orders', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload)
        });
        const data = await readJson(res);
        state.inSourceIds = [data.id];
        setMsg((data.message || 'Saved') + ' #' + data.id, 'ok');
      } else {
        const h = state.outHeader;
        if (!h.category.trim() || !h.dt) throw new Error('Category and date are required.');
        const items = state.lines
          .filter((l) => String(l.itemname || '').trim())
          .map((l) => ({
            itemname: String(l.itemname).trim(),
            pgNo: String(l.pgNo || '').trim(),
            scoopOut: String(l.scoopOut || '').trim(),
            qty: num(l.qty),
            comments: String(l.comments || '').trim()
          }));
        if (!items.length) throw new Error('At least one item is required.');
        const totalQty = items.reduce((s, i) => s + num(i.qty), 0);
        const payload = {
          category: h.category.trim(),
          dt: h.dt,
          tm: h.tm || null,
          time: h.tm || null,
          issuedTo: h.issuedTo || '',
          commonTag: h.commonTag || '',
          totalQty,
          items
        };
        if (state.outId) payload.inventoryOutId = state.outId;
        const res = await fetch('/api/inventory-out', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload)
        });
        const data = await readJson(res);
        state.outId = data.id;
        state.isNew = false;
        setMsg((data.message || 'Saved') + ' #' + data.id, 'ok');
      }
      setEditing(false);
      await loadList();
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  async function deleteOut() {
    if (!state.outId) return;
    if (!confirm('Permanently delete issuance #' + state.outId + '?')) return;
    try {
      const res = await fetch('/api/inventory-out/' + encodeURIComponent(state.outId), {
        method: 'DELETE'
      });
      await readJson(res);
      setMsg('Deleted #' + state.outId, 'ok');
      closeSheet();
      await loadList();
    } catch (e) {
      setMsg(e.message, 'err');
    }
  }

  function init() {
    if (!el.dt.value) el.dt.value = todayIso();
    el.tabIn.addEventListener('click', () => setMode('in'));
    el.tabOut.addEventListener('click', () => setMode('out'));
    el.loadBtn.addEventListener('click', () => loadList());
    el.newBtn.addEventListener('click', () => startNew());
    el.closeBtn.addEventListener('click', () => closeSheet());
    el.editBtn.addEventListener('click', () => {
      setEditing(true);
      ensureCatalog().catch((e) => setMsg(e.message, 'err'));
    });
    if (el.pickerClose) el.pickerClose.addEventListener('click', () => closePicker());
    if (el.pickerSearch) {
      el.pickerSearch.addEventListener('input', () => renderPicker());
    }
    el.saveBtn.addEventListener('click', () => save());
    el.deleteBtn.addEventListener('click', () => deleteOut());
    el.addLineBtn.addEventListener('click', () => {
      state.lines.push(state.mode === 'in' ? emptyInLine() : emptyOutLine());
      renderLines();
    });
    const params = new URLSearchParams(location.search);
    const tab = String(params.get('tab') || '').toLowerCase();
    const dt = String(params.get('dt') || '').slice(0, 10);
    if (dt) el.dt.value = dt;
    if (tab === 'out') state.mode = 'out';
    el.tabIn.classList.toggle('active', state.mode === 'in');
    el.tabOut.classList.toggle('active', state.mode === 'out');
    el.newBtn.textContent = state.mode === 'in' ? 'New bill' : 'New out';
    loadList().then(() => {
      const billNo = String(params.get('billNo') || '').trim();
      const outId = String(params.get('outId') || params.get('id') || '').trim();
      if (state.mode === 'in' && billNo) return openIn(billNo, el.dt.value);
      if (state.mode === 'out' && outId) return openOut(outId);
    });
  }

  document.addEventListener('DOMContentLoaded', init);
})();
