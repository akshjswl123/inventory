(function () {
  "use strict";

  /** @type {Array<{pgNo:string, destinationUnit:string, scoopItemName:string|null}>} */
  let pgList = [];
  /** @type {Array<{pgNo:string, itemname:string}>} */
  let materialList = [];
  /** @type {Array<{pgNo:string, label:string, searchText:string, displayName:string}>} */
  let catalogOptions = [];
  /** @type {string} */
  let selectedPgNo = "";
  /** @type {Array<object>} */
  let scoopRows = [];
  /** @type {number|null} */
  let editingScoopId = null;

  function $(id) { return document.getElementById(id); }

  function esc(s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }

  function setMsg(text, kind) {
    const el = $("msg");
    if (!el) return;
    el.textContent = text || "";
    el.className = kind || "";
  }

  function selectedPg() {
    return selectedPgNo;
  }

  function currentMeta() {
    return pgList.find(p => p.pgNo === selectedPgNo) || null;
  }

  function wireName(itemName, scoopName, suffix) {
    if (!itemName || !scoopName) return "";
    return itemName + "_" + scoopName + (suffix || "_in");
  }

  function displayItemName(meta) {
    if (!meta) return "";
    if (meta.scoopItemName) return meta.scoopItemName;
    const m = materialList.find(x => x.pgNo === meta.pgNo);
    return m ? m.itemname : "";
  }

  function updateWirePreview() {
    const meta = currentMeta();
    const name = ($("scoopName") && $("scoopName").value.trim()) || "…";
    const item = displayItemName(meta) || "…";
    const el = $("wirePreview");
    if (!el) return;
    el.textContent = "Example wire (in): " + wireName(item, name, "_in");
  }

  function buildCatalogOptions() {
    catalogOptions = pgList.map(p => {
      const aliases = materialList
        .filter(m => m.pgNo === p.pgNo)
        .map(m => m.itemname);
      const displayName = p.scoopItemName || aliases[0] || "";
      const label = displayName
        ? p.pgNo + " — " + displayName
        : p.pgNo;
      const searchText = [p.pgNo, p.scoopItemName, ...aliases]
        .filter(Boolean)
        .join(" ")
        .toLowerCase();
      return { pgNo: p.pgNo, label, searchText, displayName };
    });
  }

  function filterOptions(query) {
    const q = query.trim().toLowerCase();
    if (!q) return catalogOptions.slice(0, 80);
    const tokens = q.split(/\s+/).filter(Boolean);
    return catalogOptions.filter(opt =>
      tokens.every(t => opt.searchText.indexOf(t) >= 0)
    ).slice(0, 80);
  }

  function renderComboList(query) {
    const list = $("pgComboList");
    if (!list) return;
    const opts = filterOptions(query != null ? query : ($("pgSearch") && $("pgSearch").value) || "");
    if (!opts.length) {
      list.innerHTML = '<div class="combo-empty">No match</div>';
      list.classList.add("open");
      return;
    }
    list.innerHTML = opts.map((o, i) =>
      '<div class="combo-opt' + (o.pgNo === selectedPgNo ? " active" : "") + '" role="option" data-pg="' +
      esc(o.pgNo) + '" data-idx="' + i + '">' +
      '<span>' + esc(o.label) + "</span>" +
      '<span class="sec">' + esc(o.displayName ? "pgNo " + o.pgNo : "") + "</span></div>"
    ).join("");
    list.classList.add("open");
    list.querySelectorAll(".combo-opt").forEach(node => {
      node.addEventListener("mousedown", e => {
        e.preventDefault();
        selectPgOption(node.getAttribute("data-pg"));
      });
    });
  }

  function closeComboList() {
    const list = $("pgComboList");
    if (list) list.classList.remove("open");
  }

  function selectPgOption(pgNo) {
    const opt = catalogOptions.find(o => o.pgNo === pgNo);
    selectedPgNo = pgNo || "";
    const inp = $("pgSearch");
    if (inp) inp.value = opt ? opt.label : pgNo;
    closeComboList();
    renderPgMeta();
    loadScoops().catch(e => setMsg(e.message, "err"));
    updateWirePreview();
  }

  function lookupChecks() {
    return {
      in: !!($("lkIn") && $("lkIn").checked),
      out: !!($("lkOut") && $("lkOut").checked),
      reciepe: !!($("lkRec") && $("lkRec").checked),
      inventory: !!($("lkInv") && $("lkInv").checked)
    };
  }

  function setLookupChecks(lk) {
    if ($("lkIn")) $("lkIn").checked = !!(lk && lk.in);
    if ($("lkOut")) $("lkOut").checked = !!(lk && lk.out);
    if ($("lkRec")) $("lkRec").checked = !!(lk && lk.reciepe);
    if ($("lkInv")) $("lkInv").checked = !!(lk && lk.inventory);
  }

  function clearForm() {
    editingScoopId = null;
    if ($("formTitle")) $("formTitle").textContent = "Add scoop";
    if ($("scoopName")) { $("scoopName").disabled = false; $("scoopName").value = ""; }
    if ($("factor")) $("factor").value = "";
    if ($("qtyG")) $("qtyG").value = "";
    if ($("qtyMl")) $("qtyMl").value = "";
    if ($("qtyP")) $("qtyP").value = "";
    if ($("comments")) $("comments").value = "";
    setLookupChecks({ in: false, out: false, reciepe: false, inventory: false });
    if ($("cancelEditBtn")) $("cancelEditBtn").style.display = "none";
    updateWirePreview();
  }

  function fillForm(row) {
    editingScoopId = row.scoopId;
    if ($("formTitle")) $("formTitle").textContent = "Edit scoop v" + row.version;
    if ($("scoopName")) { $("scoopName").value = row.scoopName; $("scoopName").disabled = true; }
    if ($("factor")) $("factor").value = row.factor != null ? row.factor : "";
    if ($("qtyG")) $("qtyG").value = row.qtyInGrams != null ? row.qtyInGrams : "";
    if ($("qtyMl")) $("qtyMl").value = row.qtyInMl != null ? row.qtyInMl : "";
    if ($("qtyP")) $("qtyP").value = row.qtyInPiece != null ? row.qtyInPiece : "";
    if ($("comments")) $("comments").value = row.comments || "";
    setLookupChecks(row.lookups);
    if ($("cancelEditBtn")) $("cancelEditBtn").style.display = "";
    updateWirePreview();
  }

  function renderPgMeta() {
    const meta = currentMeta();
    const el = $("pgMeta");
    if (!el) return;
    if (!meta) {
      el.textContent = "";
      return;
    }
    const item = meta.scoopItemName
      ? 'Scoop catalog name: "' + meta.scoopItemName + '"'
      : "No raw_material_selected_scoop — set on Scoop name aliases page.";
    el.innerHTML =
      "Destination unit: <code>" + esc(meta.destinationUnit) + "</code>. " + esc(item);
  }

  function renderTable() {
    const tbody = $("scoopBody");
    if (!tbody) return;
    const pg = selectedPg();
    if (!pg) {
      tbody.innerHTML = '<tr><td colspan="10">Search and pick a material above.</td></tr>';
      return;
    }
    const meta = currentMeta();
    const item = displayItemName(meta);
    if (!scoopRows.length) {
      tbody.innerHTML = '<tr><td colspan="10">No scoops for this pgNo.</td></tr>';
      return;
    }
    let html = "";
    scoopRows.forEach(row => {
      const inactive = row.status !== "active";
      const trClass = inactive ? ' class="inactive"' : "";
      const lk = row.lookups || {};
      const ex = item ? wireName(item, row.scoopName, "_in") : "";
      const acts =
        '<div class="act-btns">' +
        (inactive ? "" : '<button type="button" class="plain" data-edit="' + row.scoopId + '">Edit</button>') +
        '<button type="button" class="danger" data-del="' + row.scoopId + '">Delete</button>' +
        "</div>";
      html +=
        "<tr" + trClass + ">" +
        "<td><code>" + esc(row.scoopName) + "</code></td>" +
        '<td class="num">' + esc(row.version) + "</td>" +
        '<td><span class="badge' + (inactive ? " off" : "") + '">' + esc(row.status) + "</span></td>" +
        '<td class="num">' + esc(row.factor != null ? row.factor : "") + "</td>" +
        '<td class="ctx">' + (lk.in ? "✓" : "") + "</td>" +
        '<td class="ctx">' + (lk.out ? "✓" : "") + "</td>" +
        '<td class="ctx">' + (lk.reciepe ? "✓" : "") + "</td>" +
        '<td class="ctx">' + (lk.inventory ? "✓" : "") + "</td>" +
        '<td class="wire">' + esc(ex) + "</td>" +
        "<td>" + acts + "</td></tr>";
    });
    tbody.innerHTML = html;
    tbody.querySelectorAll("[data-edit]").forEach(btn => {
      btn.addEventListener("click", () => {
        const id = Number(btn.getAttribute("data-edit"));
        const row = scoopRows.find(r => r.scoopId === id);
        if (row) fillForm(row);
      });
    });
    tbody.querySelectorAll("[data-del]").forEach(btn => {
      btn.addEventListener("click", () => {
        const id = Number(btn.getAttribute("data-del"));
        const row = scoopRows.find(r => r.scoopId === id);
        const label = row
          ? row.scoopName + " v" + row.version + " (" + row.status + ")"
          : "scoop " + id;
        if (!window.confirm("Permanently delete " + label + "? Lookups for this row are removed too.")) return;
        deleteScoop(id);
      });
    });
  }

  async function loadPgList() {
    const res = await fetch("/api/raw-materials-scoop/v2/pg-list");
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || res.statusText);
    pgList = data.rows || [];
    materialList = data.materials || [];
    buildCatalogOptions();
    const keep = selectedPgNo;
    if (keep && catalogOptions.some(o => o.pgNo === keep)) {
      const opt = catalogOptions.find(o => o.pgNo === keep);
      selectedPgNo = keep;
      if ($("pgSearch") && opt) $("pgSearch").value = opt.label;
      await loadScoops();
    } else {
      if (keep) {
        selectedPgNo = "";
        if ($("pgSearch")) $("pgSearch").value = "";
      }
      renderPgMeta();
      renderTable();
    }
  }

  async function loadScoops(opts) {
    opts = opts || {};
    const pg = selectedPg();
    scoopRows = [];
    if (!opts.keepForm) clearForm();
    renderPgMeta();
    if (!pg) {
      renderTable();
      return;
    }
    const inc = $("showInactive") && $("showInactive").checked ? "1" : "0";
    const res = await fetch("/api/raw-materials-scoop/v2?pgNo=" + encodeURIComponent(pg) + "&includeInactive=" + inc);
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || res.statusText);
    scoopRows = data.rows || [];
    renderTable();
  }

  async function deleteScoop(scoopId) {
    setMsg("Deleting…", "");
    try {
      const res = await fetch("/api/raw-materials-scoop/v2/" + encodeURIComponent(scoopId), {
        method: "DELETE",
        headers: { Accept: "application/json" }
      });
      const raw = await res.text();
      let data = {};
      try {
        data = raw ? JSON.parse(raw) : {};
      } catch (_e) {
        throw new Error(
          res.ok ? "Invalid server response" : (raw.slice(0, 80) || res.statusText || "Delete failed")
        );
      }
      if (!res.ok) throw new Error(data.error || res.statusText);
      if (editingScoopId === scoopId) clearForm();
      setMsg("Deleted.", "ok");
      await loadScoops();
    } catch (e) {
      setMsg(e.message || "Delete failed", "err");
    }
  }

  async function save() {
    const pg = selectedPg();
    if (!pg) {
      setMsg("Pick a material from the search box first.", "err");
      return;
    }
    const body = {
      pgNo: pg,
      scoopName: ($("scoopName") && $("scoopName").value.trim()) || "",
      factor: ($("factor") && $("factor").value) || null,
      qtyInGrams: ($("qtyG") && $("qtyG").value) || null,
      qtyInMl: ($("qtyMl") && $("qtyMl").value) || null,
      qtyInPiece: ($("qtyP") && $("qtyP").value) || null,
      comments: ($("comments") && $("comments").value) || null,
      lookups: lookupChecks()
    };
    if (editingScoopId != null) body.scoopId = editingScoopId;

    setMsg("Saving…", "");
    try {
      const res = await fetch("/api/raw-materials-scoop/v2", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || res.statusText);
      let msg = "Scoop created.";
      if (editingScoopId != null) {
        msg = data.versionBumped
          ? "Saved — new version (factor/qty changed). Lookups updated."
          : "Saved — lookups and details updated (same version).";
      }
      setMsg(msg, "ok");
      await loadScoops({ keepForm: false });
    } catch (e) {
      setMsg(e.message || "Save failed", "err");
    }
  }

  function tryPickFromExactPgNo() {
    const raw = ($("pgSearch") && $("pgSearch").value.trim()) || "";
    if (!raw) return;
    const exact = catalogOptions.find(o =>
      o.pgNo.toLowerCase() === raw.toLowerCase() ||
      o.label.toLowerCase() === raw.toLowerCase()
    );
    if (exact) selectPgOption(exact.pgNo);
  }

  function bind() {
    const inp = $("pgSearch");
    if (inp) {
      inp.addEventListener("focus", () => renderComboList(inp.value));
      inp.addEventListener("input", () => {
        const v = inp.value;
        if (selectedPgNo) {
          const opt = catalogOptions.find(o => o.pgNo === selectedPgNo);
          if (!opt || opt.label !== v) selectedPgNo = "";
        }
        renderComboList(v);
      });
      inp.addEventListener("keydown", e => {
        if (e.key === "Enter") {
          e.preventDefault();
          const first = $("pgComboList") && $("pgComboList").querySelector(".combo-opt");
          if (first) selectPgOption(first.getAttribute("data-pg"));
          else tryPickFromExactPgNo();
        }
        if (e.key === "Escape") closeComboList();
      });
      inp.addEventListener("blur", () => {
        setTimeout(() => {
          closeComboList();
          tryPickFromExactPgNo();
        }, 150);
      });
    }
    if ($("reloadBtn")) {
      $("reloadBtn").addEventListener("click", () => {
        loadPgList().catch(e => setMsg(e.message, "err"));
      });
    }
    if ($("showInactive")) {
      $("showInactive").addEventListener("change", () => {
        loadScoops({ keepForm: !!editingScoopId }).catch(e => setMsg(e.message, "err"));
      });
    }
    if ($("saveBtn")) $("saveBtn").addEventListener("click", () => save());
    if ($("cancelEditBtn")) $("cancelEditBtn").addEventListener("click", () => clearForm());
    ["scoopName", "factor"].forEach(id => {
      const el = $(id);
      if (el) el.addEventListener("input", updateWirePreview);
    });
  }

  loadPgList()
    .then(() => {
      renderTable();
      renderPgMeta();
    })
    .catch(e => setMsg(e.message, "err"));
  bind();
  updateWirePreview();
})();