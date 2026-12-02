import './style.css';
import './app.css';

import {DryRunCleanup, GetScriptPath, GetAvailableSteps} from '../wailsjs/go/main/App';

document.querySelector('#app').innerHTML = `
  <div class="container">
    <header>
      <h1>Güvenli Temizlik</h1>
      <p class="subtitle">Linux disk temizliği — güvenli ve öngörülebilir</p>
    </header>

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
    </section>

    <div class="actions">
      <button id="btn-dryrun" class="btn primary">
        Dry-Run Başlat
      </button>
      <button id="btn-clear" class="btn secondary">
        Temizle
      </button>
    </div>

    <div class="status" id="status">Hazır. Hiçbir dosya silinmez (dry-run).</div>

    <pre class="output" id="output">Çıktı burada görünecek...</pre>

    <footer>
      <small id="script-path">Betik yolu yükleniyor...</small>
    </footer>
  </div>
`;

const statusEl = document.getElementById("status");
const outputEl = document.getElementById("output");
const btnDryRun = document.getElementById("btn-dryrun");
const btnClear = document.getElementById("btn-clear");
const scriptPathEl = document.getElementById("script-path");
const stepsGrid = document.getElementById("steps-grid");

let availableSteps = [];

// Load script path
GetScriptPath()
  .then((path) => {
    scriptPathEl.innerText = path
      ? `Betik: ${path}`
      : "Uyarı: guvenli-temizlik.sh bulunamadı";
  })
  .catch(() => {
    scriptPathEl.innerText = "Betik yolu alınamadı";
  });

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

function getSelectedSteps() {
  return Array.from(document.querySelectorAll(".step-cb:checked"))
    .map((cb) => cb.value);
}

document.getElementById("btn-select-all").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = true));
};

document.getElementById("btn-select-none").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = false));
};

btnDryRun.onclick = async () => {
  const selected = getSelectedSteps();
  if (selected.length === 0) {
    statusEl.innerText = "En az bir adım seçmelisiniz.";
    statusEl.className = "status error";
    return;
  }

  btnDryRun.disabled = true;
  statusEl.innerText = `Dry-run çalışıyor (${selected.length} adım)... dosya silinmez`;
  statusEl.className = "status running";
  outputEl.innerText = "Bekleyin...";

  try {
    const result = await DryRunCleanup(selected);
    outputEl.innerText = result || "(Boş çıktı)";
    statusEl.innerText = "Dry-run tamamlandı. Hiçbir dosya silinmedi.";
    statusEl.className = "status success";
  } catch (err) {
    outputEl.innerText = String(err);
    statusEl.innerText = "Hata oluştu (çıktıya bakın)";
    statusEl.className = "status error";
  } finally {
    btnDryRun.disabled = false;
  }
};

btnClear.onclick = () => {
  outputEl.innerText = "Çıktı burada görünecek...";
  statusEl.innerText = "Hazır. Hiçbir dosya silinmez (dry-run).";
  statusEl.className = "status";
};
