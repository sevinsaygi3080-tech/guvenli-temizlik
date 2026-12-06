import './style.css';
import './app.css';

import {ApplyPlan, CreatePlanFiltered, DryRunCleanupFiltered, ExcludePlanPaths, GetAvailableSteps, GetCategories} from '../wailsjs/go/main/App';

// Only these steps can be written to a plan; the others clean system caches.
const PLAN_STEPS = ['dup', 'big'];

document.querySelector('#app').innerHTML = `
  <div class="container">
    <header>
      <h1>Güvenli Temizlik</h1>
      <p class="subtitle">Planla, gözden geçir, onayladıktan sonra uygula</p>
    </header>

    <div class="layout">
      <div class="main-col">
        <div class="main-scroll">
          <section class="steps-section">
            <div class="steps-header">
              <h2>Temizlik adımları</h2>
              <div class="steps-actions">
                <button id="btn-select-all" class="btn-link">Tümünü seç</button>
                <button id="btn-select-none" class="btn-link">Hiçbirini seçme</button>
              </div>
            </div>
            <div class="steps-grid" id="steps-grid">
              <!-- steps filled by JS -->
            </div>
            <p class="hint">
              Plan/uygula yalnızca dosya adımlarını (<code>dup</code>, <code>big</code>) kapsar.
              APT, günlük, npm gibi sistem adımları uçbirimdeki betikle çalıştırılır; Dry-Run hepsini raporlar.
            </p>
            <div class="steps-header" style="margin-top:10px">
              <h2>Kategoriler (dup/big)</h2>
              <div class="steps-actions">
                <span class="step-desc">Boş seçim = tüm kategoriler</span>
              </div>
            </div>
            <div class="steps-grid" id="cats-grid"></div>
          </section>

          <div class="plan" id="plan" hidden>
            <div class="plan-head">
              <strong>Plan hazır</strong>
              <span id="plan-summary"></span>
            </div>
            <ul class="plan-steps" id="plan-steps"></ul>
          </div>
        </div>

        <div class="actions">
          <button id="btn-plan" class="btn primary">Plan Oluştur</button>
          <button id="btn-apply" class="btn danger" disabled>Uygula</button>
          <button id="btn-dryrun" class="btn secondary">Dry-Run</button>
        </div>

        <div class="status" id="status">Hazır. Hiçbir dosya silinmez.</div>
      </div>

      <aside class="output-col">
        <div class="output-header">
          <span>Çıktı</span>
          <button id="btn-clear" class="btn-link">Temizle</button>
        </div>
        <pre class="output" id="output">Çıktı burada görünecek...</pre>
      </aside>
    </div>
  </div>

  <div class="modal" id="modal" hidden>
    <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="modal-title">
      <h2 id="modal-title">Temizliği uygula?</h2>
      <p>Plandaki dosyalar kalıcı olarak silinecek. Bu işlem geri alınamaz.</p>
      <ul class="modal-list" id="modal-list"></ul>
      <p class="modal-warning">Her yol silinmeden hemen önce yeniden doğrulanır; plandan sonra değişen dosyalar atlanır.</p>
      <div class="modal-actions">
        <button id="btn-cancel-apply" class="btn secondary">Vazgeç</button>
        <button id="btn-confirm-apply" class="btn danger">Onayla ve uygula</button>
      </div>
    </div>
  </div>
`;

const statusEl = document.getElementById("status");
const outputEl = document.getElementById("output");
const planEl = document.getElementById("plan");
const planSummaryEl = document.getElementById("plan-summary");
const planStepsEl = document.getElementById("plan-steps");
const modalEl = document.getElementById("modal");
const modalListEl = document.getElementById("modal-list");
const stepsGrid = document.getElementById("steps-grid");
const btnPlan = document.getElementById("btn-plan");
const btnApply = document.getElementById("btn-apply");
const btnDryRun = document.getElementById("btn-dryrun");
const btnClear = document.getElementById("btn-clear");
const btnConfirmApply = document.getElementById("btn-confirm-apply");
const btnCancelApply = document.getElementById("btn-cancel-apply");

let availableSteps = [];
let availableCategories = [];
let currentPlan = null;
let excludedPaths = new Set();
let busy = false;

// Load and render steps
GetAvailableSteps()
  .then((steps) => {
    availableSteps = steps || [];
    renderSteps();
  })
  .catch((err) => {
    console.error(err);
    stepsGrid.innerHTML = `<p class="error-text">Adımlar yüklenemedi.</p>`;
  });
GetCategories()
  .then((cats) => {
    availableCategories = cats || [];
    renderCategories();
  })
  .catch((err) => {
    console.error(err);
  });

function renderSteps() {
  stepsGrid.innerHTML = availableSteps.map((s) => `
    <label class="step-item">
      <input type="checkbox" class="step-cb" value="${s.id}" checked>
      <span class="step-label">
        <strong>${s.id}</strong>
        <span class="step-desc">${s.label}</span>
      </span>
    </label>
  `).join("");
}

function renderCategories() {
  const el = document.getElementById('cats-grid');
  if (!el) return;
  el.innerHTML = availableCategories.map((c) => `
    <label class="step-item">
      <input type="checkbox" class="cat-cb" value="${c.id}">
      <span class="step-label">
        <strong>${c.id}</strong>
        <span class="step-desc">${c.label}</span>
      </span>
    </label>
  `).join("");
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

function formatBytes(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return "0 B";
  }
  const units = ["B", "KB", "MB", "GB", "TB"];
  let value = bytes;
  let unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  return `${value.toFixed(unit === 0 ? 0 : 1)} ${units[unit]}`;
}

// Plan paths come from the filesystem, so they are escaped before going into
// innerHTML.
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
  statusEl.innerText = text;
  statusEl.className = kind ? `status ${kind}` : "status";
}

function setBusy(value) {
  busy = value;
  btnPlan.disabled = value;
  btnDryRun.disabled = value;
  btnApply.disabled = value || currentPlan === null;
  btnConfirmApply.disabled = value;
}

// A changed selection makes the prepared plan stale: it must be rebuilt.
function invalidatePlan() {
  if (currentPlan === null) {
    return;
  }
  excludedPaths = new Set();
  currentPlan = null;
  planEl.hidden = true;
  btnApply.disabled = true;
  showStatus("Adım seçimi değişti. Planı yeniden oluşturun.");
}

stepsGrid.addEventListener("change", (event) => {
  if (event.target.classList.contains("step-cb")) {
    invalidatePlan();
  }
});
document.addEventListener("change", (event) => {
  if (event.target.classList && event.target.classList.contains("cat-cb")) {
    invalidatePlan();
  }
});

document.getElementById("btn-select-all").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = true));
  invalidatePlan();
};

document.getElementById("btn-select-none").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = false));
  invalidatePlan();
};

function renderPlan(plan) {
  currentPlan = plan;
  planEl.hidden = false;
  planSummaryEl.innerText = `${plan.fileCount} dosya · ${formatBytes(plan.totalBytes)}`;
  planStepsEl.innerHTML = (plan.steps || []).map((step) => `
    <li>
      <span>${step.id} — ${stepLabel(step.id)}</span>
      <span>${step.count} dosya · ${formatBytes(step.bytes)}</span>
    </li>
  `).join("");
  btnApply.disabled = busy || plan.fileCount === 0;
}

// The backend caps step.paths, so the rest of the step is only a count.
function renderConfirmStep(step) {
  const remaining = step.count - step.paths.length;
  const paths = step.paths || [];
  return `
    <li class="modal-group">
      <div class="modal-group-head">
        <span>${step.id} — ${escapeHTML(stepLabel(step.id))}</span>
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
  if (!selected.some((id) => PLAN_STEPS.includes(id))) {
    showStatus("Plan yalnızca dosya adımlarını kapsar (dup, big). Sistem adımları için Dry-Run kullanın.", "error");
    return;
  }

  setBusy(true);
  currentPlan = null;
  planEl.hidden = true;
  btnApply.disabled = true;
  showStatus("Plan hazırlanıyor... hiçbir dosya silinmez", "running");
  outputEl.innerText = "Bekleyin...";

  try {
    const plan = await CreatePlanFiltered(selected, getSelectedCategories());
    outputEl.innerText = plan.output || "(Boş çıktı)";
    if (plan.fileCount === 0) {
      planEl.hidden = true;
      showStatus("Planda dosya yok; uygulanacak bir şey bulunamadı.", "error");
    } else {
      renderPlan(plan);
      showStatus("Plan hazır. Uygulamak için “Uygula”ya basın.", "success");
    }
  } catch (err) {
    const msg = String(err);
    outputEl.innerText = msg;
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
  outputEl.innerText = "Bekleyin...";

  currentPlan = null;
  planEl.hidden = true;

  try {
    if (excludedPaths.size > 0) {
      await ExcludePlanPaths(Array.from(excludedPaths));
    }
    const output = await ApplyPlan();
    outputEl.innerText = output || "(Boş çıktı)";
    showStatus("Uygulama tamamlandı. Ayrıntılar çıktıda.", "success");
  } catch (err) {
    outputEl.innerText = String(err);
    showStatus("Uygulama sırasında hata oluştu (çıktıya bakın).", "error");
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
  outputEl.innerText = "Bekleyin...";

  try {
    const result = await DryRunCleanup(selected);
    outputEl.innerText = result || "(Boş çıktı)";
    showStatus("Dry-run tamamlandı. Hiçbir dosya silinmedi.", "success");
  } catch (err) {
    outputEl.innerText = String(err);
    showStatus("Hata oluştu (çıktıya bakın)", "error");
  } finally {
    setBusy(false);
  }
};

btnClear.onclick = () => {
  outputEl.innerText = "Çıktı burada görünecek...";
  if (currentPlan === null) {
    showStatus("Hazır. Hiçbir dosya silinmez.");
  } else {
    showStatus("Plan hazır. Uygulamak için “Uygula”ya basın.", "success");
  }
};
