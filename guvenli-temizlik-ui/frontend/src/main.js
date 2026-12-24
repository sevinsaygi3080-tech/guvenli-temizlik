import './style.css';
import './app.css';

import {ApplyPlan, CleanStep, CreatePlanFiltered, CreatePlanFromPaths, CancelScanBloat, CancelScanInventory, DiscardPlan, DoctorHealth, DryRunCleanup, EmptyTrash,
  ExcludePlanPaths, GetAvailableSteps, GetCategories, KesifAyarlari, KesifAyarlariKaydet, LastInventory, LastKesif, OpenFolder, PendingPlan, RemoveApps, RemovePackages, ScanBloat, ScanBloatNoHistory, ScanInventory, ScanPackages, ScheduledTasks, SystemProfile, TrashStatus, BrowseInventoryDirectory, InventoryShortcuts} from '../wailsjs/go/main/App';
import {EventsOn} from '../wailsjs/runtime/runtime';
import {barPercent, escapeHTML, formatBytes, growingSpots, labelClass, signedDelta, sparklinePoints, spotSizeText, trendDelta} from './scan-format.mjs';
import {mountConfirmModal} from './modal.mjs';
import {createPackagesLoader} from './packages-loader.mjs';
import {createPackagesRemover} from './packages-remove.mjs';
import {createBusyRetry, isBusyError} from './operation-status.mjs';
import {renderScheduledTasks} from './scheduled-jobs.mjs';
import {receiptLines} from './receipt.mjs';
import {createAnnouncer} from './announce.mjs';
import {filterEntries, normalizeQuery} from './plan-filter.mjs';
import {TAB_NAMES, INV_SUBTABS, TARAMA_SUBTABS, isTabName, isSubtab, nextTabName, nextSubtab, tabForCard, tabLabel, subtabLabel} from './tabs.mjs';
import {breadcrumbParts, parentRelPath, filterBrowseEntries, sortBrowseEntries, mergeShortcuts, browseSummary} from './folder-browser.mjs';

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
      <div class="status-pill" id="statusPill" title="Hazır. Hiçbir dosya silinmez."><span class="dot"></span><span id="statusText">Hazır</span><button id="btn-retry" class="btn-retry" type="button" hidden>Yeniden dene</button></div>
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
      <section>
        <div class="step-title">
          <h2>Hatırlanan envanter</h2>
          <span class="note">betiğin sakladığı son ölçüm — yeni tarama yapmadan disk özeti; taze ölçüm burayı günceller</span>
        </div>
        <div id="inv-remembered"><div class="result-empty">Hatırlanan envanter yükleniyor…</div></div>
      </section>

      <nav class="subtabbar" id="inv-subtabs" role="tablist" aria-label="Envanter alt bölümleri">
        <button class="inv-subtab active" data-subtab="ozet" type="button" role="tab" aria-selected="true">Özet</button>
        <button class="inv-subtab" data-subtab="buyuyen" type="button" role="tab" aria-selected="false">Büyüyenler</button>
        <button class="inv-subtab" data-subtab="dosyalar" type="button" role="tab" aria-selected="false">Dosyalar</button>
        <button class="inv-subtab" data-subtab="klasorler" type="button" role="tab" aria-selected="false">Klasörler</button>
      </nav>

      <div class="subpanel" id="inv-subpanel-ozet">
        <section class="section-compact">
          <div class="step-title">
            <h2>Dizin özeti</h2>
            <span class="note">nerede yer kaplıyor; satıra tıklayınca ayrıntı ve kopyalama</span>
          </div>
          <div id="results-envanter">
            <div class="result-empty">Henüz envanter ölçümü yok. Aşağıdan Envanter düğmesiyle ölçüm yapın.</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-buyuyen" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Büyüyen dosyalar</h2>
            <span class="note">önceki görüntüye göre büyüyenler — seçip plana alabilirsiniz</span>
          </div>
          <div id="results-envanter-buyuyen">
            <div class="result-empty">Henüz envanter ölçümü yok.</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-dosyalar" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Büyük dosyalar ve silinmiş-açık</h2>
            <span class="note">büyük dosyalar izlenir; silinmiş-açık alan süreç kapanınca boşalır</span>
          </div>
          <div id="results-envanter-dosyalar">
            <div class="result-empty">Henüz envanter ölçümü yok.</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-klasorler" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Klasör gezgini</h2>
            <span class="note">ev altı klasörleri incelenir; seçtikleriniz önce plana alınır, silme yalnızca onaydan sonra yapılır</span>
          </div>
          <div id="folder-browser-card" class="folder-browser">
            <div class="folder-shortcuts" id="folder-shortcuts" aria-label="Hızlı klasörler"></div>
            <div class="folder-toolbar">
              <nav class="folder-crumbs" id="folder-crumbs" aria-label="Yol"></nav>
              <div class="folder-tools">
                <label class="sr-only" for="folder-filter">Klasörde ara</label>
                <input id="folder-filter" type="search" placeholder="Bu klasörde ara…" autocomplete="off">
                <label class="sr-only" for="folder-sort">Sırala</label>
                <select id="folder-sort">
                  <option value="name">Ad (klasör önce)</option>
                  <option value="size">Boyut (büyükten)</option>
                </select>
                <button type="button" id="folder-up" class="btn secondary tiny">Üst klasör</button>
                <button type="button" id="folder-plan" class="btn secondary tiny" disabled>Seçilenleri plana al</button>
                <button type="button" id="folder-open-os" class="btn secondary tiny">Sistemde aç</button>
              </div>
            </div>
            <div class="folder-meta" id="folder-meta"></div>
            <div id="folder-entries" class="folder-entries">
              <div class="result-empty">Klasör yükleniyor…</div>
            </div>
          </div>
        </section>
      </div>
    </div>

    <div class="content-scroll" id="panel-tarama" hidden>
      <nav class="subtabbar" id="tarama-subtabs" aria-label="Tarama alt bölümleri">
        <button class="tarama-subtab active" data-subtab="kesif" type="button">Keşif</button>
        <button class="tarama-subtab" data-subtab="uygulamalar" type="button">Uygulamalar</button>
        <button class="tarama-subtab" data-subtab="sistem" type="button">Sistem</button>
        <button class="tarama-subtab" data-subtab="ayarlar" type="button">Ayarlar</button>
      </nav>

      <div class="subpanel" id="subpanel-kesif">
        <section class="section-compact">
          <div class="step-title">
            <h2>Sistem keşfi</h2>
            <span class="note">büyüyen kaynaklar önce gösterilir; “Temizle” önce dry-run yapar</span>
          </div>
          <div id="results-tarama">
            <div class="result-empty">Henüz tarama sonucu yok. Aşağıdan Sistem Tara düğmesiyle ölçüm yapın.</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="subpanel-uygulamalar" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Harici uygulamalar</h2>
            <span class="note">elle ya da harici kaynaktan yüklenenler — seçimle kaldırmaya hazır tutulur</span>
          </div>
          <div id="packages-card"><div class="result-empty">Paketler taranıyor…</div></div>
        </section>
      </div>

      <div class="subpanel" id="subpanel-sistem" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Sistem profili ve sağlık</h2>
            <span class="note">anlık ölçüm, hiçbir şeyi değiştirmez</span>
          </div>
          <div id="profile-card"><div class="result-empty">Sistem profili yükleniyor…</div></div>
          <div id="health-card"><div class="result-empty">Sağlık denetimi yükleniyor…</div></div>
          <div id="scheduled-tasks-card"><div class="result-empty">Zamanlanmış görevler yükleniyor…</div></div>
        </section>
      </div>

      <div class="subpanel" id="subpanel-ayarlar" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>Ayarlar ve çöp</h2>
            <span class="note">eşikler yapılandırmaya yazılır; çöp kutusu ayrı yönetilir</span>
          </div>
          <div id="kesif-ayar-card"><div class="result-empty">Keşif eşikleri yükleniyor…</div></div>
          <div id="trash-card"><div class="result-empty">Çöp kutusu durumu yükleniyor…</div></div>
        </section>
      </div>
    </div>

    <div class="actionbar">
      <div class="group">
        <button id="btn-scan" class="btn secondary">Sistem Tara</button>
        <button id="btn-scan-cancel" class="btn secondary" hidden>İptal</button>
        <button id="btn-inventory" class="btn secondary">Envanter</button>
        <button id="btn-inventory-cancel" class="btn secondary" hidden>İptal</button>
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
        <span class="chev">▸</span><span>Çıktı günlüğü</span><div class="log-tabs" id="log-tabs" role="tablist" aria-label="Günlük sekmeleri"></div>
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
const retryBtn = document.getElementById("btn-retry");
const busyRetry = createBusyRetry();
// Ekran okuyucu duyuruları: durum hapı görseldir (içinde düğme taşır, canlı
// bölge değildir); sözlü özetler buradan polite/assertive bölgelere gider.
const announcer = createAnnouncer(document);
retryBtn.addEventListener('click', () => { busyRetry.retry(); });
const outputEl = document.getElementById("output");
const drawerEl = document.getElementById("drawer");
const drawerHeadEl = document.getElementById("drawer-head");
const drawerMetaEl = document.getElementById("drawer-meta");
const resultsEl = document.getElementById("results");
const resultsEmptyEl = document.getElementById("results-empty");
const invResultsEl = document.getElementById("results-envanter");
const invGrowEl = document.getElementById("results-envanter-buyuyen");
const invFilesEl = document.getElementById("results-envanter-dosyalar");
const scanResultsEl = document.getElementById("results-tarama");
const TAB_RESULTS = {temizlik: resultsEl, envanter: invResultsEl, tarama: scanResultsEl};
const profileEl = document.getElementById("profile-card");
const scheduledTasksEl = document.getElementById("scheduled-tasks-card");
const kesifAyarEl = document.getElementById("kesif-ayar-card");
const invRememberedEl = document.getElementById("inv-remembered");
const logTabsEl = document.getElementById("log-tabs");
const packagesEl = document.getElementById("packages-card");
let pkgImageGroups = [];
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
const btnScanCancel = document.getElementById("btn-scan-cancel");
const btnInventory = document.getElementById("btn-inventory");
const btnInventoryCancel = document.getElementById("btn-inventory-cancel");
const btnClear = document.getElementById("btn-clear");
const btnCopy = document.getElementById("btn-copy");
const btnConfirmApply = document.getElementById("btn-confirm-apply");
const btnCancelApply = document.getElementById("btn-cancel-apply");
const confirmModal = mountConfirmModal(document);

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
    if (plan && planHasWork(plan)) {
      renderPlan(plan);
      const detail = plan.fileCount > 0 ? `${plan.fileCount} dosya` : `${plan.dirCount} dizin`;
      showStatus(
        `Yarım kalan plan geri yüklendi: ${detail}. “Uygula” kaldığı yerden devam eder; silinmiş dosyalar atlanır.`,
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
loadProfile();
loadScheduledTasks();
loadKesifAyarlar();
loadTrashStatus();
loadDoctorHealth();
LastInventory().then(renderRemembered).catch(() => { /* yer tutucu metin kalır */ });
// Show the last stored scan at startup; no new measurement runs.
// renderScan keeps the placeholder when the stored scan has no spots.
LastKesif().then(renderScan).catch(() => { /* son tarama yoksa yer tutucu kalır */ });

function isPlanStepId(id) {
  return PLAN_STEPS.includes(id);
}

// Silme semantiği etiketi (Go Semantics alanıyla aynı anahtarlar; README matrisi).
const SEMANTICS_LABELS = {
  'yeniden-indirilebilir': 'YENİDEN İNDİRİLİR',
  'gerçek-silme': 'GERÇEK SİLME',
  'komut-kaldırma': 'KOMUTLA KALDIRMA',
  'kullanıcı-dosya': 'KULLANICI DOSYASI',
  'asla-dokunulmaz': 'ASLA DOKUNULMAZ',
};
const SEMANTICS_TITLES = {
  'kullanıcı-dosya': 'Varsayılan kalıcı silme (geri indirilemez); çöp kutusu açıksa geçici karantina uygulanır.',
  'asla-dokunulmaz': 'Korunan yollar ölçülür ama silinmez.',
};

function parentDir(p) {
  const s = String(p || '');
  const i = s.lastIndexOf('/');
  return i > 0 ? s.slice(0, i) : '/';
}

function renderSteps() {
  stepsGrid.innerHTML = availableSteps.map((s) => `
    <label class="step-card${isPlanStepId(s.id) ? ' file-step' : ''}">
      <span class="row">
        <input type="checkbox" class="step-cb" value="${escapeHTML(s.id)}" checked>
        <span class="step-name">${escapeHTML(s.id)}</span>
        <span class="tag ${isPlanStepId(s.id) ? 'file' : 'sys'}">${isPlanStepId(s.id) ? 'PLAN İLE' : 'SİSTEM'}</span>
        ${SEMANTICS_LABELS[s.semantics] ? `<span class="tag sem"${SEMANTICS_TITLES[s.semantics] ? ` title="${escapeHTML(SEMANTICS_TITLES[s.semantics])}"` : ''}>${SEMANTICS_LABELS[s.semantics]}</span>` : ''}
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

function showStatus(text, kind = "") {
  statusTextEl.innerText = text;
  statusPill.className = kind ? `status-pill ${kind}` : "status-pill";
  statusPill.title = text;
  if (kind !== "busy") retryBtn.hidden = true;
  announcer.announce(text, kind === "error" || kind === "busy");
}

function showBusyStatus(text = "Meşgul: başka bir temizlik işlemi sürüyor. Kilit serbest kalınca yeniden deneyin.") {
  showStatus(text, "busy");
  retryBtn.hidden = !busyRetry.pending;
}

// Kilit-meşguliyeti hatasında aynı kullanıcı işlemini tek tıkla tekrarlar;
// işlem yine arayüz girişinden (onaylar dahil) çağrılır.
function rememberRetry(fn) {
  busyRetry.remember(fn);
}

function showRunFailure(error, fallback, busyMessage) {
  if (isBusyError(error)) {
    showBusyStatus(busyMessage);
    return;
  }
  showStatus(fallback, "error");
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

// Çıktı günlüğü sekmeli: her işlem etiketi kendi sekmesinde saklanır;
// en son yazan sekme etkinleşir, geçiş arabellekleri korur.
const logBuffers = new Map();
let activeLogLabel = null;

function renderLogTabs() {
  logTabsEl.innerHTML = '';
  for (const label of logBuffers.keys()) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'pill-tab log-tab' + (label === activeLogLabel ? ' active' : '');
    b.textContent = label;
    logTabsEl.appendChild(b);
  }
}

function renderLog() {
  if (activeLogLabel && logBuffers.has(activeLogLabel)) {
    const body = logBuffers.get(activeLogLabel);
    outputEl.innerHTML = colorizeLog(escapeHTML(body));
    drawerMetaEl.textContent = `son işlem: ${activeLogLabel} · ${body.split("\n").length} satır`;
  } else {
    outputEl.innerText = 'Çıktı burada görünecek...';
    drawerMetaEl.textContent = 'henüz çıktı yok';
  }
  renderLogTabs();
}

function setOutput(text, label, open = true) {
  const body = text && String(text).trim() ? String(text) : "(Boş çıktı)";
  activeLogLabel = label || 'genel';
  logBuffers.set(activeLogLabel, body);
  syncReceiptCard(body);
  renderLog();
  if (open) {
    drawerEl.classList.add('open');
    drawerHeadEl.setAttribute('aria-expanded', 'true');
  }
}

logTabsEl.addEventListener('click', (e) => {
  const b = e.target.closest('.log-tab');
  if (!b) return;
  activeLogLabel = b.textContent;
  renderLog();
});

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

function planHasWork(plan) {
  return !!plan && ((plan.fileCount || 0) > 0 || (plan.dirCount || 0) > 0);
}

function syncApply() {
  const ready = !busy && currentPlan !== null && planHasWork(currentPlan);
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
  for (const id of ['btn-pkg-sim', 'btn-pkg-remove']) {
    const b = document.getElementById(id);
    if (b) b.disabled = value;
  }
  document.querySelectorAll('.scan-clean-btn, .pkg-old-plan').forEach((button) => {
    button.disabled = value;
  });
  const invPlanButton = document.getElementById('btn-inv-plan');
  if (invPlanButton) {
    invPlanButton.disabled = value || document.querySelectorAll('.inv-grow-check:checked').length === 0;
  }
  syncApply();
  if (!value) packagesLoader?.idle();
}

// Result cards live in their tab panels (plan → temizlik, inv → envanter,
// scan → tarama), newest first. Each panel's empty placeholder shows only
// while no card exists there.
function refreshResultsEmpty() {
  resultsEmptyEl.style.display = resultsEl.querySelector('.result-card') ? 'none' : '';
  for (const el of [invResultsEl, invGrowEl, invFilesEl, scanResultsEl]) {
    const has = el.querySelector('.result-card');
    el.querySelectorAll('.result-empty').forEach((p) => { p.style.display = has ? 'none' : ''; });
  }
}

// Makbuz kartı: çıktıdaki Makbuz/Doğrulama satırlarını tek kartta özetler;
// satır yoksa (kuru çalışma vb.) kart kaldırılır.
function syncReceiptCard(output) {
  const lines = receiptLines(output);
  if (lines.length === 0) {
    removeCard('receiptCard');
    return;
  }
  showCard('receiptCard', `
    <div class="result-head"><h3>🧾 Silme makbuzu</h3><span class="when">son işlem</span></div>
    <ul class="receipt-lines">${lines.map((l) => `<li>${escapeHTML(l)}</li>`).join('')}</ul>
  `);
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

// Ana sekme rozetleri: sonuç sayısını başlıkta göster (0 → düz metin).
function updateTabBadges(counts = {}) {
  const labels = {temizlik: 'Temizlik', envanter: 'Envanter', tarama: 'Tarama'};
  for (const name of TAB_NAMES) {
    const btn = document.querySelector(`.tab[data-tab="${name}"]`);
    if (btn) btn.textContent = tabLabel(labels[name], counts[name]);
  }
}

function activateTaramaSubtab(name) {
  const target = isSubtab(TARAMA_SUBTABS, name) ? name : 'kesif';
  document.querySelectorAll('.tarama-subtab').forEach((btn) => {
    const on = btn.dataset.subtab === target;
    btn.classList.toggle('active', on);
    btn.setAttribute('aria-selected', on ? 'true' : 'false');
    btn.tabIndex = on ? 0 : -1;
  });
  for (const n of TARAMA_SUBTABS) {
    const p = document.getElementById('subpanel-' + n);
    if (p) p.hidden = n !== target;
  }
}
document.getElementById('tarama-subtabs')?.addEventListener('click', (e) => {
  const btn = e.target.closest('.tarama-subtab');
  if (btn?.dataset.subtab) activateTaramaSubtab(btn.dataset.subtab);
});
document.getElementById('tarama-subtabs')?.addEventListener('keydown', (e) => {
  const btn = e.target.closest('.tarama-subtab');
  if (!btn) return;
  const next = nextSubtab(TARAMA_SUBTABS, btn.dataset.subtab, e.key);
  if (!next) return;
  e.preventDefault();
  activateTaramaSubtab(next);
  document.querySelector(`.tarama-subtab[data-subtab="${next}"]`)?.focus();
});
activateTaramaSubtab('kesif');

function activateInventorySubtab(name) {
  const target = isSubtab(INV_SUBTABS, name) ? name : 'ozet';
  document.querySelectorAll('.inv-subtab').forEach((btn) => {
    const on = btn.dataset.subtab === target;
    btn.classList.toggle('active', on);
    btn.setAttribute('aria-selected', on ? 'true' : 'false');
    btn.tabIndex = on ? 0 : -1;
  });
  for (const n of INV_SUBTABS) {
    const p = document.getElementById('inv-subpanel-' + n);
    if (p) p.hidden = n !== target;
  }
  if (target === 'klasorler') ensureFolderBrowser();
}
document.getElementById('inv-subtabs')?.addEventListener('click', (e) => {
  const btn = e.target.closest('.inv-subtab');
  if (btn?.dataset.subtab) activateInventorySubtab(btn.dataset.subtab);
});
document.getElementById('inv-subtabs')?.addEventListener('keydown', (e) => {
  const btn = e.target.closest('.inv-subtab');
  if (!btn) return;
  const next = nextSubtab(INV_SUBTABS, btn.dataset.subtab, e.key);
  if (!next) return;
  e.preventDefault();
  activateInventorySubtab(next);
  document.querySelector(`.inv-subtab[data-subtab="${next}"]`)?.focus();
});
activateInventorySubtab('ozet');
document.querySelector('.tabbar')?.addEventListener('click', (e) => {
  const tab = e.target.closest('.tab');
  if (tab && isTabName(tab.dataset.tab)) activateTab(tab.dataset.tab);
});
// Klavye: sekme çubuğundayken ok tuşları/Home/End hedef sekmeyi açar ve
// odağı taşır (APG sekme deseni; otomatik etkinleştirme).
document.querySelector('.tabbar')?.addEventListener('keydown', (e) => {
  const tab = e.target.closest('.tab');
  if (!tab || !isTabName(tab.dataset.tab)) return;
  const next = nextTabName(tab.dataset.tab, e.key);
  if (!next) return;
  e.preventDefault();
  activateTab(next);
  document.querySelector(`.tab[data-tab="${next}"]`)?.focus();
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

// Karta bağlı alt sekmeler: ilgili bölümler (adım dosyaları, envanter
// grupları) kart içinde sekmeli açılır; dosyalar panelin içinde görünür.
function subTabsHtml(sections) {
  const tabs = sections.map((s, i) =>
    `<button type="button" class="pill-tab subtab${i === 0 ? ' active' : ''}" data-sub="${i}">${escapeHTML(s.label)}</button>`).join('');
  const panels = sections.map((s, i) =>
    `<div class="subpanel" data-subpanel="${i}"${i === 0 ? '' : ' hidden'}>${s.html}</div>`).join('');
  return `<div class="subtabs-host"><div class="subtabs">${tabs}</div>${panels}</div>`;
}

document.addEventListener('click', async (e) => {
  const tab = e.target.closest('.subtab');
  if (!tab) return;
  const host = tab.closest('.subtabs-host');
  if (!host) return;
  host.querySelectorAll('.subtab').forEach((t) => t.classList.toggle('active', t === tab));
  host.querySelectorAll('.subpanel').forEach((p) => { p.hidden = p.dataset.subpanel !== tab.dataset.sub; });
});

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
  const stepSections = steps.map((s) => {
    const paths = s.paths || [];
    const shown = paths.slice(0, 15);
    const more = s.count > shown.length
      ? `<div class="more-note plan-more-note">+${s.count - shown.length} dosya daha — onay penceresinde listelenir</div>` : '';
    const list = shown.length > 0
      ? shown.map((p, idx) => `<div class="file-row" data-step="${escapeHTML(s.id)}" data-path="${escapeHTML(p)}"><span class="p" title="${escapeHTML(p)}">${escapeHTML(p)}</span>${(s.signals || [])[idx] ? ` <span class="path-signals">${escapeHTML(s.signals[idx])}</span>` : ''}</div>`).join('') + more
      : '<div class="more-note plan-more-note">Dosya yolları özet için sınırlı; onay penceresinde görünür.</div>';
    return {label: `${s.id} · ${s.count} dosya`, html: list};
  });
  const planFiles = stepSections.length > 1 ? subTabsHtml(stepSections) : (stepSections[0]?.html || '');
  const shownCount = steps.reduce((n, s) => n + Math.min(s.count || 0, (s.paths || []).length), 0);
  const planFilter = shownCount > 0
    ? `<div class="plan-filter-row"><input id="plan-filter" type="search" placeholder="Yolda ara…" aria-label="Plan dosyalarında ara" autocomplete="off" spellcheck="false"><span id="plan-filter-count" class="more-note" role="status"></span></div>`
    : '';
  const diffChip = plan.diffPrevCreated
    ? `<span class="stat">önceki plana göre +${plan.diffAdded} yeni · -${plan.diffRemoved} çıkan · ${plan.diffChanged} değişen</span>` : '';
  const missingChip = plan.missing > 0
    ? `<span class="stat warn">${plan.missing} dosya artık yok (atlandı)</span>` : '';
  const dirChip = plan.dirCount > 0
    ? `<span class="stat"><b>${plan.dirCount}</b> dizin (boşalınca kaldırılır)</span>` : '';
  const lifecycleChip = plan.status
    ? `<span class="stat">durum: ${escapeHTML(plan.status)} · ${plan.runs}. koşu (${escapeHTML(plan.lastRun || '?')}) · silinen ${plan.deleted} · eski ${plan.stale} · atlanan ${plan.skipped}${plan.failed ? ` · hatalı ${plan.failed}` : ''}</span>` : '';
  const journal = (plan.journalText && (plan.journalStatus === 'suruyor' || plan.status === 'yarim' || plan.journalStatus === 'yarim'))
    ? `<details class="receipt-details" open><summary>İşlem günlüğü (kesinti/son koşu)</summary><pre class="mono out">${escapeHTML(plan.journalText)}</pre></details>`
    : '';
  showCard('planCard', `
    <div class="result-head">
      <h3>📋 Plan hazır</h3><span class="when">uygulama her yolu silmeden önce yeniden doğrular</span>
      <div class="stat-chips">
        <span class="stat"><b>${plan.fileCount}</b> dosya</span>
        <span class="stat"><b>${formatBytes(plan.totalBytes)}</b></span>
        ${dirChip}
        ${missingChip}
        ${diffChip}
        ${lifecycleChip}
      </div>
    </div>
    ${rows}
    ${planFilter}
    ${planFiles}
    ${journal}
    <p class="card-note">“Uygula”ya bastığınızda onay penceresi açılır; dosyaları tek tek hariç tutabilirsiniz.</p>
  `);
  wirePlanFilter();
  announcer.announce(planSummaryText(plan));
  syncApply();
}

function planSummaryText(plan) {
  let text = `Plan hazır: ${plan.fileCount} dosya, ${formatBytes(plan.totalBytes)}.`;
  if (plan.dirCount > 0) text += ` ${plan.dirCount} seçili dizin dosyalar silinince boşsa kaldırılır.`;
  if (plan.missing > 0) text += ` ${plan.missing} dosya artık yok ve atlandı.`;
  if (plan.diffPrevCreated) {
    text += ` Önceki plana göre ${plan.diffAdded} yeni, ${plan.diffRemoved} çıkan, ${plan.diffChanged} boyutu değişen dosya.`;
  }
  return text;
}

// Plan kartındaki yol filtresi (Madde 6): gösterilen satırları süzer; alt
// sekmeleri de etkiler (eşleşen satırı kalan panel açık gösterilir) ve
// sonuç sayısını canlı bölgeyle duyurur. Onay penceresindeki adım filtreleri
// bundan bağımsız çalışır; filtre yalnızca görünümü değiştirir.
function wirePlanFilter() {
  const input = document.getElementById('plan-filter');
  const card = document.getElementById('planCard');
  if (!input || !card) return;
  const countEl = document.getElementById('plan-filter-count');
  const apply = () => {
    const query = input.value;
    const filtering = normalizeQuery(query) !== '';
    const rows = [...card.querySelectorAll('.file-row[data-path]')];
    const keep = new Set(filterEntries(rows.map((r) => ({path: r.dataset.path})), query).map((e) => e.index));
    rows.forEach((row, i) => { row.hidden = !keep.has(i); });
    card.querySelectorAll('.plan-more-note').forEach((n) => { n.hidden = filtering; });
    const activeSub = card.querySelector('.subtab.active')?.dataset.sub;
    card.querySelectorAll('.subpanel').forEach((panel) => {
      if (!filtering) {
        panel.hidden = panel.dataset.subpanel !== activeSub;
        return;
      }
      panel.hidden = panel.querySelector('.file-row:not([hidden])') === null;
    });
    if (countEl) countEl.textContent = filtering ? `${keep.size} yol gösteriliyor` : '';
  };
  input.addEventListener('input', apply);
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
        ${paths.map((path, idx) => `<li data-path="${escapeHTML(path.toLowerCase())}"><label><input type="checkbox" class="path-cb" value="${escapeHTML(path)}" ${excludedPaths.has(path) ? '' : 'checked'}> <code>${escapeHTML(path)}</code>${(step.signals || [])[idx] ? ` <span class="path-signals">${escapeHTML(step.signals[idx])}</span>` : ''}</label></li>`).join("")}
        ${remaining > 0 ? `<li class="modal-more">+${remaining} dosya daha…</li>` : ""}
      </ul>
    </li>
  `;
}

function renderConfirmDirs() {
  const dirs = currentPlan.directories || [];
  if (dirs.length === 0) return "";
  return `
    <li class="modal-group">
      <div class="modal-group-head">
        <span>Seçili dizinler — dosyalar silinince boşsa kaldırılır</span>
        <span>${currentPlan.dirCount} dizin</span>
      </div>
      <ul class="modal-paths">
        ${dirs.map((dir) => `<li><code>${escapeHTML(dir)}</code></li>`).join("")}
        ${currentPlan.dirCount > dirs.length ? `<li class="modal-more">+${currentPlan.dirCount - dirs.length} dizin daha…</li>` : ""}
      </ul>
    </li>`;
}

function openConfirm() {
  if (currentPlan === null) {
    return;
  }
  modalListEl.innerHTML = (currentPlan.steps || []).map(renderConfirmStep).join("") + renderConfirmDirs();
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

  rememberRetry(() => btnPlan.click());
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
      showStatus('Uygulamak için “Uygula”ya basın.', 'success');
    }
  } catch (err) {
    const msg = String(err);
    setOutput(msg, 'plan oluşturulamadı');
    showRunFailure(err, "Plan oluşturulamadı: " + msg);
  } finally {
    setBusy(false);
  }
};

btnApply.onclick = () => {
  if (busy) {
    showBusyStatus();
    return;
  }
  if (currentPlan === null) {
    return;
  }
  rememberRetry(() => btnApply.click());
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
    loadTrashStatus();
  } catch (err) {
    setOutput(String(err), 'uygulama');
    // Plan hata ya da kesintide korunur; aynı planla yeniden denemek zaten
    // silinmiş dosyaları atlar.
    showRunFailure(
      err,
      "Uygulama yarıda kaldı. Plan korundu: “Uygula” ile kaldığı yerden devam edebilirsiniz.",
      "Meşgul: başka işlem kilidi tutuyor. Plan korundu; kilit kalkınca “Uygula” ile yeniden deneyin."
    );
  } finally {
    setBusy(false);
  }
};

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !modalEl.hidden && !busy) {
    if (!confirmModal.handleEscape()) {
      closeConfirm();
    }
  }
});

btnDryRun.onclick = async () => {
  const selected = getSelectedSteps();
  if (selected.length === 0) {
    showStatus("En az bir adım seçmelisiniz.", "error");
    return;
  }

  rememberRetry(() => btnDryRun.click());
  setBusy(true);
  showStatus(`Dry-run çalışıyor (${selected.length} adım)... dosya silinmez`, "running");
  setOutput("Bekleyin...", 'dry-run', false);

  try {
    const result = await DryRunCleanup(selected);
    setOutput(result, 'dry-run');
    showStatus("Dry-run tamamlandı. Hiçbir dosya silinmedi.", "success");
  } catch (err) {
    setOutput(String(err), 'dry-run');
    showRunFailure(err, "Hata oluştu (günlüğe bakın)");
  } finally {
    setBusy(false);
  }
};

// The scan ranks known space hogs and names the safe next step. Measurable
// rows (ok/partial) with a system step get a "Temizle" button (dry-run first,
// then confirmed run); denied/error rows show their reason instead. Every
// row can copy its path; real paths can also be opened in the file manager.
function renderScan(scan) {
  const spots = scan.spots || [];
  if (spots.length === 0) {
    removeCard('scanCard');
    return;
  }
  const measured = (s) => s.status === 'ok' || s.status === 'partial';
  const prevByPath = new Map((scan.prevSpots || []).map((s) => [s.path, s]));
  const maxBytes = Math.max(1, ...spots.filter(measured).map((s) => s.bytes || 0));

  // Büyüyen kaynaklar: önceki taramayla aynı statüde kıyaslanabilen ve artanlar.
  const growers = growingSpots(spots, scan.prevSpots);

  const rows = spots.map((spot, i) => {
    const prev = prevByPath.get(spot.path);
    // Delta yalnızca iki tarama aynı ölçüm tamlığında (ok↔ok, partial↔partial)
    // karşılaştırılır: kısmi toplam tam toplamın yanında sahte artış/azalış gösterirdi.
    const delta = prev && measured(spot) && measured(prev) && spot.status === prev.status
      ? signedDelta((spot.bytes || 0) - (prev.bytes || 0)) : null;
    const trend = measured(spot) ? trendDelta(spot.trend) : null;
    const trendHtml = trend ? ` <span class="trend delta ${trend.delta > 0 ? 'up' : 'down'}" title="Son ${trend.points} taramanın eğilimi"><svg class="spark" viewBox="0 0 48 14" width="48" height="14" aria-hidden="true"><polyline points="${sparklinePoints(spot.trend, 48, 14)}" fill="none" stroke="currentColor" stroke-width="1.5"/></svg> ${signedDelta(trend.delta).text} eğilim</span>` : '';
    const reason = spot.note === 'sudo'
      ? 'kök yetkisiyle ölçüldü'
      : spot.status === 'denied' ? 'yetki yok: okunamıyor'
      : spot.status === 'error' ? 'ölçüm başarısız'
      : spot.status === 'partial' ? 'kısmi ölçüm' : '';
    const acts = [];
    if (spot.step && measured(spot)) {
      acts.push(`<button class="btn-link scan-clean-btn" data-index="${i}" data-action="clean">Temizle</button>`);
    }
    if (String(spot.path || '').startsWith('/')) {
      acts.push(`<button class="btn-link scan-open-btn" data-index="${i}" data-action="open">Klasör</button>`);
    }
    acts.push(`<button class="btn-link scan-copy-btn" data-index="${i}" data-action="copy">Kopyala</button>`);

    const detailActs = [];
    if (spot.step && measured(spot)) {
      detailActs.push(`<button class="btn primary small scan-clean-btn" data-index="${i}" data-action="clean">Temizle (önce dry-run)</button>`);
    }
    if (String(spot.path || '').startsWith('/')) {
      detailActs.push(`<button class="btn secondary small scan-open-btn" data-index="${i}" data-action="open">Klasörü aç</button>`);
    }
    detailActs.push(`<button class="btn secondary small scan-copy-btn" data-index="${i}" data-action="copy">Yolu kopyala</button>`);

    const deltaText = delta ? `<span class="delta ${delta.kind}">${delta.text}</span>` : '<span class="muted">önceki tarama yok / karşılaştırılamaz</span>';
    const trendText = trend
      ? `<span class="delta ${trend.delta > 0 ? 'up' : 'down'}">${signedDelta(trend.delta).text} (son ${trend.points} tarama)</span>`
      : '<span class="muted">yeterli geçmiş yok</span>';
    const hint = spot.hint ? escapeHTML(spot.hint) : '—';
    const note = reason || (spot.note ? escapeHTML(spot.note) : '—');

    return `
    <div class="scan-row${measured(spot) ? '' : ' dim'}" data-scan-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(spot.path)} ayrıntısı">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(spot.path)}">${escapeHTML(spot.path)}</span>
        <span class="scan-desc">${escapeHTML(spot.label)}${spot.hint ? ` · ${escapeHTML(spot.hint)}` : ''}${reason ? ` · <span class="scan-note">${escapeHTML(reason)}</span>` : ''}</span>
      </span>
      <div class="bar-track"><i style="width:${measured(spot) ? barPercent(spot.bytes, maxBytes) : 0}%"></i></div>
      <span class="v">${spotSizeText(spot)}${delta && delta.kind !== 'flat' ? ` <span class="delta ${delta.kind}">${delta.text}</span>` : ''}${trendHtml}</span>
      <span class="scan-actions">${acts.join('')}</span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>Yol</b><div class="mono" style="word-break:break-all">${escapeHTML(spot.path)}</div></div>
          <div><b>Kaynak</b><div>${escapeHTML(spot.label)}</div></div>
          <div><b>Boyut</b><div>${spotSizeText(spot)}</div></div>
          <div><b>Değişim</b><div>${deltaText}</div></div>
          <div><b>Eğilim</b><div>${trendText}</div></div>
          <div><b>Durum</b><div>${escapeHTML(String(spot.status || ''))}${spot.note === 'sudo' ? ' (sudo ile ölçüldü)' : ''}</div></div>
          <div><b>Not</b><div>${escapeHTML(String(note))}</div></div>
          <div><b>İpucu</b><div>${hint}</div></div>
        </div>
        <div class="scan-detail-actions">${detailActs.join('')}</div>
      </div>
    </div>`;
  }).join("");
  const atNote = scan.at > 0
    ? `son tarama: ${new Date(scan.at * 1000).toLocaleString('tr-TR', {day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit'})} · ` : '';
  const prevNote = scan.prevAt > 0
    ? ` · farklar önceki taramaya göre (${new Date(scan.prevAt * 1000).toLocaleDateString('tr-TR')})` : '';
  const partialWarn = scan.extraScanPartial
    ? `<div class="trend-note"><b class="up">DİKKAT:</b> ek tarama tamamlanamadı (süre aşımı ya da okuma hatası); listede olmayan büyük dizinler eksik olabilir.</div>` : '';

  const growBlock = growers.length > 0
    ? `<div class="trend-note"><b class="up">Son taramaya göre büyüyenler:</b> ${growers.slice(0, 6).map((g) => {
        const name = escapeHTML(g.spot.label || g.spot.path);
        return `<button class="btn-link scan-jump-btn" data-index="${spots.indexOf(g.spot)}" data-action="jump"><span class="scan-grow-badge">+${formatBytes(g.delta)}</span> ${name}</button>`;
      }).join(' · ')}${growers.length > 6 ? ` <span class="muted">(+${growers.length - 6} daha)</span>` : ''}<div class="muted" style="margin-top:4px">Ayrıntı ve silme/temizlik için satıra tıklayın.</div></div>`
    : (scan.prevAt > 0 ? `<div class="trend-note"><span class="muted">Son taramaya göre belirgin büyüme yok.</span></div>` : '');

  const card = showCard('scanCard', `
    <div class="result-head">
      <h3>🔍 Sistem taraması</h3><span class="when">${atNote}ölçüm silmez; "Temizle" önce dry-run gösterir${prevNote}</span>
      <div class="stat-chips">
        ${growers.length > 0 ? `<span class="stat warn">${growers.length} büyüyen</span>` : ''}
        <span class="stat"><b>${spots.length}</b> konum</span>
        <span class="stat"><b>${formatBytes(scan.totalBytes)}</b></span>
      </div>
    </div>
    ${partialWarn}
    ${growBlock}
    ${rows}
  `);

  const toggleRow = (row) => {
    const expanded = row.classList.toggle('expanded');
    row.setAttribute('aria-expanded', expanded ? 'true' : 'false');
    const detail = row.querySelector('.scan-detail');
    if (detail) detail.setAttribute('aria-hidden', expanded ? 'false' : 'true');
  };

  card.querySelectorAll('.scan-row').forEach((row) => {
    row.addEventListener('click', (e) => {
      if (e.target.closest('[data-action]')) return;
      toggleRow(row);
    });
    row.addEventListener('keydown', (e) => {
      if (e.key !== 'Enter' && e.key !== ' ') return;
      if (e.target.closest('[data-action]')) return;
      e.preventDefault();
      toggleRow(row);
    });
  });

  card.querySelectorAll('.scan-jump-btn').forEach((btn) => {
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const row = card.querySelector(`.scan-row[data-scan-index="${btn.dataset.index}"]`);
      if (!row) return;
      row.classList.add('expanded');
      row.setAttribute('aria-expanded', 'true');
      const detail = row.querySelector('.scan-detail');
      if (detail) detail.setAttribute('aria-hidden', 'false');
      row.scrollIntoView({block: 'nearest', behavior: 'smooth'});
    });
  });

  // Each row's button cleans that spot: dry-run first, then a confirmed run.
  card.querySelectorAll('.scan-clean-btn').forEach((btn) => {
    btn.addEventListener('click', (e) => { e.stopPropagation(); runSpotClean(spots[Number(btn.dataset.index)]); });
  });
  card.querySelectorAll('.scan-open-btn').forEach((btn) => {
    btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      const spot = spots[Number(btn.dataset.index)];
      try {
        await OpenFolder(spot.path);
      } catch (err) {
        showStatus(`Klasör açılamadı: ${err}`, "error");
      }
    });
  });
  card.querySelectorAll('.scan-copy-btn').forEach((btn) => {
    btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      const spot = spots[Number(btn.dataset.index)];
      try {
        await navigator.clipboard.writeText(spot.path);
        showStatus("Yol kopyalandı.", "success");
      } catch {
        showStatus("Yol kopyalanamadı.", "error");
      }
    });
  });
}

// Generic one-shot confirmation on the shared #modal (plan apply uses the
// same dialog with its own handlers; originals are restored afterwards).

// Runs a single scan spot's cleanup: dry-run first (read-only preview), then — only
// after the user confirms — the real step. System steps only; file steps go
// through the plan/apply flow.
async function runSpotClean(spot) {
  rememberRetry(() => runSpotClean(spot));
  if (busy) {
    showBusyStatus();
    return;
  }
  if (!spot?.step) return;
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
    showRunFailure(err, "Dry-run başarısız (günlüğe bakın).");
  } finally {
    setBusy(false);
  }
  if (!dryRunOk) return;

  // Ask before doing anything destructive. The dry-run above is the preview.
  const ok = await confirmModal.confirm({
    title: "Temizlik adımını çalıştır?",
    description: `"${spot.step}" adımı gerçekten çalıştırılsın mı? Bu işlem geri alınamaz.`,
    warning: "Önce dry-run çıktısı gösterildi; gerçek çalıştırmada adım kendi güvenlik kontrollerini yapar.",
    lines: [`Konum: ${spot.path}`, `Ölçülen: ${spotSizeText(spot)}`],
    confirmText: "Çalıştır",
  });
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
    // Geçmişi doldurmaz: art arda birkaç nokta temizlenirse gerçek eski
    // taramalar 12 taramalık eğilim penceresinden itilmesin.
    let refreshNote = '';
    try {
      const scan = await ScanBloatNoHistory();
      renderScan(scan);
    } catch (e) {
      console.error(e);
      refreshNote = ' Boyut tazelemesi başarısız: listedeki değerler temizlik öncesi hâlini gösterebilir.';
    }
    showStatus(`${spot.step} tamamlandı.${refreshNote}`, refreshNote ? 'error' : 'success');
  } catch (err) {
    setOutput(String(err), spot.step);
    showRunFailure(err, "Adım başarısız (günlüğe bakın).");
  } finally {
    setBusy(false);
  }
}

// Harici uygulamalar: elle/harici yüklenmiş paket ve uygulamalar gruplar
// hâlinde listelenir; apt paketleri simülasyon + purge, snap/flatpak doğrudan
// kaldırılır. AppImage bir dosya olduğu için doğrudan silinmez: "Seçilenleri
// kaldır" da dahil her yol onu silme planına ekler; silme Temizlik
// sekmesinde Uygula'ya basınca olur.
function pkgRow(kind, value, display, version, size, origin) {
  const title = origin ? `${display} — ${origin}` : display;
  return `<label class="file-row pkg-row">` +
    `<input type="checkbox" class="pkg-check" data-kind="${kind}" value="${escapeHTML(value)}">` +
    `<span class="p" title="${escapeHTML(title)}">${escapeHTML(display)}</span>` +
    `<span class="v">${escapeHTML(version || '')}</span>` +
    `<span class="v">${size > 0 ? formatBytes(size) : '—'}</span></label>`;
}

function renderPackages(groups) {
  const aptRows = (list) => (list || []).map((p) =>
    pkgRow('apt', p.name, p.name + (p.manual ? ' ★' : ''), p.version, p.sizeBytes, p.origin)).join('');
  const appRows = (kind, list) => (list || []).map((p) =>
    pkgRow(kind, p.name, p.name, p.version, p.sizeBytes, p.origin)).join('');
  const imageRows = (list) => {
    const groups = new Map();
    for (const p of list || []) {
      const key = (p.app || p.name.split('/').pop().replace(/\.appimage$/i, '')).toLowerCase();
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(p);
    }
    pkgImageGroups = [];
    let html = '';
    for (const members of groups.values()) {
      const multi = members.length > 1;
      if (multi) {
        const gi = pkgImageGroups.length;
        pkgImageGroups.push(members.filter((p) => !p.latest).map((p) => p.name));
        html += `<div class="pkg-group-head">${escapeHTML(members[0].app || members[0].name.split('/').pop())} <span class="dim">(${members.length} sürüm)</span> <button type="button" class="btn-link pkg-old-plan" data-group="${gi}">Eski sürümleri plana ekle</button></div>`;
      }
      html += members.map((p) => pkgRow('appimage', p.name,
        p.name.split('/').pop() + (multi && !p.latest ? ' · eski sürüm' : ''),
        p.version && p.version !== '-' ? p.version : '', p.sizeBytes, p.name)).join('');
    }
    return html;
  };
  const sections = [];
  const add = (label, html) => { if (html) sections.push({label, html}); };
  add(`Yerel .deb ${(groups.local || []).length}`, aptRows(groups.local));
  add(`Üçüncü taraf ${(groups.thirdParty || []).length}`, aptRows(groups.thirdParty));
  add(`Artık yapılandırma (rc) ${(groups.residual || []).length}`, aptRows(groups.residual));
  add(`Snap ${(groups.snap || []).length}`, appRows('snap', groups.snap));
  add(`Flatpak ${(groups.flatpak || []).length}`, appRows('flatpak', groups.flatpak));
  add(`AppImage ${(groups.appImage || []).length}`, imageRows(groups.appImage));
  if (sections.length === 0) {
    packagesEl.innerHTML = '<div class="result-empty">Elle ya da harici kaynaktan yüklenmiş uygulama bulunamadı.</div>';
    return;
  }
  const total = sections.reduce((n, s) => n + (s.html.match(/pkg-check/g) || []).length, 0);
  packagesEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>📦 Harici uygulamalar</h3><span class="when">apt purge yapılandırmayı da siler; seçim yapıp kaldırın ya da simüle edin</span>
        <div class="stat-chips"><span class="stat"><b>${total}</b> kayıt</span></div>
      </div>
      ${sections.length > 1 ? subTabsHtml(sections) : sections[0].html}
      <div class="pkg-actions">
        <button type="button" id="btn-pkg-sim" class="btn secondary small">Simülasyon (apt)</button>
        <button type="button" id="btn-pkg-remove" class="btn danger small">Seçilenleri kaldır</button>
      </div>
      <p class="card-note">★ elle kurulmuş (apt-mark). Kaynak sınıflandırması apt politika tablosundan tahmin edilir; kaldırma bağımlılıkları apt ile çözer, sudo isteyebilir. AppImage dosyası doğrudan silinmez: seçip kaldırsanız bile silme planına eklenir — Temizlik sekmesinde Uygula'ya basınca silinir.</p>
    </div>`;
  packagesEl.querySelectorAll('.pkg-old-plan').forEach((btn) => {
    btn.onclick = () => { rememberRetry(() => addAppImagesToPlan(pkgImageGroups[Number(btn.dataset.group)] || [])); addAppImagesToPlan(pkgImageGroups[Number(btn.dataset.group)] || []); };
  });
}

function pkgChecked(kind) {
  return [...packagesEl.querySelectorAll(`.pkg-check[data-kind="${kind}"]:checked`)].map((cb) => cb.value);
}

let pkgArmed = false;
let pkgArmTimer = null;
function disarmPkgRemove() {
  pkgArmed = false;
  clearTimeout(pkgArmTimer);
  const btn = document.getElementById('btn-pkg-remove');
  if (btn) {
    btn.textContent = 'Seçilenleri kaldır';
    btn.classList.remove('ready');
  }
}

// Kaldırma akışı (packages-remove.mjs): apt/snap/flatpak doğrudan kaldırılır;
// seçili AppImage'lar — yalnızca onlar seçili olsa bile — silme planına gider,
// sessizce yok sayılmaz. Akışın kendisi birim testli bağımsız modüldedir.
const removeSelectedPackages = createPackagesRemover({
  checked: pkgChecked,
  removePackages: RemovePackages,
  removeApps: RemoveApps,
  addImagesToPlan: (paths) => addAppImagesToPlan(paths, 'Plana eklemek için AppImage seçin.'),
  setBusy,
  setOutput,
  showStatus,
  showFailure: showRunFailure,
  reload: loadPackages,
});

packagesEl.addEventListener('click', async (e) => {
  const btn = e.target.closest('button');
  if (!btn) return;
  if (btn.id === 'btn-pkg-sim') {
    const names = pkgChecked('apt');
    if (names.length === 0) { showStatus('Simülasyon için apt paketi seçin.', 'error'); return; }
    rememberRetry(() => document.getElementById('btn-pkg-sim')?.click());
    setBusy(true);
    showStatus('Simülasyon çalışıyor... hiçbir şey silinmez', 'running');
    setOutput('Bekleyin...', 'paketler', false);
    try {
      setOutput(await RemovePackages(names, true), 'paketler');
      showStatus('Simülasyon tamamlandı; hiçbir şey silinmedi.', 'success');
    } catch (err) {
      setOutput(String(err), 'paketler');
      showRunFailure(err, 'Simülasyon başarısız (günlüğe bakın).');
    } finally { setBusy(false); }
  } else if (btn.id === 'btn-pkg-remove') {
    if (!pkgArmed) {
      pkgArmed = true;
      btn.textContent = 'Emin misiniz? Onay için tekrar basın';
      btn.classList.add('ready');
      pkgArmTimer = setTimeout(disarmPkgRemove, 4000);
      return;
    }
    disarmPkgRemove();
    rememberRetry(() => document.getElementById('btn-pkg-remove')?.click());
    await removeSelectedPackages();
  }
});

async function addAppImagesToPlan(paths, emptyMsg) {
  if (busy) { showBusyStatus(); return; }
  if (!paths || paths.length === 0) { showStatus(emptyMsg || 'Plana eklemek için AppImage seçin.', 'error'); return; }
  setBusy(true);
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus('Plan hazırlanıyor... hiçbir dosya silinmez', 'running');
  try {
    const plan = await CreatePlanFromPaths(paths);
    if (plan.fileCount === 0) {
      showStatus('Planda dosya yok; seçilen AppImage bulunamadı.', 'error');
    } else {
      renderPlan(plan);
      activateTab('temizlik');
      showStatus('Uygulamak için “Uygula”ya basın.', 'success');
    }
  } catch (err) {
    setOutput(String(err), 'plan oluşturulamadı');
    showRunFailure(err, 'Plan oluşturulamadı: ' + String(err));
  } finally { setBusy(false); }
}

const packagesLoader = createPackagesLoader({
  isBusy: () => busy,
  setBusy,
  scan: ScanPackages,
  onStart: () => showStatus("Paketler taranıyor…", "running"),
  onSuccess: (data) => {
    renderPackages(data);
    showStatus("Hazır");
  },
  onError: (err) => {
    console.error(err);
    packagesEl.innerHTML = '<div class="result-empty">Paket taraması yapılamadı.</div>';
    setOutput(String(err), 'paket taraması');
    showRunFailure(err, "Paket taraması yapılamadı (Paketler sekmesine bakın).");
  },
});

function loadPackages() {
  // Başka betik işlemi sürerken istek kuyruğa girer; setBusy(false)
  // sonrasında loader bir kez güvenle çalıştırır.
  packagesLoader.load();
}

loadPackages();

// Çalışan sistemin tanıma kartı: profil açılışta bir kez okunur.
function renderProfile(p) {
  if (!p) {
    profileEl.innerHTML = '<div class="result-empty">Sistem profili okunamadı.</div>';
    return;
  }
  const chips = [];
  if (p.os) chips.push(`<span class="stat">🖥 <b>${escapeHTML(p.os)}</b></span>`);
  if (p.kernel) chips.push(`<span class="stat">çekirdek <b>${escapeHTML(p.kernel)}</b></span>`);
  if (p.cpu) chips.push(`<span class="stat">CPU <b>${escapeHTML(p.cpu)}</b>${p.cores ? ` · ${p.cores} çekirdek` : ''}</span>`);
  if (p.ramTotalBytes > 0) chips.push(`<span class="stat">RAM <b>${formatBytes(p.ramTotalBytes)}</b>${p.ramAvailableBytes > 0 ? ` (boşta ${formatBytes(p.ramAvailableBytes)})` : ''}</span>`);
  if (p.hostname) chips.push(`<span class="stat mono">${escapeHTML(p.hostname)}</span>`);
  const diskRows = (p.disks || []).map((d) => `
    <div class="scan-row">
      <span class="scan-main"><span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span></span>
      <div class="bar-track"><i style="width:${barPercent(d.usedBytes, d.totalBytes)}%"></i></div>
      <span class="v">${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)}</span>
      <span></span>
    </div>`).join('');
  profileEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>🖥 Çalışan sistem</h3><span class="when">anlık tanıma · ölçüm hiçbir şeyi değiştirmez</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${diskRows}
    </div>`;
}

function loadProfile() {
  SystemProfile().then(renderProfile).catch(() => {
    profileEl.innerHTML = '<div class="result-empty">Sistem profili okunamadı.</div>';
  });
}

function loadScheduledTasks() {
  ScheduledTasks().then((data) => {
    scheduledTasksEl.innerHTML = renderScheduledTasks(data);
    document.getElementById('scheduled-task-refresh')?.addEventListener('click', loadScheduledTasks);
  }).catch((err) => {
    console.error(err);
    scheduledTasksEl.innerHTML = '<div class="result-empty">Zamanlanmış görev bilgisi alınamadı.</div>';
  });
}

// Keşif büyüme uyarı eşikleri: zamanlanan keşfin büyüme karşılaştırmasında
// kullandığı KESIF_ALERT_BYTES/PCT değerleri; yapılandırma dosyasına yazılır
// (ortam değişkeni tanımlıysa o baskın gelir ve burada işaretlenir).
function renderKesifAyarlar(a) {
  if (!a) {
    kesifAyarEl.innerHTML = '<div class="result-empty">Keşif eşikleri okunamadı.</div>';
    return;
  }
  const gib = a.alertBytes / 1073741824;
  kesifAyarEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>📈 Keşif büyüme uyarısı eşikleri</h3><span class="when">zamanlanan keşif karşılaştırması · dosyaya kaydedilir</span>
      </div>
      <div class="ayar-grid">
        <label>Büyüme eşiği (GiB) <input id="kesif-alert-gib" type="number" min="0" step="0.25" value="${gib}"></label>
        <label>Yüzde eşiği (%) <input id="kesif-alert-pct" type="number" min="0" max="100" step="1" value="${a.alertPct}"></label>
        <button id="kesif-ayar-kaydet" class="btn">Kaydet</button>
      </div>
      ${a.envOverride
        ? '<div class="scan-note">KESIF_ALERT_BYTES / KESIF_ALERT_PCT ortam değişkeni tanımlı: zamanlanan keşif yapılandırma yerine ortam değerini kullanır.</div>'
        : `<div class="scan-desc">Yapılandırma dosyası: <span class="mono">${escapeHTML(a.configPath)}</span></div>`}
      <div id="kesif-ayar-durum" class="scan-desc" role="status"></div>
    </div>`;
  document.getElementById('kesif-ayar-kaydet').addEventListener('click', saveKesifAyarlar);
}

function loadKesifAyarlar() {
  KesifAyarlari().then(renderKesifAyarlar).catch(() => {
    kesifAyarEl.innerHTML = '<div class="result-empty">Keşif eşikleri okunamadı.</div>';
  });
}

function saveKesifAyarlar() {
  const gib = parseFloat(document.getElementById('kesif-alert-gib').value);
  const pct = parseInt(document.getElementById('kesif-alert-pct').value, 10);
  const durum = document.getElementById('kesif-ayar-durum');
  if (!Number.isFinite(gib) || gib < 0 || !Number.isInteger(pct) || pct < 0 || pct > 100) {
    durum.textContent = 'Geçersiz değer: GiB en az 0, yüzde 0-100 olmalı.';
    return;
  }
  KesifAyarlariKaydet(Math.round(gib * 1073741824), pct).then(() => {
    durum.textContent = 'Kaydedildi; zamanlanan keşif bir sonraki çalışmada kullanır.';
    loadKesifAyarlar();
  }).catch((e) => { durum.textContent = `Kaydedilemedi: ${e}`; });
}

// Çöp kutusu görünürlüğü: --cop-kutusu-durum özeti; boşaltma çift tıklama
// onaylı tek eylem (paket kaldırma deseni), makbuz çıktı kartına işlenir.
let trashArmed = false;
let trashArmTimer = null;

function disarmTrashEmpty() {
  trashArmed = false;
  if (trashArmTimer) { clearTimeout(trashArmTimer); trashArmTimer = null; }
  const btn = document.getElementById('trash-empty-btn');
  if (btn) {
    const label = btn.dataset.idleLabel || 'Şimdi tamamen boşalt';
    btn.textContent = label;
    btn.classList.remove('ready');
  }
}

function renderTrashStatus(st) {
  const el = document.getElementById('trash-card');
  if (!el) return;
  if (!st) {
    el.innerHTML = '<div class="result-empty">Çöp kutusu durumu okunamadı.</div>';
    return;
  }
  const oldest = st.oldestName
    ? `<span class="mono">${escapeHTML(st.oldestName)}</span> (${st.oldestAgeDays} gün önce, ${escapeHTML(st.oldestDate)})`
    : 'yok';
  const reclaim = st.sessions > 0
    ? `<div class="scan-desc"><strong>Boşaltınca açılacak alan:</strong> ${escapeHTML(st.totalText)} <span class="muted">(kalıcı silme; geri alınamaz)</span></div>`
    : `<div class="scan-desc muted">Çöp kutusu boş; açılacak alan yok.</div>`;
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>🗑️ Çöp kutusu</h3><span class="when">yer hesabı · geri alınabilir silmeler</span>
      </div>
      <div class="scan-desc"><strong>Tutulan alan:</strong> ${escapeHTML(st.totalText)} <span class="muted">(${Number(st.totalBytes).toLocaleString('tr-TR')} bayt)</span></div>
      <div class="scan-desc"><strong>Bekleyen oturum:</strong> ${st.sessions}</div>
      <div class="scan-desc"><strong>En eski kayıt:</strong> ${oldest}</div>
      <div class="scan-desc">Saklama: ${st.retentionDays} gün · azami boyut: ${escapeHTML(st.maxBytesText)} · azami oturum: ${escapeHTML(st.maxSessionsText)}</div>
      <div class="scan-desc">${escapeHTML(st.nextPrune || '')}</div>
      ${reclaim}
      <button id="trash-empty-btn" class="btn" ${st.sessions > 0 ? '' : 'disabled'}>${st.sessions > 0 ? `Şimdi tamamen boşalt (${escapeHTML(st.totalText)} açılacak)` : 'Çöp kutusu zaten boş'}</button>
    </div>`;
  const tbtn = document.getElementById('trash-empty-btn');
  if (tbtn) {
    tbtn.dataset.idleLabel = tbtn.textContent;
    tbtn.addEventListener('click', emptyTrashNow);
  }
}

function loadTrashStatus() {
  TrashStatus().then(renderTrashStatus).catch(() => {
    const el = document.getElementById('trash-card');
    if (el) el.innerHTML = '<div class="result-empty">Çöp kutusu durumu okunamadı.</div>';
  });
}

async function emptyTrashNow() {
  const btn = document.getElementById('trash-empty-btn');
  if (!btn || btn.disabled) return;
  if (!trashArmed) {
    trashArmed = true;
    btn.textContent = 'Emin misiniz? Kalıcı silinecek — tekrar basın';
    btn.classList.add('ready');
    trashArmTimer = setTimeout(disarmTrashEmpty, 4000);
    return;
  }
  disarmTrashEmpty();
  setBusy(true);
  showStatus('Çöp kutusu boşaltılıyor...', 'running');
  setOutput('Bekleyin...', 'temizlik', false);
  try {
    setOutput(await EmptyTrash(), 'temizlik');
    showStatus('Çöp kutusu boşaltıldı. Makbuz çıktı günlüğünde.', 'success');
  } catch (err) {
    setOutput(String(err), 'temizlik');
    showRunFailure(err, 'Çöp kutusu boşaltılamadı (günlüğe bakın).');
  } finally {
    setBusy(false);
    loadTrashStatus();
  }
}

// Sağlık kartı: --dogrula doktorunun bulguları (salt okunur özet).
function renderDoctorHealth(findings) {
  const el = document.getElementById('health-card');
  if (!el) return;
  if (!findings) {
    el.innerHTML = '<div class="result-empty">Sağlık denetimi okunamadı.</div>';
    announcer.announce('Sağlık denetimi okunamadı.', true);
    return;
  }
  const budget = findings.find((f) => f.text.startsWith('Durum bütçesi:'));
  const warns = findings.filter((f) => f.level === 'UYARI' && f !== budget);
  const infos = findings.filter((f) => f.level === 'BILGI');
  const oks = findings.filter((f) => f.level === 'OK' && f !== budget);
  const row = (f) => `<div class="scan-desc"><span class="tag ${f.level === 'UYARI' ? 'file' : 'sys'}">${escapeHTML(f.level)}</span> ${escapeHTML(f.text)}</div>`;
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>🩺 Sağlık</h3><span class="when">durum dosyaları · salt okunur denetim</span>
        <button id="doctor-refresh" class="btn small">Yenile</button>
      </div>
      <div class="scan-desc">${oks.length} uygun · ${warns.length} uyarı · ${infos.length} bilgi</div>
      ${budget ? `<div class="scan-desc"><span class="tag ${budget.level === 'UYARI' ? 'file' : 'sys'}">DURUM</span> ${escapeHTML(budget.text)}</div>` : ''}
      ${warns.map(row).join('')}
      ${infos.map(row).join('')}
    </div>`;
  document.getElementById('doctor-refresh')?.addEventListener('click', loadDoctorHealth);
  announcer.announce(
    `Sağlık denetimi tamamlandı: ${oks.length} uygun, ${warns.length} uyarı, ${infos.length} bilgi.`,
    warns.length > 0);
}

function loadDoctorHealth() {
  const el = document.getElementById('health-card');
  if (el) el.innerHTML = '<div class="result-empty">Sağlık denetimi koşuluyor…</div>';
  DoctorHealth().then(renderDoctorHealth).catch(() => {
    if (el) el.innerHTML = '<div class="result-empty">Sağlık denetimi okunamadı.</div>';
    announcer.announce('Sağlık denetimi okunamadı.', true);
  });
}

// Hatırlanan envanter: betiğin sakladığı son ölçümün özeti. Taze tarama
// bu kartı yeni toplamlarla günceller.
function renderRemembered(rem) {
  if (!rem || !rem.hasPrevious) {
    invRememberedEl.innerHTML = '<div class="result-empty">Henüz hatırlanan envanter yok. Envanter ölçümü yapın; özeti burada saklanır.</div>';
    return;
  }
  const when = rem.createdEpoch > 0
    ? new Date(rem.createdEpoch * 1000).toLocaleString('tr-TR') : '—';
  const chips = [
    `<span class="stat"><b>${rem.trackedFiles || 0}</b> kayıtlı dosya</span>`,
    `<span class="stat">diskte <b>${formatBytes(rem.totalDiskBytes)}</b></span>`,
  ];
  if (rem.filesystem && rem.filesystem.availableBytes) {
    chips.push(`<span class="stat">boş alan <b>${formatBytes(rem.filesystem.availableBytes)}</b></span>`);
  }
  if (rem.hasEarlierRecord) {
    const d = signedDelta((rem.totalDiskBytes || 0) - (rem.prevTotalDiskBytes || 0));
    const prevWhen = rem.prevCreatedEpoch > 0
      ? new Date(rem.prevCreatedEpoch * 1000).toLocaleDateString('tr-TR') : '';
    const fileDelta = (rem.trackedFiles || 0) - (rem.prevTrackedFiles || 0);
    const fileText = fileDelta === 0 ? 'dosya sayısı aynı'
      : `${fileDelta > 0 ? '+' : ''}${fileDelta} dosya`;
    chips.push(`<span class="stat" title="Önceki kayıt: ${escapeHTML(prevWhen)} · ${escapeHTML(fileText)}">önceki ölçüme göre <span class="${d.kind}">${d.text}</span></span>`);
  }
  if (!rem.complete) chips.push('<span class="stat warn">KISMİ kayıt</span>');
  const dirs = [...(rem.dirs || [])].sort((a, b) => (b.diskBytes || 0) - (a.diskBytes || 0)).slice(0, 5);
  const maxDir = Math.max(1, dirs[0]?.diskBytes || 0);
  const dirRows = dirs.map((d) => `
    <div class="bar-row">
      <span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span>
      <div class="bar-track"><i style="width:${barPercent(d.diskBytes, maxDir)}%"></i></div>
      <span class="v">${formatBytes(d.diskBytes)}</span>
      <span class="v">${d.count || 0} dosya</span>
    </div>`).join('');
  invRememberedEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>🗄 Son ölçümün kaydı</h3><span class="when">${escapeHTML(when)} · yeni ölçüm bu kaydı günceller</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${dirRows}
    </div>`;
}

function rememberedFromInfo(inv) {
  return {
    hasPrevious: (inv.trackedFiles || 0) > 0,
    createdEpoch: Math.floor(Date.now() / 1000),
    complete: inv.complete,
    trackedFiles: inv.trackedFiles || 0,
    totalDiskBytes: inv.totalDiskBytes || 0,
    totalApparentBytes: inv.totalApparentBytes || 0,
    filesystem: inv.filesystem || null,
    dirs: inv.dirs || [],
  };
}

btnScan.onclick = async () => {
  activateTab('tarama');
  activateTaramaSubtab('kesif');
  rememberRetry(() => btnScan.click());
  setBusy(true);
  btnScanCancel.hidden = false;
  const started = Date.now();
  let progress = '';
  const offProgress = EventsOn('kesif:progress', (msg) => { progress = String(msg || ''); });
  const tick = () => {
    const sec = Math.max(0, Math.floor((Date.now() - started) / 1000));
    const detail = progress ? ` · ${progress}` : '';
    showStatus(`Sistem taranıyor… ${sec} sn${detail} · hiçbir dosya silinmez`, "running");
  };
  tick();
  const scanTimer = setInterval(tick, 1000);
  setOutput("Bekleyin...", 'sistem taraması', false);

  try {
    const scan = await ScanBloat();
    const elapsed = Math.max(0, Math.floor((Date.now() - started) / 1000));
    setOutput(scan.output, 'sistem taraması');
    renderScan(scan);
    updateTabBadges({tarama: scan.spots?.length || 0});
    showStatus(
      `Tarama tamamlandı (${elapsed} sn): ${scan.spots.length} konum, ölçülen toplam ${formatBytes(scan.totalBytes)}. Hiçbir dosya silinmedi.`,
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'sistem taraması');
    if (String(err).includes('iptal edildi')) {
      showStatus("Tarama iptal edildi. Hiçbir dosya silinmedi.", "");
    } else {
      showRunFailure(err, "Sistem taraması yapılamadı (günlüğe bakın).");
    }
  } finally {
    clearInterval(scanTimer);
    offProgress();
    btnScanCancel.hidden = true;
    setBusy(false);
  }
};

btnScanCancel.onclick = async () => {
  btnScanCancel.disabled = true;
  try {
    await CancelScanBloat();
  } catch (err) {
    console.error(err);
  } finally {
    btnScanCancel.disabled = false;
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
  const growing = (inv.growing || []).filter((g) => (g.deltaDiskBytes || 0) > 0);
  const openDeleted = inv.openDeleted || [];
  if (dirs.length === 0 && files.length === 0 && growing.length === 0 && openDeleted.length === 0) {
    invResultsEl.innerHTML = '<div class="result-empty">Henüz envanter ölçümü yok. Aşağıdan Envanter düğmesiyle ölçüm yapın.</div>';
    invGrowEl.innerHTML = '<div class="result-empty">Henüz envanter ölçümü yok.</div>';
    invFilesEl.innerHTML = '<div class="result-empty">Henüz envanter ölçümü yok.</div>';
    for (const name of INV_SUBTABS) {
      const b = document.querySelector(`.inv-subtab[data-subtab="${name}"]`);
      if (b) b.textContent = subtabLabel(name, 0);
    }
    refreshResultsEmpty();
    return;
  }
  updateFsMini(inv.filesystem);

  const chips = [`<span class="stat"><b>${inv.trackedFiles || 0}</b> izlenen dosya</span>`,
    `<span class="stat">diskte <b>${formatBytes(inv.totalDiskBytes)}</b></span>`];
  if (inv.changes?.hasPrevious && inv.changes.deltaDiskBytes != null) {
    const d = signedDelta(inv.changes.deltaDiskBytes);
    chips.push(`<span class="stat">fark <span class="${d.kind}">${d.text}</span></span>`);
  }
  if (growing.length > 0) {
    chips.push(`<span class="stat warn">${growing.length} büyüyen</span>`);
  }
  if (inv.openDeletedBytes > 0) {
    chips.push(`<span class="stat">silinmiş-açık <b>${formatBytes(inv.openDeletedBytes)}</b></span>`);
  }
  if (!inv.complete) {
    chips.push(`<span class="stat warn">KISMİ tarama</span>`);
  }

  const maxDir = Math.max(1, dirs[0]?.diskBytes || 0);
  const dirRows = dirs.slice(0, 8).map((d, i) => {
    const sd = signedDelta(d.deltaDiskBytes);
    const deltaText = sd.text || '—';
    return `
    <div class="scan-row inv-row" data-inv-kind="dir" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(d.path)} ayrıntısı">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span>
        <span class="scan-desc">dizin · disk kullanımı</span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(d.diskBytes, maxDir)}%"></i></div>
      <span class="v">${formatBytes(d.diskBytes)} <span class="d ${sd.kind}">${deltaText}</span></span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-browse-btn" data-path="${escapeHTML(d.path)}">İçeriği gör</button>
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(d.path)}">Yolu kopyala</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(d.path)}">Klasörü aç</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>Yol</b><div class="mono" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</div></div>
          <div><b>Diskte</b><div>${formatBytes(d.diskBytes)}</div></div>
          <div><b>Öncekiye göre</b><div class="${sd.kind}">${deltaText}</div></div>
          <div><b>İçerik</b><div>“İçeriği gör” Klasörler sekmesinde bu klasörü açar (salt okunur).</div></div>
        </div>
      </div>
    </div>`;
  }).join('');
  const moreDirs = dirs.length > 8
    ? `<div class="more-note">+${dirs.length - 8} dizin daha — Klasörler sekmesinden tamamına bakılabilir</div>` : '';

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

  invResultsEl.innerHTML = `
    <div class="result-card" id="invCard">
      <div class="result-head">
        <h3>📊 Envanter</h3><span class="when">akıllı takip · önceki görüntüyle karşılaştırmalı</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${trend}${histBlock}
      ${dirRows ? `<div class="mini-title" style="margin-top:10px">Dizinler <span class="mini-note">${dirs.length} kayıt · en büyük üstte · “İçeriği gör” ile gezinin</span></div>${dirRows}${moreDirs}` : '<div class="result-empty">Dizin verisi yok.</div>'}
    </div>`;
  updateTabBadges({envanter: dirs.length + growing.length + files.length});

  // Büyüyenler paneli
  let growBlock = '';
  if (growing.length > 0) {
    const maxGrow = Math.max(1, ...growing.map((x) => x.deltaDiskBytes || 0));
    const growRows = growing.slice(0, 8).map((g, i) => `
    <div class="scan-row inv-row" data-inv-kind="grow" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(g.path)} ayrıntısı">
      <span class="scan-main grow-main">
        <label class="grow-pick" title="Plana almak için seç"><input type="checkbox" class="inv-grow-check" value="${escapeHTML(g.path)}"></label>
        <span class="grow-text">
          <span class="p" title="${escapeHTML(g.path)}">${escapeHTML(g.path)}</span>
          <span class="scan-desc">önceki görüntüye göre büyüme</span>
        </span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(g.deltaDiskBytes, maxGrow)}%"></i></div>
      <span class="v"><span class="delta up">+${formatBytes(g.deltaDiskBytes)}</span></span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(g.path)}">Yolu kopyala</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(parentDir(g.path))}">Klasörü aç</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>Yol</b><div class="mono" title="${escapeHTML(g.path)}">${escapeHTML(g.path)}</div></div>
          <div><b>Büyüme</b><div class="delta up">+${formatBytes(g.deltaDiskBytes)}</div></div>
          <div><b>Eylem</b><div>Seçip "Büyüyenleri plana al" ile temizleme planına ekleyin (silme onaylı)</div></div>
        </div>
      </div>
    </div>`).join('');
    const moreGrow = growing.length > 8
      ? `<div class="more-note">+${growing.length - 8} büyüyen daha — tamamı çıktı günlüğünde</div>` : '';
    growBlock = `
      ${growRows}${moreGrow}
      <div style="margin-top:10px"><button id="btn-inv-plan" class="btn secondary small" disabled>Büyüyenleri plana al</button></div>`;
  }
  invGrowEl.innerHTML = `
    <div class="result-card" id="invGrowCard">
      <div class="result-head">
        <h3>📈 Büyüyenler</h3><span class="when">önceki görüntüye göre artan dosyalar</span>
        <div class="stat-chips">${growing.length > 0 ? `<span class="stat warn">${growing.length} büyüyen</span>` : '<span class="stat">büyüme yok</span>'}</div>
      </div>
      ${growBlock || '<div class="result-empty">Önceki görüntüye göre belirgin büyüyen dosya yok.</div>'}
    </div>`;

  // Büyük dosyalar + silinmiş-açık paneli
  const maxFile = Math.max(1, ...files.map((f) => f.diskBytes || 0));
  const fileRows = files.slice(0, 6).map((f, i) => `
    <div class="scan-row inv-row" data-inv-kind="file" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(f.path)} ayrıntısı">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(f.path)}">${escapeHTML(f.path)}</span>
        <span class="scan-desc">${(f.labels || []).length ? (f.labels || []).map((l) => escapeHTML(l)).join(', ') : 'büyük dosya'}</span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(f.diskBytes, maxFile)}%"></i></div>
      <span class="v">${formatBytes(f.diskBytes)}</span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(f.path)}">Yolu kopyala</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(parentDir(f.path))}">Klasörü aç</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>Yol</b><div class="mono" title="${escapeHTML(f.path)}">${escapeHTML(f.path)}</div></div>
          <div><b>Boyut</b><div>${formatBytes(f.diskBytes)}</div></div>
          <div><b>Etiketler</b><div>${(f.labels || []).length ? (f.labels || []).map((l) => `<span class="${labelClass(l)}">${escapeHTML(l)}</span>`).join(' ') : '—'}</div></div>
        </div>
      </div>
    </div>`).join('');
  const moreFiles = files.length > 6
    ? `<div class="more-note">+${files.length - 6} dosya daha — tamamı çıktı günlüğünde</div>` : '';

  let openBlock = '';
  if (openDeleted.length > 0) {
    const odRows = openDeleted.slice(0, 5).map((o, i) => `
    <div class="scan-row inv-row" data-inv-kind="open" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(o.path)} ayrıntısı">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(o.path)}">${escapeHTML(o.path)}</span>
        <span class="scan-desc">silinmiş ama süreç açık tutuyor · PID ${escapeHTML(o.pid)}</span>
      </span>
      <div class="bar-track"><i style="width:0%"></i></div>
      <span class="v">${formatBytes(o.sizeBytes)}</span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(o.path)}">Yolu kopyala</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>Yol</b><div class="mono" title="${escapeHTML(o.path)}">${escapeHTML(o.path)}</div></div>
          <div><b>Boyut</b><div>${formatBytes(o.sizeBytes)}</div></div>
          <div><b>Süreç</b><div class="mono">PID ${escapeHTML(o.pid)} · ${escapeHTML(o.command)}</div></div>
          <div><b>Not</b><div>Alan, süreç kapanınca/restart olunca geri kazanılır. Betik bu dosyaları silmez.</div></div>
        </div>
      </div>
    </div>`).join('');
    const moreOd = openDeleted.length > 5
      ? `<div class="more-note">+${openDeleted.length - 5} dosya daha — tamamı çıktı günlüğünde</div>` : '';
    openBlock = `
      <div class="mini-title" style="margin-top:10px">Silinmiş ama açık <span class="mini-note">${openDeleted.length} kayıt</span></div>
      ${odRows}${moreOd}
      <div class="od-guide">Bu dosyalar diskten silinmiş görünse de süreçler hâlâ açık tutuyor; alan, ilgili süreç yeniden başlatıldığında ya da kapandığında geri kazanılır. Betik bu dosyaları silmez — süreci siz kapatın.</div>`;
  }

  invFilesEl.innerHTML = `
    <div class="result-card" id="invFilesCard">
      <div class="result-head">
        <h3>📄 Büyük dosyalar</h3><span class="when">izlenen en büyük dosyalar · silme önerisi yok</span>
        <div class="stat-chips"><span class="stat"><b>${files.length}</b> dosya</span>${openDeleted.length > 0 ? `<span class="stat warn">${openDeleted.length} silinmiş-açık</span>` : ''}</div>
      </div>
      ${fileRows ? `<div class="mini-title">Büyük dosyalar <span class="mini-note">${files.length} kayıt</span></div>${fileRows}${moreFiles}` : '<div class="result-empty">Büyük dosya kaydı yok.</div>'}
      ${openBlock}
    </div>`;

  const invCounts = {
    ozet: dirs.length,
    buyuyen: growing.length,
    dosyalar: files.length + openDeleted.length,
    klasorler: dirs.length,
  };
  for (const name of INV_SUBTABS) {
    const b = document.querySelector(`.inv-subtab[data-subtab="${name}"]`);
    if (b) b.textContent = subtabLabel(name, invCounts[name] ?? 0);
  }
  refreshResultsEmpty();
}

// —— Klasör gezgini (Envanter → Klasörler) ——
// Tek gezgin: envanter satırındaki “İçeriği gör” buraya yönlenir.
// Tarama salt okunur: BrowseInventoryDirectory yalnızca ev altını listeler.
// Seçilen öğeler plana eklenir; silme ancak ayrı bir onayla uygulanır.
// info null ise henüz yüklenmedi (loaded ayrı alan tutulmaz).
let folderState = { path: '.', info: null, shortcuts: null, query: '', sort: 'name', selected: new Set() };

const folderEntriesEl = document.getElementById('folder-entries');
const folderCrumbsEl = document.getElementById('folder-crumbs');
const folderShortcutsEl = document.getElementById('folder-shortcuts');
const folderMetaEl = document.getElementById('folder-meta');
const folderFilterEl = document.getElementById('folder-filter');
const folderSortEl = document.getElementById('folder-sort');
const folderUpBtn = document.getElementById('folder-up');
const folderOpenOsBtn = document.getElementById('folder-open-os');
const folderPlanBtn = document.getElementById('folder-plan');

function renderFolderCrumbs(relPath) {
  folderCrumbsEl.innerHTML = breadcrumbParts(relPath).map((p, i, arr) => {
    const sep = i > 0 ? '<span class="crumb-sep" aria-hidden="true">/</span>' : '';
    const last = i === arr.length - 1;
    return `${sep}<button type="button" class="crumb${last ? ' current' : ''}" data-path="${escapeHTML(p.path)}"${last ? ' aria-current="page" disabled' : ''}>${escapeHTML(p.label)}</button>`;
  }).join('');
}

function renderFolderShortcuts() {
  const active = folderState.path;
  folderShortcutsEl.innerHTML = (folderState.shortcuts || []).map((s) => `
    <button type="button" class="folder-chip${active === s.path ? ' active' : ''}" data-path="${escapeHTML(s.path)}" title="${escapeHTML(s.path)}">${escapeHTML(s.label)}</button>
  `).join('');
}

function renderFolderEntries() {
  const info = folderState.info;
  const q = folderState.query;
  const visible = sortBrowseEntries(filterBrowseEntries(info?.entries, q), folderState.sort);
  const sum = browseSummary(info);
  const bits = [`<b>${sum.dirs}</b> klasör`, `<b>${sum.files}</b> dosya`];
  if (q) bits.push(`süzme: “${escapeHTML(q)}” → ${visible.length}`);
  if (sum.truncated) bits.push('<span class="warn">ilk 500 girdi gösteriliyor</span>');
  if (sum.warnings) bits.push(`<span class="warn">${sum.warnings} uyarı</span>`);
  folderMetaEl.innerHTML = bits.join(' · ');

  const selected = folderState.selected || new Set();
  const rows = visible.map((entry) => {
    const size = entry.sizeComplete
      ? formatBytes(entry.sizeBytes)
      : `≥ ${formatBytes(entry.sizeBytes)}`;
    const type = entry.isSymlink ? 'sembolik bağlantı' : entry.isDir ? 'klasör' : 'dosya';
    const open = entry.isDir && !entry.isSymlink
      ? `<button type="button" class="btn secondary tiny folder-go" data-path="${escapeHTML(entry.path)}">Aç</button>`
      : '';
    const sys = `<button type="button" class="btn secondary tiny folder-sys" data-path="${escapeHTML(entry.path)}" title="Sistem dosya yöneticisinde aç">↗</button>`;
    const pick = entry.isSymlink
      ? '<span class="folder-pick-gap" aria-hidden="true"></span>'
      : `<input type="checkbox" class="folder-pick" data-path="${escapeHTML(entry.path)}" aria-label="${escapeHTML(entry.name)} seç" ${selected.has(entry.path) ? 'checked' : ''}>`;
    return `
      <div class="inv-browser-entry folder-row" data-name="${escapeHTML(entry.name)}">
        ${pick}
        <span class="folder-name">${entry.isDir ? '📁' : '📄'} ${escapeHTML(entry.name)}</span>
        <span class="folder-type">${type}</span>
        <span class="folder-size">${size}</span>
        <span class="folder-acts">${open}${sys}</span>
      </div>`;
  }).join('');

  folderEntriesEl.innerHTML = rows ||
    `<div class="result-empty">${q ? 'Süzmeye uyan girdi yok.' : 'Klasör boş.'}</div>`;
  syncFolderPlanButton();
}

function syncFolderPlanButton() {
  if (!folderPlanBtn) return;
  const n = folderState.selected?.size || 0;
  folderPlanBtn.disabled = busy || n === 0;
  folderPlanBtn.textContent = n > 0 ? `Seçilen ${n} öğeyi plana al` : 'Seçilenleri plana al';
}

async function loadFolderBrowser(relPath) {
  const path = relPath || '.';
  folderState.path = path;
  folderState.selected = new Set();
  syncFolderPlanButton();
  renderFolderCrumbs(path);
  renderFolderShortcuts();
  folderEntriesEl.innerHTML = '<div class="result-empty">Yükleniyor…</div>';
  try {
    folderState.info = await BrowseInventoryDirectory(path);
    renderFolderEntries();
    folderOpenOsBtn.disabled = false;
  } catch (err) {
    folderState.info = null;
    folderEntriesEl.innerHTML = `<div class="inv-browser-warning">${escapeHTML(String(err))}</div>`;
    folderMetaEl.textContent = '';
    folderOpenOsBtn.disabled = true;
  }
}

// Navigasyon: süzgeci sıfırla ve hedef klasörü yükle.
function navigateFolder(relPath) {
  folderState.query = '';
  if (folderFilterEl) folderFilterEl.value = '';
  return loadFolderBrowser(relPath);
}

async function ensureFolderBrowser() {
  if (!folderState.shortcuts) {
    try {
      folderState.shortcuts = mergeShortcuts(await InventoryShortcuts());
    } catch {
      folderState.shortcuts = mergeShortcuts(null);
    }
  }
  // Aynı yol zaten yüklüyse yeniden çekme.
  if (folderState.info) {
    renderFolderShortcuts();
    renderFolderEntries();
    return;
  }
  await loadFolderBrowser(folderState.path);
}

// “İçeriği gör”: Klasörler sekmesini aç ve o klasörü göster.
async function openInFolderBrowser(relPath) {
  activateInventorySubtab('klasorler');
  await navigateFolder(relPath);
}

folderShortcutsEl?.addEventListener('click', (e) => {
  const chip = e.target.closest('.folder-chip');
  if (chip) navigateFolder(chip.dataset.path || '.');
});

folderCrumbsEl?.addEventListener('click', (e) => {
  const crumb = e.target.closest('.crumb');
  if (crumb && !crumb.disabled) navigateFolder(crumb.dataset.path || '.');
});

folderEntriesEl?.addEventListener('click', async (e) => {
  const go = e.target.closest('.folder-go');
  if (go) {
    await navigateFolder(go.dataset.path || '.');
    return;
  }
  const sys = e.target.closest('.folder-sys');
  if (sys) {
    try {
      await OpenFolder(sys.dataset.path || '.');
      showStatus('Sistem dosya yöneticisinde açıldı.', 'success');
    } catch (err) {
      showStatus(`Açılamadı: ${err}`, 'error');
    }
  }
});

folderEntriesEl?.addEventListener('change', (e) => {
  const cb = e.target.closest('.folder-pick');
  if (!cb) return;
  const path = cb.dataset.path || '';
  if (!path) return;
  if (cb.checked) folderState.selected.add(path);
  else folderState.selected.delete(path);
  syncFolderPlanButton();
});

folderPlanBtn?.addEventListener('click', async () => {
  if (busy) { showBusyStatus(); return; }
  const paths = [...(folderState.selected || [])];
  if (paths.length === 0) return;
  rememberRetry(() => document.getElementById('folder-plan')?.click());
  setBusy(true);
  syncFolderPlanButton();
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus('Plan hazırlanıyor... hiçbir dosya silinmez', 'running');
  try {
    const plan = await CreatePlanFromPaths(paths);
    if (plan.fileCount === 0 && plan.dirCount === 0) {
      showStatus('Planda öğe yok; seçilenler artık bulunamadı.', 'error');
    } else {
      renderPlan(plan);
      activateTab('temizlik');
      showStatus('Uygulamak için “Uygula”ya basın.', 'success');
    }
  } catch (err) {
    setOutput(String(err), 'plan oluşturulamadı');
    showRunFailure(err, 'Plan oluşturulamadı: ' + String(err));
  } finally {
    setBusy(false);
    syncFolderPlanButton();
  }
});

folderFilterEl?.addEventListener('input', () => {
  folderState.query = folderFilterEl.value || '';
  if (folderState.info) renderFolderEntries();
});

folderSortEl?.addEventListener('change', () => {
  folderState.sort = folderSortEl.value === 'size' ? 'size' : 'name';
  if (folderState.info) renderFolderEntries();
});

folderUpBtn?.addEventListener('click', () => {
  const parent = parentRelPath(folderState.path);
  if (parent != null) navigateFolder(parent);
});

folderOpenOsBtn?.addEventListener('click', async () => {
  try {
    await OpenFolder(folderState.path);
    showStatus('Klasör sistem dosya yöneticisinde açıldı.', 'success');
  } catch (err) {
    showStatus(`Klasör açılamadı: ${err}`, 'error');
  }
});

// Envanter dizin satırı → “İçeriği gör” (tek gezgin: Klasörler sekmesi).
document.addEventListener('click', (e) => {
  const browseBtn = e.target.closest('.inv-browse-btn');
  if (!browseBtn) return;
  e.stopPropagation();
  openInFolderBrowser(browseBtn.dataset.path || '.');
});

// Inventory row detail toggle + actions (scan-row style).
document.addEventListener('click', async (e) => {
  const openBtn = e.target.closest('.inv-open-btn');
  if (openBtn) {
    e.stopPropagation();
    try { await OpenFolder(openBtn.dataset.path); } catch (err) { showStatus(`Klasör açılamadı: ${err}`, "error"); }
    return;
  }
  const copyBtn = e.target.closest('.inv-copy-btn');
  if (copyBtn) {
    e.stopPropagation();
    const text = copyBtn.dataset.path || '';
    try { await navigator.clipboard.writeText(text); showStatus('Yol kopyalandı.', 'success'); }
    catch { showStatus('Yol kopyalanamadı.', 'error'); }
    return;
  }
  const row = e.target.closest('.inv-row');
  if (!row) return;
  if (e.target.closest('button, a, input, label, select, textarea')) return;
  const expanded = row.classList.toggle('expanded');
  row.setAttribute('aria-expanded', expanded ? 'true' : 'false');
  const detail = row.querySelector('.scan-detail');
  if (detail) detail.setAttribute('aria-hidden', expanded ? 'false' : 'true');
});
document.addEventListener('keydown', (e) => {
  if (e.key !== 'Enter' && e.key !== ' ') return;
  const row = e.target.closest('.inv-row');
  if (!row) return;
  if (e.target.closest('button, a, input, label, select, textarea')) return;
  e.preventDefault();
  const expanded = row.classList.toggle('expanded');
  row.setAttribute('aria-expanded', expanded ? 'true' : 'false');
  const detail = row.querySelector('.scan-detail');
  if (detail) detail.setAttribute('aria-hidden', expanded ? 'false' : 'true');
});

// Inventory growers -> plan: picking growers writes a plan (nothing is
// deleted); the existing confirm modal + script re-verification still apply.
document.addEventListener('change', (e) => {
  if (!e.target.classList?.contains('inv-grow-check')) return;
  const btn = document.getElementById('btn-inv-plan');
  if (!btn) return;
  const n = document.querySelectorAll('.inv-grow-check:checked').length;
  btn.disabled = busy || n === 0;
  btn.textContent = n > 0 ? `Seçilen ${n} büyüyen dosyayı plana al` : 'Büyüyenleri plana al';
});

document.addEventListener('click', async (e) => {
  if (e.target.id !== 'btn-inv-plan') return;
  if (busy) { showBusyStatus(); return; }
  const paths = [...document.querySelectorAll('.inv-grow-check:checked')].map((cb) => cb.value);
  if (paths.length === 0) return;
  rememberRetry(() => document.getElementById('btn-inv-plan')?.click());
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
      showStatus('Uygulamak için “Uygula”ya basın.', 'success');
    }
  } catch (err) {
    setOutput(String(err), 'plan oluşturulamadı');
    showRunFailure(err, 'Plan oluşturulamadı: ' + String(err));
  } finally {
    setBusy(false);
  }
});

btnInventory.onclick = async () => {
  activateTab('envanter');
  rememberRetry(() => btnInventory.click());
  setBusy(true);
  btnInventoryCancel.hidden = false;
  const started = Date.now();
  const tick = () => {
    const sec = Math.max(0, Math.floor((Date.now() - started) / 1000));
    showStatus(`Envanter çıkarılıyor… ${sec} sn · hiçbir dosya silinmez`, "running");
  };
  tick();
  const invTimer = setInterval(tick, 1000);
  setOutput("Bekleyin...", 'envanter', false);
  try {
    const inv = await ScanInventory();
    const elapsed = Math.max(0, Math.floor((Date.now() - started) / 1000));
    setOutput(inv.output, 'envanter');
    renderInventory(inv);
    renderRemembered(rememberedFromInfo(inv));
    showStatus(
      `Envanter tamamlandı (${elapsed} sn): ${inv.trackedFiles || 0} izlenen dosya, diskte ${formatBytes(inv.totalDiskBytes)}.` +
      (inv.complete ? '' : ' Tarama kısmi (süre aşımı); toplamlar eksik olabilir.'),
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'envanter');
    if (String(err).includes('iptal edildi')) {
      showStatus("Envanter taraması iptal edildi. Hiçbir dosya silinmez.", "");
    } else {
      showRunFailure(err, "Envanter çıkarılamadı (günlüğe bakın).");
    }
  } finally {
    clearInterval(invTimer);
    btnInventoryCancel.hidden = true;
    setBusy(false);
  }
};

btnInventoryCancel.onclick = async () => {
  btnInventoryCancel.disabled = true;
  try {
    await CancelScanInventory();
  } catch (err) {
    console.error(err);
  } finally {
    btnInventoryCancel.disabled = false;
  }
};

btnClear.onclick = () => {
  if (activeLogLabel) logBuffers.delete(activeLogLabel);
  activeLogLabel = [...logBuffers.keys()].at(-1) ?? null;
  renderLog();
  if (!activeLogLabel) {
    drawerEl.classList.remove('open');
    drawerHeadEl.setAttribute('aria-expanded', 'false');
  }
  if (currentPlan === null) {
    showStatus("Hazır. Hiçbir dosya silinmez.");
  } else {
    showStatus('Uygulamak için “Uygula”ya basın.', 'success');
  }
};
