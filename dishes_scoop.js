(function () {
  "use strict";

  /** @type {Array<{dishCode:string, dishName:string, destinationUnit:string, scoopItemName:string|null}>} */
  let dishList = [];
  /** @type {Array<{dishCode:string, label:string, searchText:string, displayName:string}>} */
  let catalogOptions = [];
  /** @type {string} */
  let selectedDishCode = "";
  /** @type {Array<object>} */
  let scoopRows = [];
  /** @type {number|null} */
  let editingScoopId = null;
  /** @type {Array<{key:string, table:string, suffix:string}>} */
  let lookupDefs = [
    { key: "out", table: "dishes_out", suffix: "_out" },
    { key: "reciepe", table: "dishes_reciepe", suffix: "_reciepe" },
    { key: "inventory", table: "dishes_inventory", suffix: "_inventory" }
  ];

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

  function currentMeta() {
    return dishList.find(p => p.dishCode === selectedDishCode) || null;
  }

  function displayItemName(meta) {
    if (!meta) return "";
    return meta.scoopItemName || meta.dishName || "";
  }

  function lookupPresent(lk, key) {
    const v = lk && lk[key];
    if (v && typeof v === "object") return !!v.present;
    return !!v;
  }

  function lookupWire(lk, key) {
    const v = lk && lk[key];
    if (v && typeof v === "object" && v.wire) return v.wire;
    return "";
  }

  function exampleWire(row) {
    const lk = (row && row.lookups) || {};
    return lookupDefs
      .map(def => lookupWire(lk, def.key))
      .filter(Boolean)
      .join(" · ");
  }

  let previewTimer = null;

  function updateWirePreview() {
    const el = $("wirePreview");
    if (!el) return;
    const name = ($("scoopName") && $("scoopName").value.trim()) || "";
    const keys = lookupDefs.filter(def => {
      const box = $("lk-" + def.key);
      return box && box.checked;
    }).map(def => def.key);
    if (!selectedDishCode || !name || !keys.length) {
      el.textContent = "Example wires: —";
      return;
    }
    if (previewTimer) clearTimeout(previewTimer);
    previewTimer = setTimeout(() => {
      const params = new URLSearchParams({
        dishCode: selectedDishCode,
        scoopName: name,
        lookups: keys.join(",")
      });
      fetch("/api/dishes-scoop/v2/preview-wires?" + params.toString())
        .then(res => res.json())
        .then(data => {
          const parts = (data.wires || []).map(w => w.wire).filter(Boolean);
          el.textContent = "Example wires: " + (parts.length ? parts.join(" · ") : "—");
        })
        .catch(() => {
          el.textContent = "Example wires: —";
        });
    }, 120);
  }

  function buildCatalogOptions() {
    catalogOptions = dishList.map(p => {
      const displayName = p.scoopItemName || p.dishName || "";
      const label = displayName
        ? p.dishCode + " — " + displayName
        : p.dishCode;
      const searchText = [p.dishCode, p.dishName, p.scoopItemName]
        .filter(Boolean)
        .join(" ")
        .toLowerCase();
      return { dishCode: p.dishCode, label, searchText, displayName };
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
    const list = $("dishComboList");
    if (!list) return;
    const opts = filterOptions(query != null ? query : ($("dishSearch") && $("dishSearch").value) || "");
    if (!opts.length) {
      list.innerHTML = '<div class="combo-empty">No match</div>';
      list.classList.add("open");
      return;
    }
    list.innerHTML = opts.map((o) =>
      '<div class="combo-opt' + (o.dishCode === selectedDishCode ? " active" : "") + '" role="option" data-code="' +
      esc(o.dishCode) + '">' +
      '<span>' + esc(o.label) + "</span>" +
      '<span class="sec">' + esc(o.dishCode) + "</span></div>"
    ).join("");
    list.classList.add("open");
    list.querySelectorAll(".combo-opt").forEach(node => {
      node.addEventListener("mousedown", e => {
        e.preventDefault();
        selectDishOption(node.getAttribute("data-code"));
      });
    });
  }

  function closeComboList() {
    const list = $("dishComboList");
    if (list) list.classList.remove("open");
  }

  function selectDishOption(dishCode) {
    const opt = catalogOptions.find(o => o.dishCode === dishCode);
    selectedDishCode = dishCode || "";
    const inp = $("dishSearch");
    if (inp) inp.value = opt ? opt.label : dishCode;
    closeComboList();
    renderDishMeta();
    loadScoops().catch(e => setMsg(e.message, "err"));
    updateWirePreview();
  }

  function lookupChecks() {
    const out = {};
    lookupDefs.forEach(def => {
      const el = $("lk-" + def.key);
      out[def.key] = {
        present: !!(el && el.checked),
        suffix: def.suffix,
        table: def.table
      };
    });
    return out;
  }

  function setLookupChecks(lk) {
    lookupDefs.forEach(def => {
      const el = $("lk-" + def.key);
      if (el) el.checked = lookupPresent(lk, def.key);
    });
  }

  function renderLookupHeaders() {
    const tr = document.querySelector("#scoopTable thead tr");
    if (!tr) return;
    const lookupTh = lookupDefs.map(def =>
      '<th class="ctx"><code>' + esc(def.table) + "</code></th>"
    ).join("");
    tr.innerHTML =
      "<th>scoop_name</th>" +
      '<th class="num">version</th>' +
      "<th>status</th>" +
      '<th class="num">factor</th>' +
      '<th class="num">gm</th>' +
      '<th class="num">ml</th>' +
      '<th class="num">piece</th>' +
      lookupTh +
      "<th>example wires</th>" +
      "<th></th>";
  }

  function renderLookupCheckboxes() {
    const host = $("lookupChecks");
    if (!host) return;
    host.innerHTML = lookupDefs.map(def =>
      "<label><input type=\"checkbox\" id=\"lk-" + esc(def.key) + "\" /> " +
      "<code>" + esc(def.table) + "</code> (suffix <code>" + esc(def.suffix) + "</code>)</label>"
    ).join("");
    lookupDefs.forEach(def => {
      const el = $("lk-" + def.key);
      if (el) el.addEventListener("change", () => updateWirePreview());
    });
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
    setLookupChecks({ out: false, reciepe: false, inventory: false });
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

  function renderDishMeta() {
    const meta = currentMeta();
    const el = $("dishMeta");
    if (!el) return;
    if (!meta) {
      el.textContent = "";
      return;
    }
    const dest = (meta.destinationUnit || "gm").toLowerCase();
    if ($("destUnit")) $("destUnit").value = dest;
    el.innerHTML =
      "Destination unit: <code>" +
      esc(dest) +
      "</code>. Selected scoop name: <code>" +
      esc(displayItemName(meta)) +
      "</code>. Changing dest deletes old <code>gm</code>/<code>ml</code>/<code>piece</code> cores; <code>1_portion</code> stays. Fix broken recipe wires here or on the gap page.";
  }

  function renderTable() {
    const tbody = $("scoopBody");
    if (!tbody) return;
    if (!selectedDishCode) {
      tbody.innerHTML = '<tr><td colspan="12">Search and pick a dish above.</td></tr>';
      return;
    }
    const meta = currentMeta();
    if (!scoopRows.length) {
      tbody.innerHTML = '<tr><td colspan="12">No scoops for this dish.</td></tr>';
      return;
    }
    let html = "";
    scoopRows.forEach(row => {
      const inactive = row.status !== "active";
      const trClass = inactive ? ' class="inactive"' : "";
      const lk = row.lookups || {};
      const ex = exampleWire(row);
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
        '<td class="num">' + esc(row.qtyInGrams != null ? row.qtyInGrams : "") + "</td>" +
        '<td class="num">' + esc(row.qtyInMl != null ? row.qtyInMl : "") + "</td>" +
        '<td class="num">' + esc(row.qtyInPiece != null ? row.qtyInPiece : "") + "</td>" +
        lookupDefs.map(def =>
          '<td class="ctx">' + (lookupPresent(lk, def.key) ? "✓" : "") + "</td>"
        ).join("") +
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

  async function loadDishList() {
    const res = await fetch("/api/dishes-scoop/v2/dish-list");
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || res.statusText);
    dishList = data.rows || [];
    if (Array.isArray(data.lookupDefs) && data.lookupDefs.length) {
      lookupDefs = data.lookupDefs;
      renderLookupCheckboxes();
      renderLookupHeaders();
    }
    buildCatalogOptions();
    const keep = selectedDishCode;
    if (keep && catalogOptions.some(o => o.dishCode === keep)) {
      const opt = catalogOptions.find(o => o.dishCode === keep);
      selectedDishCode = keep;
      if ($("dishSearch") && opt) $("dishSearch").value = opt.label;
      await loadScoops();
    } else {
      if (keep) {
        selectedDishCode = "";
        if ($("dishSearch")) $("dishSearch").value = "";
      }
      renderDishMeta();
      renderTable();
    }
  }

  async function loadScoops(opts) {
    opts = opts || {};
    scoopRows = [];
    if (!opts.keepForm) clearForm();
    renderDishMeta();
    if (!selectedDishCode) {
      renderTable();
      return;
    }
    const inc = $("showInactive") && $("showInactive").checked ? "1" : "0";
    const res = await fetch(
      "/api/dishes-scoop/v2?dishCode=" + encodeURIComponent(selectedDishCode) + "&includeInactive=" + inc
    );
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || res.statusText);
    if (Array.isArray(data.lookupDefs) && data.lookupDefs.length) {
      lookupDefs = data.lookupDefs;
      renderLookupCheckboxes();
      renderLookupHeaders();
    }
    scoopRows = data.rows || [];
    renderTable();
  }

  async function deleteScoop(scoopId) {
    setMsg("Deleting…", "");
    try {
      const res = await fetch("/api/dishes-scoop/v2/" + encodeURIComponent(scoopId), {
        method: "DELETE",
        headers: { Accept: "application/json" }
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.error || res.statusText);
      if (editingScoopId === scoopId) clearForm();
      setMsg("Deleted.", "ok");
      await loadScoops();
    } catch (e) {
      setMsg(e.message || "Delete failed", "err");
    }
  }

  function maybePrefillOnePortion() {
    if (editingScoopId != null) return;
    const name = ($("scoopName") && $("scoopName").value.trim().toLowerCase()) || "";
    if (name !== "1_portion") return;
    if ($("factor") && !$("factor").value) $("factor").value = "250";
    if ($("qtyG") && !$("qtyG").value) $("qtyG").value = "250";
    if ($("comments") && !$("comments").value) {
      $("comments").value = "temp default: factor 250 gm = 1 portion (per-dish sizes TBD)";
    }
    const lkOut = $("lk-out");
    const lkRec = $("lk-reciepe");
    if (lkOut) lkOut.checked = true;
    if (lkRec) lkRec.checked = true;
  }

  async function applyDest() {
    if (!selectedDishCode) {
      setMsg("Pick a dish from the search box first.", "err");
      return;
    }
    const dest = ($("destUnit") && $("destUnit").value) || "";
    const meta = currentMeta();
    const oldDest = (meta && meta.destinationUnit) || "gm";
    const ok = window.confirm(
      "Set destination unit from " + oldDest + " to " + dest + "?\n\n" +
      "This updates dishes_default_scoop_destination_unit only (does not delete other scoop cores). " +
      "Dest core gets reciepe + out lookups if missing."
    );
    if (!ok) return;
    setMsg("Applying dest…", "");
    try {
      const res = await fetch("/api/dishes-scoop/v2/destination", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ dishCode: selectedDishCode, destinationUnit: dest })
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || res.statusText);
      if (meta) meta.destinationUnit = dest;
      setMsg(
        "Dest is now " + dest + ". " +
        (data.destScoopCreated ? "Created " + dest + " core with reciepe + out lookups. " : "Dest core reciepe + out lookups set. ") +
        "Other scoop cores were not deleted.",
        "ok"
      );
      await loadDishList();
    } catch (e) {
      setMsg(e.message || "Dest change failed", "err");
    }
  }

  async function save() {
    if (!selectedDishCode) {
      setMsg("Pick a dish from the search box first.", "err");
      return;
    }
    const dest = ($("destUnit") && $("destUnit").value) || (currentMeta() && currentMeta().destinationUnit) || "gm";
    const body = {
      dishCode: selectedDishCode,
      destinationUnit: dest,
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
      const res = await fetch("/api/dishes-scoop/v2", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || res.statusText);
      const meta = currentMeta();
      if (meta) meta.destinationUnit = dest;
      let msg = "Scoop created.";
      if (editingScoopId != null) {
        msg = data.versionBumped
          ? "Saved — new version (factor/qty changed). Lookups updated."
          : "Saved — lookups and details updated (same version).";
      }
      setMsg(msg, "ok");
      await loadDishList();
    } catch (e) {
      setMsg(e.message || "Save failed", "err");
    }
  }

  function tryPickFromExact() {
    const raw = ($("dishSearch") && $("dishSearch").value.trim()) || "";
    if (!raw) return;
    const exact = catalogOptions.find(o =>
      o.dishCode.toLowerCase() === raw.toLowerCase() ||
      o.label.toLowerCase() === raw.toLowerCase()
    );
    if (exact) selectDishOption(exact.dishCode);
  }

  function bind() {
    const inp = $("dishSearch");
    if (inp) {
      inp.addEventListener("focus", () => renderComboList(inp.value));
      inp.addEventListener("input", () => {
        const v = inp.value;
        if (selectedDishCode) {
          const opt = catalogOptions.find(o => o.dishCode === selectedDishCode);
          if (!opt || opt.label !== v) selectedDishCode = "";
        }
        renderComboList(v);
      });
      inp.addEventListener("keydown", e => {
        if (e.key === "Enter") {
          e.preventDefault();
          const first = $("dishComboList") && $("dishComboList").querySelector(".combo-opt");
          if (first) selectDishOption(first.getAttribute("data-code"));
          else tryPickFromExact();
        }
        if (e.key === "Escape") closeComboList();
      });
      inp.addEventListener("blur", () => {
        setTimeout(() => {
          closeComboList();
          tryPickFromExact();
        }, 150);
      });
    }
    if ($("reloadBtn")) {
      $("reloadBtn").addEventListener("click", () => {
        loadDishList().catch(e => setMsg(e.message, "err"));
      });
    }
    if ($("showInactive")) {
      $("showInactive").addEventListener("change", () => {
        loadScoops({ keepForm: !!editingScoopId }).catch(e => setMsg(e.message, "err"));
      });
    }
    if ($("applyDestBtn")) $("applyDestBtn").addEventListener("click", () => applyDest());
    if ($("saveBtn")) $("saveBtn").addEventListener("click", () => save());
    if ($("cancelEditBtn")) $("cancelEditBtn").addEventListener("click", () => clearForm());
    ["scoopName", "factor"].forEach(id => {
      const el = $(id);
      if (el) el.addEventListener("input", () => {
        if (id === "scoopName") maybePrefillOnePortion();
        updateWirePreview();
      });
    });
    renderLookupCheckboxes();
    renderLookupHeaders();
  }

  loadDishList()
    .then(() => {
      renderTable();
      renderDishMeta();
    })
    .catch(e => setMsg(e.message, "err"));
  bind();
  updateWirePreview();
})();
