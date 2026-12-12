import './style.css';
import './app.css';

import {ApplyPlan, CleanStep, CreatePlanFiltered, CreatePlanFromPaths, DiscardPlan, DryRunCleanup, ExcludePlanPaths, GetAvailableSteps, GetCategories, PendingPlan, ScanBloat, ScanInventory} from '../wailsjs/go/main/App';
import {barPercent, formatBytes, labelClass, signedDelta, sparklinePoints, spotSizeText} from './scan-format.mjs';
import {TAB_NAMES, isTabName, tabForCard} from './tabs.mjs';

// Only these steps can be written to a plan; the others clean system caches.
const PLAN_STEPS = ['dup', 'big'];

document.querySelector('#app').innerHTML = `
  <div class="container">
    <header class="topbar">
      <div class="logo" aria-hidden="true">🧹</div>
      <div class="topbar-text">
        <h1>Güvenli Temizlik</h1>
        <p class="subtitle">Ölç → planla → gözden geçir → uygula. Silme yalnızca onaylı plandan olur.</p>
      </div>
      <div class="spacer"></div>
      <div class="fs-mini">
        <div id="fs-text">Ev · ölçüm bekleniyor</div>
        <div class="fs-bar"><i id="fs-fill"></i></div>
      </div>
      <div class="status-pill" id="statusPill" title="Hazır. Hiçbir dosya silinmez."><span class="dot"></span><span id="statusText">Hazır</span></div>
    </header>

    <nav class="tabbar" role="tablist" aria-label="Bölümler">
      <button class="tab active" data-tab="temizlik" role="tab" aria-selected="true">Temizlik</button>
      <button class="tab" data-tab="envanter" role="tab" aria-selected="false">Envanter</button>
      <button class="tab" data-tab="tarama" role="tab" aria-selected="false">Tarama</button>
    </nav>

    <div class="content-scroll" id="panel-temizlik">
      <section>
        <div class="step-title">
          <span class="no">1</span><h2>Temizlik adımları</h2>
          <span class="note">Sistem adımları doğrudan, dosya adımları plan ile çalışır</span>
          <span class="spacer"></span>
          <button id="btn-select-all" class="btn-link">Tümünü seç</button>
          <button id="btn-select-none" class="btn-link">Hiçbirini seçme</button>
        </div>
        <div class="steps-grid" id="steps-grid"></div>
        <p class="hint">
          Plan/uygula yalnızca dosya adımlarını (<code>dup</code>, <code>big</code>) kapsar.
          APT, günlük, npm gibi sistem adımları uçbirimdeki betikle çalıştırılır; Dry-Run hepsini raporlar.
        </p>
      </section>

      <section id="cats-section" class="cats-section dim">
        <div class="step-title">
          <span class="no">2</span><h2>Kategoriler</h2>
          <span class="note" id="cat-note">yalnızca dup / big için — dosya adımı seçince etkinleşir</span>
        </div>
        <div class="chips" id="cats-grid"></div>
      </section>

      <section>
        <div class="step-title">
          <span class="no">3</span><h2>Sonuçlar</h2>
          <span class="note">ölçüm hiçbir şeyi silmez — özet kartları ve ham günlük</span>
        </div>
        <div id="results">
          <div class="result-empty" id="results-empty">Henüz sonuç yok. Plan oluşturursanız özeti burada görünür; envanter ve tarama sonuçları ilgili sekmelerdedir.</div>
        </div>
      </section>
    </div>

    <div class="content-scroll" id="panel-envanter" hidden>
      <div id="results-envanter">
        <div class="result-empty">Henüz envanter ölçümü yok. Aşağıdan Envanter düğmesiyle ölçüm yapın.</div>
      </div>
    </div>

    <div class="content-scroll" id="panel-tarama" hidden>
      <div id="results-tarama">
        <div class="result-empty">Henüz tarama sonucu yok. Aşağıdan Sistem Tara düğmesiyle ölçüm yapın.</div>
      </div>
    </div>

    <div class="actionbar">
      <div class="group">
        <button id="btn-scan" class="btn secondary">Sistem Tara</button>
        <button id="btn-inventory" class="btn secondary">Envanter</button>
      </div>
      <div class="spacer"></div>
      <span class="apply-note" id="apply-note">Uygula için önce plan oluşturun</span>
      <div class="group">
        <button id="btn-dryrun" class="btn secondary">Dry-Run</button>
        <button id="btn-plan" class="btn primary">Plan Oluştur</button>
        <button id="btn-apply" class="btn danger" disabled>Uygula</button>
      </div>
    </div>

    <div class="drawer" id="drawer">
      <div class="drawer-head" id="drawer-head" role="button" tabindex="0" aria-expanded="false">
        <span class="chev">▸</span><span>Çıktı günlüğü</span>
        <span class="meta" id="drawer-meta">henüz çıktı yok</span>
        <span class="spacer"></span>
        <button id="btn-copy" class="copy-btn" type="button">Kopyala</button>
        <button id="btn-clear" class="btn-link" type="button">Temizle</button>
      </div>
      <div class="drawer-body"><pre class="output" id="output">Çıktı burada görünecek...</pre></div>
    </div>
  </div>

  <div class="modal" id="modal" hidden>
    <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="modal-title">
      <h2 id="modal-title">Temizliği uygula?</h2>
      <p>Plandaki dosyalar kalıcı olarak silinecek. Bu işlem geri alınamaz.</p>
      <ul class="modal-list" id="modal-list"></ul>
      <p class="modal-warning">Her yol silinmeden hemen önce yeniden doğrulanır; plandan sonra değişen ya da silinmiş dosyalar atlanır.</p>
      <div class="modal-actions">
        <button id="btn-cancel-apply" class="btn secondary">Vazgeç</button>
        <button id="btn-confirm-apply" class="btn danger ready">Onayla ve uygula</button>
      </div>
    </div>
  </div>
`;

const statusPill = document.getElementById("statusPill");
const statusTextEl = document.getElementById("statusText");
const outputEl = document.getElementById("output");
const drawerEl = document.getElementById("drawer");
const drawerHeadEl = document.getElementById("drawer-head");
const drawerMetaEl = document.getElementById("drawer-meta");
const resultsEl = document.getElementById("results");
const resultsEmptyEl = document.getElementById("results-empty");
const invResultsEl = document.getElementById("results-envanter");
const scanResultsEl = document.getElementById("results-tarama");
const TAB_RESULTS = {temizlik: resultsEl, envanter: invResultsEl, tarama: scanResultsEl};
const catsSectionEl = document.getElementById("cats-section");
const catNoteEl = document.getElementById("cat-note");
const fsTextEl = document.getElementById("fs-text");
const fsFillEl = document.getElementById("fs-fill");
const applyNoteEl = document.getElementById("apply-note");
const modalEl = document.getElementById("modal");
const modalListEl = document.getElementById("modal-list");
const stepsGrid = document.getElementById("steps-grid");
const catsGrid = document.getElementById("cats-grid");
const btnPlan = document.getElementById("btn-plan");
const btnApply = document.getElementById("btn-apply");
const btnDryRun = document.getElementById("btn-dryrun");
const btnScan = document.getElementById("btn-scan");
const btnInventory = document.getElementById("btn-inventory");
const btnClear = document.getElementById("btn-clear");
const btnCopy = document.getElementById("btn-copy");
const btnConfirmApply = document.getElementById("btn-confirm-apply");
const btnCancelApply = document.getElementById("btn-cancel-apply");

let availableSteps = [];
let availableCategories = [];
let currentPlan = null;
let excludedPaths = new Set();
let busy = false;

// Load and render steps, then restore a plan left by an interrupted apply.
GetAvailableSteps()
  .then((steps) => {
    availableSteps = steps || [];
    renderSteps();
    return PendingPlan();
  })
  .then((plan) => {
    if (plan && plan.fileCount > 0) {
      renderPlan(plan);
      showStatus(
        `Yarım kalan plan geri yüklendi: ${plan.fileCount} dosya. “Uygula” kaldığı yerden devam eder; silinmiş dosyalar atlanır.`,
        "success"
      );
    }
  })
  .catch((err) => {
    console.error(err);
    if (availableSteps.length === 0) {
      stepsGrid.innerHTML = `<p class="error-text">Adımlar yüklenemedi.</p>`;
    }
  });
GetCategories()
  .then((cats) => {
    availableCategories = cats || [];
    renderCategories();
  })
  .catch((err) => {
    console.error(err);
  });

function isPlanStepId(id) {
  return PLAN_STEPS.includes(id);
}

function renderSteps() {
  stepsGrid.innerHTML = availableSteps.map((s) => `
    <label class="step-card${isPlanStepId(s.id) ? ' file-step' : ''}">
      <span class="row">
        <input type="checkbox" class="step-cb" value="${escapeHTML(s.id)}" checked>
        <span class="step-name">${escapeHTML(s.id)}</span>
        <span class="tag ${isPlanStepId(s.id) ? 'file' : 'sys'}">${isPlanStepId(s.id) ? 'PLAN İLE' : 'SİSTEM'}</span>
      </span>
      <span class="step-desc">${escapeHTML(s.label)}</span>
    </label>
  `).join("");
  syncStepCards();
  syncCats();
}

function renderCategories() {
  catsGrid.innerHTML = availableCategories.map((c) => `
    <label class="chip"><input type="checkbox" class="cat-cb" value="${escapeHTML(c.id)}"><span>${escapeHTML(c.label)}</span></label>
  `).join("");
  syncCats();
}

// Keep card/chip visuals in sync with the hidden checkboxes.
function syncStepCards() {
  document.querySelectorAll('.step-card').forEach((card) => {
    const cb = card.querySelector('.step-cb');
    card.classList.toggle('on', !!cb?.checked);
  });
}

function syncCats() {
  document.querySelectorAll('.chip').forEach((chip) => {
    const cb = chip.querySelector('.cat-cb');
    chip.classList.toggle('on', !!cb?.checked);
  });
  const hasFileStep = getSelectedSteps().some(isPlanStepId);
  catsSectionEl.classList.toggle('dim', !hasFileStep);
  catNoteEl.textContent = hasFileStep
    ? 'yalnızca dup / big için — etkin'
    : 'yalnızca dup / big için — dosya adımı seçince etkinleşir';
}

function stepLabel(id) {
  const step = availableSteps.find((s) => s.id === id);
  return step ? step.label : id;
}

function getSelectedSteps() {
  return Array.from(document.querySelectorAll(".step-cb:checked"))
    .map((cb) => cb.value);
}

function getSelectedCategories() {
  return Array.from(document.querySelectorAll(".cat-cb:checked"))
    .map((cb) => cb.value);
}

// Paths and labels come from the filesystem/backend, so they are escaped
// before going into innerHTML.
function escapeHTML(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  }[c]));
}

function showStatus(text, kind = "") {
  statusTextEl.innerText = text;
  statusPill.className = kind ? `status-pill ${kind}` : "status-pill";
  statusPill.title = text;
}

// Colour the script's status tokens in the log without touching the text
// itself (input is already escaped).
function colorizeLog(escaped) {
  return escaped
    .replace(/\[(TAMAM|OK|PASS)\]/g, '<span class="ok">[$1]</span>')
    .replace(/\[(DİKKAT|UYARI)\]/g, '<span class="warn">[$1]</span>')
    .replace(/\[(HATA|FAIL)\]/g, '<span class="err">[$1]</span>')
    .replace(/(^|\n)(DİKKAT|UYARI|HATA):/g, '$1<span class="warn">$2:</span>');
}

function setOutput(text, label, open = true) {
  const body = text && String(text).trim() ? String(text) : "(Boş çıktı)";
  outputEl.innerHTML = colorizeLog(escapeHTML(body));
  drawerMetaEl.textContent = `son işlem: ${label} · ${body.split("\n").length} satır`;
  if (open) {
    drawerEl.classList.add('open');
    drawerHeadEl.setAttribute('aria-expanded', 'true');
  }
}

function toggleDrawer() {
  const open = drawerEl.classList.toggle('open');
  drawerHeadEl.setAttribute('aria-expanded', open ? 'true' : 'false');
}

drawerHeadEl.addEventListener('click', (event) => {
  if (event.target.closest('button')) return;
  toggleDrawer();
});
drawerHeadEl.addEventListener('keydown', (event) => {
  if (event.key === 'Enter' || event.key === ' ') {
    event.preventDefault();
    toggleDrawer();
  }
});

btnCopy.onclick = async () => {
  const text = outputEl.textContent || "";
  let ok = true;
  try {
    await navigator.clipboard.writeText(text);
  } catch (e) {
    const ta = document.createElement('textarea');
    ta.value = text;
    document.body.appendChild(ta);
    ta.select();
    try {
      ok = document.execCommand('copy');
    } catch (_) {
      ok = false;
    }
    ta.remove();
  }
  if (ok) {
    const old = btnCopy.innerText;
    btnCopy.innerText = 'Kopyalandı ✓';
    setTimeout(() => { btnCopy.innerText = old; }, 1400);
    showStatus("Çıktı panoya kopyalandı.", "success");
  } else {
    showStatus("Kopyalama desteklenmiyor; günlüğü seçip kopyalayın.", "error");
  }
};

function syncApply() {
  const ready = !busy && currentPlan !== null && currentPlan.fileCount > 0;
  btnApply.disabled = !ready;
  btnApply.classList.toggle('ready', ready);
  applyNoteEl.textContent = ready
    ? 'plan bekliyor — silinen her yol yeniden doğrulanır'
    : 'Uygula için önce plan oluşturun';
}

function setBusy(value) {
  busy = value;
  btnPlan.disabled = value;
  btnDryRun.disabled = value;
  btnScan.disabled = value;
  btnInventory.disabled = value;
  btnConfirmApply.disabled = value;
  syncApply();
}

// Result cards live in their tab panels (plan → temizlik, inv → envanter,
// scan → tarama), newest first. Each panel's empty placeholder shows only
// while no card exists there.
function refreshResultsEmpty() {
  resultsEmptyEl.style.display = resultsEl.querySelector('.result-card') ? 'none' : '';
  for (const el of [invResultsEl, scanResultsEl]) {
    const has = el.querySelector('.result-card');
    el.querySelectorAll('.result-empty').forEach((p) => { p.style.display = has ? 'none' : ''; });
  }
}

function showCard(id, html) {
  removeCard(id);
  const card = document.createElement('div');
  card.className = 'result-card';
  card.id = id;
  card.innerHTML = html;
  TAB_RESULTS[tabForCard(id)].prepend(card);
  refreshResultsEmpty();
  return card;
}

function removeCard(id) {
  document.getElementById(id)?.remove();
  refreshResultsEmpty();
}

// Sekmeler: temizlik / envanter / tarama bölümleri tek pencerede değişir;
// sayfa kaymaz, her bölüm gerekiyorsa kendi içinde kayar.
function activateTab(name) {
  document.querySelectorAll('.tab').forEach((t) => {
    const on = t.dataset.tab === name;
    t.classList.toggle('active', on);
    t.setAttribute('aria-selected', String(on));
  });
  for (const n of TAB_NAMES) {
    document.getElementById('panel-' + n).hidden = n !== name;
  }
}
document.querySelector('.tabbar')?.addEventListener('click', (e) => {
  const tab = e.target.closest('.tab');
  if (tab && isTabName(tab.dataset.tab)) activateTab(tab.dataset.tab);
});

// A changed selection makes the prepared plan stale: it must be rebuilt. The
// backend drops it too, so it is not offered again after a restart.
function invalidatePlan() {
  DiscardPlan().catch((err) => console.error(err));
  if (currentPlan === null) {
    return;
  }
  excludedPaths = new Set();
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus("Adım seçimi değişti. Planı yeniden oluşturun.");
}

stepsGrid.addEventListener("change", (event) => {
  if (event.target.classList.contains("step-cb")) {
    syncStepCards();
    syncCats();
    invalidatePlan();
  }
});
document.addEventListener("change", (event) => {
  if (event.target.classList && event.target.classList.contains("cat-cb")) {
    syncCats();
    invalidatePlan();
  }
});

document.getElementById("btn-select-all").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = true));
  syncStepCards();
  syncCats();
  invalidatePlan();
};

document.getElementById("btn-select-none").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = false));
  syncStepCards();
  syncCats();
  invalidatePlan();
};

function renderPlan(plan) {
  currentPlan = plan;
  const steps = plan.steps || [];
  const maxBytes = Math.max(1, ...steps.map((s) => s.bytes || 0));
  const rows = steps.map((step) => `
    <div class="bar-row plan-row">
      <span class="p" title="${escapeHTML(stepLabel(step.id))}">${escapeHTML(step.id)}</span>
      <div class="bar-track"><i style="width:${barPercent(step.bytes, maxBytes)}%"></i></div>
      <span class="v">${step.count} dosya</span>
      <span class="v">${formatBytes(step.bytes)}</span>
    </div>
  `).join("");
  const missingChip = plan.missing > 0
    ? `<span class="stat warn">${plan.missing} dosya artık yok (atlandı)</span>` : '';
  showCard('planCard', `
    <div class="result-head">
      <h3>📋 Plan hazır</h3><span class="when">uygulama her yolu silmeden önce yeniden doğrular</span>
      <div class="stat-chips">
        <span class="stat"><b>${plan.fileCount}</b> dosya</span>
        <span class="stat"><b>${formatBytes(plan.totalBytes)}</b></span>
        ${missingChip}
      </div>
    </div>
    ${rows}
    <p class="card-note">“Uygula”ya bastığınızda onay penceresi açılır; dosyaları tek tek hariç tutabilirsiniz.</p>
  `);
  syncApply();
}

// The backend caps step.paths, so the rest of the step is only a count.
function renderConfirmStep(step) {
  const paths = step.paths || [];
  const remaining = step.count - paths.length;
  return `
    <li class="modal-group">
      <div class="modal-group-head">
        <span>${escapeHTML(step.id)} — ${escapeHTML(stepLabel(step.id))}</span>
        <span>${step.count} dosya · ${formatBytes(step.bytes)}</span>
      </div>
      <input class="path-filter" data-step="${escapeHTML(step.id)}" placeholder="Yolda ara..." />
      <ul class="modal-paths" id="paths-${escapeHTML(step.id)}">
        ${paths.map((path) => `<li data-path="${escapeHTML(path.toLowerCase())}"><label><input type="checkbox" class="path-cb" value="${escapeHTML(path)}" ${excludedPaths.has(path) ? '' : 'checked'}> <code>${escapeHTML(path)}</code></label></li>`).join("")}
        ${remaining > 0 ? `<li class="modal-more">+${remaining} dosya daha…</li>` : ""}
      </ul>
    </li>
  `;
}

function openConfirm() {
  if (currentPlan === null) {
    return;
  }
  modalListEl.innerHTML = (currentPlan.steps || []).map(renderConfirmStep).join("");
  modalListEl.querySelectorAll('.path-cb').forEach((cb) => {
    cb.addEventListener('change', () => {
      if (cb.checked) excludedPaths.delete(cb.value); else excludedPaths.add(cb.value);
    });
  });
  modalListEl.querySelectorAll('.path-filter').forEach((inp) => {
    inp.addEventListener('input', () => {
      const step = inp.dataset.step;
      const q = inp.value.toLowerCase();
      const list = document.getElementById('paths-' + step);
      if (!list) return;
      list.querySelectorAll('li[data-path]').forEach((li) => {
        li.style.display = (!q || li.dataset.path.includes(q)) ? '' : 'none';
      });
    });
  });
  modalEl.hidden = false;
  btnConfirmApply.focus();
}

function closeConfirm() {
  modalEl.hidden = true;
  btnApply.focus();
}

btnPlan.onclick = async () => {
  const selected = getSelectedSteps();
  if (selected.length === 0) {
    showStatus("En az bir adım seçmelisiniz.", "error");
    return;
  }
  if (!selected.some(isPlanStepId)) {
    showStatus("Plan yalnızca dosya adımlarını kapsar (dup, big). Sistem adımları için Dry-Run kullanın.", "error");
    return;
  }

  setBusy(true);
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus("Plan hazırlanıyor... hiçbir dosya silinmez", "running");
  setOutput("Bekleyin...", 'plan', false);

  try {
    const plan = await CreatePlanFiltered(selected, getSelectedCategories());
    setOutput(plan.output, 'plan oluşturuldu');
    if (plan.fileCount === 0) {
      showStatus("Planda dosya yok; uygulanacak bir şey bulunamadı.", "error");
    } else {
      renderPlan(plan);
      showStatus("Plan hazır. Uygulamak için “Uygula”ya basın.", "success");
    }
  } catch (err) {
    const msg = String(err);
    setOutput(msg, 'plan oluşturulamadı');
    showStatus("Plan oluşturulamadı: " + msg, "error");
  } finally {
    setBusy(false);
  }
};

btnApply.onclick = () => {
  if (busy || currentPlan === null) {
    return;
  }
  openConfirm();
};

btnCancelApply.onclick = closeConfirm;
btnConfirmApply.onclick = async () => {
  closeConfirm();
  setBusy(true);
  showStatus("Temizlik uygulanıyor...", "running");
  setOutput("Bekleyin...", 'uygulama', false);

  try {
    if (excludedPaths.size > 0) {
      await ExcludePlanPaths(Array.from(excludedPaths));
    }
    const output = await ApplyPlan();
    setOutput(output, 'uygulama');
    currentPlan = null;
    excludedPaths = new Set();
    removeCard('planCard');
    syncApply();
    showStatus("Uygulama tamamlandı. Ayrıntılar çıktı günlüğünde.", "success");
  } catch (err) {
    setOutput(String(err), 'uygulama');
    // Plan hata ya da kesintide korunur; aynı planla yeniden denemek zaten
    // silinmiş dosyaları atlar.
    showStatus("Uygulama yarıda kaldı. Plan korundu: “Uygula” ile kaldığı yerden devam edebilirsiniz.", "error");
  } finally {
    setBusy(false);
  }
};

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !modalEl.hidden && !busy) {
    closeConfirm();
  }
});

btnDryRun.onclick = async () => {
  const selected = getSelectedSteps();
  if (selected.length === 0) {
    showStatus("En az bir adım seçmelisiniz.", "error");
    return;
  }

  setBusy(true);
  showStatus(`Dry-run çalışıyor (${selected.length} adım)... dosya silinmez`, "running");
  setOutput("Bekleyin...", 'dry-run', false);

  try {
    const result = await DryRunCleanup(selected);
    setOutput(result, 'dry-run');
    showStatus("Dry-run tamamlandı. Hiçbir dosya silinmedi.", "success");
  } catch (err) {
    setOutput(String(err), 'dry-run');
    showStatus("Hata oluştu (günlüğe bakın)", "error");
  } finally {
    setBusy(false);
  }
};

// The scan ranks known space hogs and names the safe next step. Rows whose step
// is a system step get a "Temizle" button (dry-run first, then confirmed run).
function renderScan(scan) {
  const spots = scan.spots || [];
  if (spots.length === 0) {
    removeCard('scanCard');
    return;
  }
  const maxBytes = Math.max(1, ...spots.filter((s) => s.status === 'ok').map((s) => s.bytes || 0));
  const rows = spots.map((spot, i) => `
    <div class="scan-row${spot.status !== 'ok' ? ' dim' : ''}">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(spot.path)}">${escapeHTML(spot.path)}</span>
        <span class="scan-desc">${escapeHTML(spot.label)}${spot.hint ? ` · ${escapeHTML(spot.hint)}` : ''}</span>
      </span>
      <div class="bar-track"><i style="width:${spot.status === 'ok' ? barPercent(spot.bytes, maxBytes) : 0}%"></i></div>
      <span class="v">${spotSizeText(spot)}</span>
      ${spot.step ? `<button class="btn-link scan-clean-btn" data-index="${i}">Temizle</button>` : '<span></span>'}
    </div>
  `).join("");
  const card = showCard('scanCard', `
    <div class="result-head">
      <h3>🔍 Sistem taraması</h3><span class="when">ölçüm silmez; "Temizle" önce dry-run gösterir</span>
      <div class="stat-chips">
        <span class="stat"><b>${spots.length}</b> konum</span>
        <span class="stat"><b>${formatBytes(scan.totalBytes)}</b></span>
      </div>
    </div>
    ${rows}
  `);

  // Each row's button cleans that spot: dry-run first, then a confirmed run.
  card.querySelectorAll('.scan-clean-btn').forEach((btn) => {
    btn.onclick = () => runSpotClean(spots[Number(btn.dataset.index)]);
  });
}

// Runs a single scan spot's cleanup: dry-run first (read-only preview), then — only
// after the user confirms — the real step. System steps only; file steps go
// through the plan/apply flow.
async function runSpotClean(spot) {
  if (busy || !spot?.step) return;
  setBusy(true);
  showStatus(`Dry-run: ${spot.step}...`, "running");
  setOutput("Bekleyin...", 'dry-run', false);
  let dryRunOk = false;
  try {
    const result = await DryRunCleanup([spot.step]);
    setOutput(result, 'dry-run');
    dryRunOk = true;
    showStatus(`Dry-run tamamlandı: ${spot.step}.`, "success");
  } catch (err) {
    setOutput(String(err), 'dry-run');
    showStatus("Dry-run başarısız (günlüğe bakın).", "error");
  } finally {
    setBusy(false);
  }
  if (!dryRunOk) return;

  // Ask before doing anything destructive. The dry-run above is the preview.
  const ok = window.confirm(
    `"${spot.step}" adımı gerçekten çalıştırılsın mı?\n\n` +
    `Konum: ${spot.path}\n` +
    `Ölçülen: ${spotSizeText(spot)}\n\n` +
    `Bu işlem geri alınamaz.`
  );
  if (!ok) {
    showStatus("İptal edildi. Hiçbir dosya silinmedi.", "");
    return;
  }

  setBusy(true);
  showStatus(`${spot.step} çalıştırılıyor...`, "running");
  setOutput("Bekleyin...", spot.step, false);
  try {
    const result = await CleanStep(spot.step);
    setOutput(result, spot.step);
    // Refresh scan list so sizes reflect the cleanup; keep the clean output.
    try {
      const scan = await ScanBloat();
      renderScan(scan);
    } catch (e) {
      console.error(e);
    }
    showStatus(`${spot.step} tamamlandı.`, "success");
  } catch (err) {
    setOutput(String(err), spot.step);
    showStatus("Adım başarısız (günlüğe bakın).", "error");
  } finally {
    setBusy(false);
  }
}

btnScan.onclick = async () => {
  activateTab('tarama');
  setBusy(true);
  showStatus("Sistem taranıyor... hiçbir dosya silinmez", "running");
  setOutput("Bekleyin...", 'sistem taraması', false);

  try {
    const scan = await ScanBloat();
    setOutput(scan.output, 'sistem taraması');
    renderScan(scan);
    showStatus(
      `Tarama tamamlandı: ${scan.spots.length} konum, ölçülen toplam ${formatBytes(scan.totalBytes)}. Hiçbir dosya silinmedi.`,
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'sistem taraması');
    showStatus("Sistem taraması yapılamadı (günlüğe bakın).", "error");
  } finally {
    setBusy(false);
  }
};

// The home filesystem meter in the top bar follows the latest inventory.
function updateFsMini(fs) {
  if (!fs || !fs.totalBytes) return;
  fsTextEl.innerHTML =
    `Ev · <b>${formatBytes(fs.totalBytes)}</b> toplam, <b>${formatBytes(fs.availableBytes)}</b> boş`;
  const usedPct = barPercent(fs.usedBytes, fs.totalBytes);
  fsFillEl.style.width = `${usedPct}%`;
  const freeRatio = fs.availableBytes / fs.totalBytes;
  fsFillEl.style.background = freeRatio <= 0.1 ? '#ef4444' : freeRatio <= 0.25 ? '#f59e0b' : '#22c55e';
}

// The inventory tracks where space actually sits (directory rollups) and
// what grew since the last snapshot. Labels such as "korumali" mean the file
// is measured but never offered for deletion. Top-file rows carry no action;
// growers below can be picked into a plan (applying re-verifies every path).
function renderInventory(inv) {
  const dirs = [...(inv.dirs || [])].sort((a, b) => (b.diskBytes || 0) - (a.diskBytes || 0));
  const files = inv.topFiles || [];
  if (dirs.length === 0 && files.length === 0) {
    removeCard('invCard');
    return;
  }
  updateFsMini(inv.filesystem);

  const chips = [`<span class="stat"><b>${inv.trackedFiles || 0}</b> izlenen dosya</span>`,
    `<span class="stat">diskte <b>${formatBytes(inv.totalDiskBytes)}</b></span>`];
  if (inv.changes?.hasPrevious && inv.changes.deltaDiskBytes != null) {
    const d = signedDelta(inv.changes.deltaDiskBytes);
    chips.push(`<span class="stat">fark <span class="${d.kind}">${d.text}</span></span>`);
  }
  if (inv.openDeletedBytes > 0) {
    chips.push(`<span class="stat">silinmiş-açık <b>${formatBytes(inv.openDeletedBytes)}</b></span>`);
  }
  if (!inv.complete) {
    chips.push(`<span class="stat warn">KISMİ tarama</span>`);
  }

  const maxDir = Math.max(1, dirs[0]?.diskBytes || 0);
  const dirRows = dirs.slice(0, 8).map((d) => {
    const sd = signedDelta(d.deltaDiskBytes);
    return `
    <div class="bar-row">
      <span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span>
      <div class="bar-track"><i style="width:${barPercent(d.diskBytes, maxDir)}%"></i></div>
      <span class="v">${formatBytes(d.diskBytes)}</span>
      <span class="d ${sd.kind}">${sd.text}</span>
    </div>`;
  }).join('');
  const moreDirs = dirs.length > 8
    ? `<div class="more-note">+${dirs.length - 8} dizin daha — tamamı çıktı günlüğünde</div>` : '';

  const fileRows = files.slice(0, 6).map((f) => `
    <div class="file-row">
      <span class="p" title="${escapeHTML(f.path)}">${escapeHTML(f.path)}</span>
      ${(f.labels || []).map((l) => `<span class="${labelClass(l)}">${escapeHTML(l)}</span>`).join('')}
      <span class="s">${formatBytes(f.diskBytes)}</span>
    </div>
  `).join('');
  const moreFiles = files.length > 6
    ? `<div class="more-note">+${files.length - 6} dosya daha — tamamı çıktı günlüğünde</div>` : '';

  let trend = '';
  const history = inv.history || [];
  if (history.length >= 2) {
    const td = signedDelta(history[history.length - 1].totalDiskBytes - history[0].totalDiskBytes);
    const growDir = dirs.reduce((best, d) =>
      (d.deltaDiskBytes || 0) > (best?.deltaDiskBytes || 0) ? d : best, null);
    const growText = growDir && growDir.deltaDiskBytes > 0
      ? ` — artışın çoğu <span class="mono">${escapeHTML(growDir.path)}</span> altında.` : '.';
    trend = `<div class="trend-note">İlk görüntüden bu yana toplam fark: <b class="${td.kind}">${td.text}</b>${growText}</div>`;
  }

  const growing = (inv.growing || []).filter((g) => (g.deltaDiskBytes || 0) > 0);
  let growBlock = '';
  if (growing.length > 0) {
    const growRows = growing.slice(0, 8).map((g) => `
    <label class="file-row grow-row">
      <input type="checkbox" class="inv-grow-check" value="${escapeHTML(g.path)}">
      <span class="p" title="${escapeHTML(g.path)}">${escapeHTML(g.path)}</span>
      <span class="d pos">+${formatBytes(g.deltaDiskBytes)}</span>
    </label>`).join('');
    const moreGrow = growing.length > 8
      ? `<div class="more-note">+${growing.length - 8} büyüyen daha — tamamı çıktı günlüğünde</div>` : '';
    growBlock = `
      <div class="mini-title">En çok büyüyenler</div>
      ${growRows}${moreGrow}
      <button id="btn-inv-plan" class="btn secondary small" disabled>Büyüyenleri plana al</button>`;
  }

  const histAll = (inv.history || []).filter((p) => p.createdEpoch > 0 && (p.totalDiskBytes || 0) > 0);
  const histComplete = histAll.filter((p) => p.complete);
  const hist = histComplete.length >= 2 ? histComplete : histAll;
  let histBlock = '';
  if (hist.length >= 2) {
    const values = hist.map((p) => p.totalDiskBytes);
    const line = sparklinePoints(values, 100, 32);
    const fmtDate = (epoch) => new Date(epoch * 1000).toLocaleDateString('tr-TR', {day: 'numeric', month: 'short'});
    histBlock = `
      <div class="mini-title">Takip geçmişi <span class="mini-note">${hist.length} kayıt · ${fmtDate(hist[0].createdEpoch)} → ${fmtDate(hist[hist.length - 1].createdEpoch)}</span></div>
      <svg class="hist-svg" viewBox="0 0 100 32" preserveAspectRatio="none" aria-hidden="true">
        <polygon class="hist-area" points="${line} 100,32 0,32"></polygon>
        <polyline class="hist-line" points="${line}" vector-effect="non-scaling-stroke"></polyline>
      </svg>`;
  }

  let openBlock = '';
  const openDeleted = inv.openDeleted || [];
  if (openDeleted.length > 0) {
    const odRows = openDeleted.slice(0, 5).map((o) => `
    <div class="file-row">
      <span class="p" title="${escapeHTML(o.path)}">${escapeHTML(o.path)}</span>
      <span class="s">${formatBytes(o.sizeBytes)}</span>
    </div>
    <div class="od-meta mono">PID ${escapeHTML(o.pid)} · ${escapeHTML(o.command)}</div>`).join('');
    const moreOd = openDeleted.length > 5
      ? `<div class="more-note">+${openDeleted.length - 5} dosya daha — tamamı çıktı günlüğünde</div>` : '';
    openBlock = `
      <div class="mini-title">Silinmiş-açık dosyalar <span class="mini-note">${formatBytes(inv.openDeletedBytes)}</span></div>
      ${odRows}${moreOd}
      <div class="od-guide">Bu dosyalar diskten silinmiş görünse de süreçler hâlâ açık tutuyor; alan, ilgili süreç yeniden başlatıldığında ya da kapandığında geri kazanılır. Betik bu dosyaları silmez — süreci siz kapatın.</div>`;
  }

  showCard('invCard', `
    <div class="result-head">
      <h3>📊 Envanter</h3><span class="when">akıllı takip · önceki görüntüyle karşılaştırmalı</span>
      <div class="stat-chips">${chips.join('')}</div>
    </div>
    <div class="result-grid">
      <div>
        <div class="mini-title">Dizine göre disk kullanımı</div>
        ${dirRows}${moreDirs}
      </div>
      <div>
        <div class="mini-title">En büyük dosyalar</div>
        ${fileRows}${moreFiles}
        ${trend}${histBlock}${growBlock}${openBlock}
      </div>
    </div>
  `);
}

// Inventory growers -> plan: picking growers writes a plan (nothing is
// deleted); the existing confirm modal + script re-verification still apply.
document.addEventListener('change', (e) => {
  if (!e.target.classList?.contains('inv-grow-check')) return;
  const btn = document.getElementById('btn-inv-plan');
  if (!btn) return;
  const n = document.querySelectorAll('.inv-grow-check:checked').length;
  btn.disabled = n === 0;
  btn.textContent = n > 0 ? `Seçilen ${n} büyüyen dosyayı plana al` : 'Büyüyenleri plana al';
});

document.addEventListener('click', async (e) => {
  if (e.target.id !== 'btn-inv-plan') return;
  const paths = [...document.querySelectorAll('.inv-grow-check:checked')].map((cb) => cb.value);
  if (paths.length === 0) return;
  setBusy(true);
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus('Plan hazırlanıyor... hiçbir dosya silinmez', 'running');
  try {
    const plan = await CreatePlanFromPaths(paths);
    if (plan.fileCount === 0) {
      showStatus('Planda dosya yok; seçilen dosyalar artık bulunamadı.', 'error');
    } else {
      renderPlan(plan);
      activateTab('temizlik');
      showStatus('Plan hazır. Uygulamak için “Uygula”ya basın.', 'success');
    }
  } catch (err) {
    showStatus('Plan oluşturulamadı: ' + String(err), 'error');
  } finally {
    setBusy(false);
  }
});

btnInventory.onclick = async () => {
  activateTab('envanter');
  setBusy(true);
  showStatus("Envanter çıkarılıyor... hiçbir dosya silinmez", "running");
  setOutput("Bekleyin...", 'envanter', false);
  try {
    const inv = await ScanInventory();
    setOutput(inv.output, 'envanter');
    renderInventory(inv);
    showStatus(
      `Envanter tamamlandı: ${inv.trackedFiles || 0} izlenen dosya, diskte ${formatBytes(inv.totalDiskBytes)}.` +
      (inv.complete ? '' : ' Tarama kısmi (süre aşımı); toplamlar eksik olabilir.'),
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'envanter');
    showStatus("Envanter çıkarılamadı (günlüğe bakın).", "error");
  } finally {
    setBusy(false);
  }
};

btnClear.onclick = () => {
  outputEl.innerText = "Çıktı burada görünecek...";
  drawerMetaEl.textContent = "henüz çıktı yok";
  drawerEl.classList.remove('open');
  drawerHeadEl.setAttribute('aria-expanded', 'false');
  if (currentPlan === null) {
    showStatus("Hazır. Hiçbir dosya silinmez.");
  } else {
    showStatus("Plan hazır. Uygulamak için “Uygula”ya basın.", "success");
  }
};
