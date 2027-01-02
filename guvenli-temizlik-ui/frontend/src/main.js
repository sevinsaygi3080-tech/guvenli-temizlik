import './app.css';

import {ApplyPlan, CleanStep, CreatePlanFiltered, CreatePlanFromPaths, CancelScanBloat, CancelScanInventory, DiscardPlan, DoctorHealth, DryRunCleanup, EmptyTrash,
  ExcludePlanPaths, FolderExclusions, GetAvailableSteps, GetCategories, GetScriptVersion, InstallScheduledTask, KesifAyarlari, KesifAyarlariKaydet, LastInventory, LastKesif, MarkFolderExcluded, OpenFolder, PendingPlan, RemoveApps, RemovePackages, RestoreStateSnapshot, ScanBloat, ScanBloatNoHistory, ScanInventory, ScanPackages, ScheduledTasks, SetScheduledTaskEnabled, SetStepSkipped, SystemProfile, TrashStatus, TrialHistory, DecisionArea, UninstallScheduledTask, BrowseInventoryDirectory, InventoryShortcuts} from '../wailsjs/go/main/App';
import {BrowserOpenURL, EventsOn} from '../wailsjs/runtime/runtime';
import {barPercent, escapeHTML, formatBytes, growingSpots, growthForecastText, signedDelta, sparklinePoints, spotSizeText, trendDelta} from './scan-format.mjs';
import {mountConfirmModal} from './modal.mjs';
import {createPackagesLoader} from './packages-loader.mjs';
import {createPackagesRemover} from './packages-remove.mjs';
import {createBusyRetry, isBusyError} from './operation-status.mjs';
import {createArmGuard} from './arm-guard.mjs';
import {decisionReasonHTML, lastRunChipHTML, skipRecheckHintHTML, lockVerdictHTML} from './step-last-run.mjs';
import {UPDATE_CACHE_KEY, UPDATE_DISMISSED_KEY, LATEST_RELEASE_URL, shouldCheckNow, updateCardVisible} from './update-check.mjs';
import {createLogDrawer} from './log-drawer.mjs';
import {FIRST_RUN_KEY, shouldShowFirstRun} from './first-run.mjs';
import {storageGet, storageRemove, storageSet} from './storage.mjs';
import {UI_STEPS_KEY, UI_TAB_KEY, parseStoredSteps, parseStoredTab, serializeSteps} from './ui-state.mjs';
import {createPlanView} from './plan-view.mjs';
import {createInventoryView, rememberedFromInfo} from './inventory-view.mjs';
import {buildErrorReport} from './error-report.mjs';
import {buildCleanupReport} from './cleanup-report.mjs';
import {diskWarnings} from './insights.mjs';
import {renderScheduledTasks} from './scheduled-jobs.mjs';
import {receiptLines} from './receipt.mjs';
import {trialHistoryHTML} from './trial-history.mjs';
import {areaSummaryHTML, stepAreaChipHTML} from './decision-area.mjs';
import {createAnnouncer} from './announce.mjs';
import {createBootFailureReporter} from './boot-failures.mjs';
import {TAB_NAMES, INV_SUBTABS, TARAMA_SUBTABS, isTabName, isSubtab, nextTabName, nextSubtab, tabForCard, tabLabel, subTabsHtml, initSubtabClicks} from './tabs.mjs';
import {breadcrumbParts, parentRelPath, filterBrowseEntries, sortBrowseEntries, mergeShortcuts, browseSummary} from './folder-browser.mjs';
import {t, plural, initBrowserLocale, getLocale, saveLocale, formatInt, formatDateTime, formatDate, translateSignalText, translateRecommendation, stepLabel as localizedStepLabel, categoryLabel as localizedCategoryLabel, spotLabel as localizedSpotLabel, spotHint as localizedSpotHint, doctorLevel, logLabel, translateKnownMessage} from './i18n.mjs';

// GUI locale (default Turkish; choice persisted, see i18n.mjs).
initBrowserLocale();
document.title = t('app.title');

// Only these steps can be written to a plan; the others clean system caches.
const PLAN_STEPS = ['dup', 'big'];

// nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
document.querySelector('#app').innerHTML = `
  <div class="container">
    <a class="skip-link" href="#main-content">${t('a11y.skipToMain')}</a>
    <header class="topbar">
      <div class="logo" aria-hidden="true">🧹</div>
      <div class="topbar-text">
        <h1>${t('app.title')}</h1>
        <p class="subtitle">${t('app.subtitle')}</p>
      </div>
      <div class="spacer"></div>
      <div class="fs-mini">
        <div id="fs-text">${t('app.homeWaiting')}</div>
        <div class="fs-bar"><i id="fs-fill"></i></div>
      </div>
      <button id="btn-first-run-show" class="btn small" type="button">${t('firstRun.showAgain')}</button>
      <button id="btn-shortcuts-show" class="btn small" type="button">${t('shortcuts.button')}</button>
      <label class="sr-only" for="locale-select">${t('app.language')}</label>
      <select id="locale-select" class="locale-select" aria-label="${t('app.language')}"><option value="tr">Türkçe</option><option value="en">English</option><option value="de">Deutsch</option></select>
      <div class="status-pill" id="statusPill" title="${t('app.readyTitle')}"><span class="dot"></span><span id="statusText">${t('app.ready')}</span><button id="btn-retry" class="btn-retry" type="button" hidden>${t('app.retry')}</button></div>
    </header>

    <nav class="tabbar" role="tablist" aria-label="${t('tabs.aria')}">
      <button class="tab active" data-tab="temizlik" role="tab" aria-selected="true" id="tab-temizlik" aria-controls="panel-temizlik">${t('tab.cleanup')}</button>
      <button class="tab" data-tab="envanter" role="tab" aria-selected="false" id="tab-envanter" aria-controls="panel-envanter">${t('tab.inventory')}</button>
      <button class="tab" data-tab="tarama" role="tab" aria-selected="false" id="tab-tarama" aria-controls="panel-tarama">${t('tab.scan')}</button>
      <button class="tab" data-tab="sistem" role="tab" aria-selected="false" id="tab-sistem" aria-controls="panel-sistem">${t('tab.system')}</button>
    </nav>

    <main id="main-content" tabindex="-1">
    <div class="content-scroll" id="panel-temizlik" role="tabpanel" aria-labelledby="tab-temizlik">
      <div id="first-run-card" hidden></div>
      <div id="restore-card" hidden></div>
      <section>
        <div class="step-title">
          <span class="no">1</span><h2>${t('steps.title')}</h2>
          <span class="note">${t('steps.note')}</span>
          <span class="spacer"></span>
          <button id="btn-select-all" class="btn-link">${t('steps.selectAll')}</button>
          <button id="btn-select-none" class="btn-link">${t('steps.selectNone')}</button>
        </div>
        <div class="steps-grid" id="steps-grid"></div>
        <p class="hint">${t('steps.hint')}</p>
      </section>

      <section id="cats-section" class="cats-section dim">
        <div class="step-title">
          <span class="no">2</span><h2>${t('cats.title')}</h2>
          <span class="note" id="cat-note">${t('cats.noteDim')}</span>
        </div>
        <div class="chips" id="cats-grid"></div>
      </section>

      <section>
        <div class="step-title">
          <span class="no">3</span><h2>${t('results.title')}</h2>
          <span class="note">${t('results.note')}</span>
        </div>
        <div id="results">
          <div class="result-empty" id="results-empty">${t('results.empty')}</div>
        </div>
      </section>

      <section class="section-compact" id="trial-section">
        <div class="step-title">
          <h2>${t('trial.title')}</h2>
          <span class="note">${t('trial.note')}</span>
        </div>
        <div id="trial-card"><div class="result-empty">${t('trial.loading')}</div></div>
      </section>

      <section class="section-compact" id="area-section">
        <div class="step-title">
          <h2>${t('area.title')}</h2>
          <span class="note">${t('area.note')}</span>
        </div>
        <div id="area-card"><div class="result-empty">${t('area.loading')}</div></div>
      </section>
    </div>

    <div class="content-scroll" id="panel-envanter" role="tabpanel" aria-labelledby="tab-envanter" hidden>
      <nav class="subtabbar" id="inv-subtabs" role="tablist" aria-label="${t('inv.subtabsAria')}">
        <button class="inv-subtab active" data-subtab="ozet" type="button" role="tab" id="inv-tab-ozet" aria-controls="inv-subpanel-ozet" aria-selected="true">${t('invTab.summary')}</button>
        <button class="inv-subtab" data-subtab="buyuyen" type="button" role="tab" id="inv-tab-buyuyen" aria-controls="inv-subpanel-buyuyen" aria-selected="false">${t('invTab.growing')}</button>
        <button class="inv-subtab" data-subtab="dosyalar" type="button" role="tab" id="inv-tab-dosyalar" aria-controls="inv-subpanel-dosyalar" aria-selected="false">${t('invTab.files')}</button>
        <button class="inv-subtab" data-subtab="klasorler" type="button" role="tab" id="inv-tab-klasorler" aria-controls="inv-subpanel-klasorler" aria-selected="false">${t('invTab.folders')}</button>
      </nav>

      <div class="subpanel" id="inv-subpanel-ozet" role="tabpanel" aria-labelledby="inv-tab-ozet" tabindex="0">
        <section>
          <div class="step-title">
            <h2>${t('inv.title')}</h2>
            <span class="note">${t('inv.note')}</span>
          </div>
          <div id="inv-remembered"><div class="result-empty">${t('inv.loading')}</div></div>
        </section>

        <section class="section-compact">
          <div class="step-title">
            <h2>${t('inv.dirsTitle')}</h2>
            <span class="note">${t('inv.dirsNote')}</span>
          </div>
          <div id="results-envanter">
            <div class="result-empty">${t('inv.emptyNoMeasure')}</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-buyuyen" role="tabpanel" aria-labelledby="inv-tab-buyuyen" tabindex="0" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>${t('inv.growingTitle')}</h2>
            <span class="note">${t('inv.growingNote')}</span>
          </div>
          <div id="results-envanter-buyuyen">
            <div class="result-empty">${t('inv.empty')}</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-dosyalar" role="tabpanel" aria-labelledby="inv-tab-dosyalar" tabindex="0" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>${t('inv.filesTitle')}</h2>
            <span class="note">${t('inv.filesNote')}</span>
          </div>
          <div id="results-envanter-dosyalar">
            <div class="result-empty">${t('inv.empty')}</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="inv-subpanel-klasorler" role="tabpanel" aria-labelledby="inv-tab-klasorler" tabindex="0" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>${t('inv.folderTitle')}</h2>
            <span class="note">${t('inv.folderNote')}</span>
          </div>
          <div id="folder-browser-card" class="folder-browser">
            <div class="folder-shortcuts" id="folder-shortcuts" aria-label="${t('folder.shortcutsAria')}"></div>
            <div class="folder-toolbar">
              <nav class="folder-crumbs" id="folder-crumbs" aria-label="${t('folder.crumbsAria')}"></nav>
              <div class="folder-tools">
                <label class="sr-only" for="folder-filter">${t('folder.searchLabel')}</label>
                <input id="folder-filter" type="search" placeholder="${t('folder.searchPlaceholder')}" autocomplete="off">
                <label class="sr-only" for="folder-sort">${t('folder.sortLabel')}</label>
                <select id="folder-sort">
                  <option value="name">${t('folder.sortName')}</option>
                  <option value="size">${t('folder.sortSize')}</option>
                </select>
                <button type="button" id="folder-up" class="btn secondary tiny">${t('folder.up')}</button>
                <button type="button" id="folder-plan" class="btn secondary tiny" disabled>${t('folder.planIdle')}</button>
                <button type="button" id="folder-open-os" class="btn secondary tiny">${t('folder.openOs')}</button>
              </div>
            </div>
            <div class="folder-meta" id="folder-meta"></div>
            <div id="folder-entries" class="folder-entries">
              <div class="result-empty">${t('folder.loading')}</div>
            </div>
          </div>
        </section>
      </div>
    </div>

    <div class="content-scroll" id="panel-tarama" role="tabpanel" aria-labelledby="tab-tarama" hidden>
      <nav class="subtabbar" id="tarama-subtabs" role="tablist" aria-label="${t('scan.subtabsAria')}">
        <button class="tarama-subtab active" data-subtab="kesif" type="button" role="tab" id="tarama-tab-kesif" aria-controls="subpanel-kesif" aria-selected="true">${t('scanTab.explore')}</button>
        <button class="tarama-subtab" data-subtab="uygulamalar" type="button" role="tab" id="tarama-tab-uygulamalar" aria-controls="subpanel-uygulamalar" aria-selected="false">${t('scanTab.apps')}</button>
      </nav>

      <div class="subpanel" id="subpanel-kesif" role="tabpanel" aria-labelledby="tarama-tab-kesif" tabindex="0">
        <section class="section-compact">
          <div class="step-title">
            <h2>${t('scanPanel.title')}</h2>
            <span class="note">${t('scanPanel.note')}</span>
          </div>
          <div id="results-tarama">
            <div class="result-empty">${t('scanPanel.empty')}</div>
          </div>
        </section>
      </div>

      <div class="subpanel" id="subpanel-uygulamalar" role="tabpanel" aria-labelledby="tarama-tab-uygulamalar" tabindex="0" hidden>
        <section class="section-compact">
          <div class="step-title">
            <h2>${t('scanPanel.appsTitle')}</h2>
            <span class="note">${t('scanPanel.appsNote')}</span>
          </div>
          <div id="packages-card"><div class="result-empty">${t('scanPanel.appsLoading')}</div></div>
        </section>
      </div>

    </div>

    <div class="content-scroll" id="panel-sistem" role="tabpanel" aria-labelledby="tab-sistem" hidden>
      <section class="section-compact">
        <div class="step-title">
          <h2>${t('scanPanel.systemTitle')}</h2>
          <span class="note">${t('scanPanel.systemNote')}</span>
        </div>
        <div id="update-card" hidden></div>
        <div id="profile-card"><div class="result-empty">${t('scanPanel.profileLoading')}</div></div>
        <div id="health-card"><div class="result-empty">${t('scanPanel.healthLoading')}</div></div>
        <div class="result-card" id="report-card">
          <div class="result-head"><h3>${t('report.title')}</h3></div>
          <div class="scan-desc">${t('report.note')}</div>
          <button id="btn-error-report" class="btn small">${t('report.button')}</button>
        </div>
        <div id="scheduled-tasks-card"><div class="result-empty">${t('scanPanel.scheduledLoading')}</div></div>
      </section>

      <section class="section-compact">
        <div class="step-title">
          <h2>${t('scanPanel.settingsTitle')}</h2>
          <span class="note">${t('scanPanel.settingsNote')}</span>
        </div>
        <div id="kesif-ayar-card"><div class="result-empty">${t('scanPanel.kesifLoading')}</div></div>
        <div id="trash-card"><div class="result-empty">${t('scanPanel.trashLoading')}</div></div>
      </section>
    </div>

    <div class="actionbar" id="actionbar">
      <div class="group" data-tab-actions="tarama" hidden>
        <button id="btn-scan" class="btn secondary">${t('act.scan')}</button>
        <button id="btn-scan-cancel" class="btn secondary" hidden>${t('act.cancel')}</button>
      </div>
      <div class="group" data-tab-actions="envanter" hidden>
        <button id="btn-inventory" class="btn secondary">${t('act.inventory')}</button>
        <button id="btn-inventory-cancel" class="btn secondary" hidden>${t('act.cancel')}</button>
      </div>
      <div class="spacer"></div>
      <span class="apply-note" id="apply-note" data-tab-actions="temizlik">${t('act.applyNoteNone')}</span>
      <div class="group" data-tab-actions="temizlik">
        <button id="btn-dryrun" class="btn secondary">${t('act.dryrun')}</button>
        <button id="btn-plan" class="btn primary">${t('act.plan')}</button>
        <button id="btn-apply" class="btn danger" disabled>${t('act.apply')}</button>
      </div>
    </div>

    </main>

    <div class="drawer" id="drawer">
      <div class="drawer-head" id="drawer-head" role="button" tabindex="0" aria-expanded="false" aria-controls="log-drawer-body">
        <span class="chev">▸</span><span>${t('drawer.title')}</span>
        <span class="meta" id="drawer-meta">${t('drawer.noOutputYet')}</span>
        <span class="spacer"></span>
        <button id="btn-copy" class="copy-btn" type="button">${t('drawer.copy')}</button>
        <button id="btn-clear" class="btn-link" type="button">${t('drawer.clear')}</button>
      </div>
      <div class="drawer-filter" id="drawer-filter">
        <input id="log-search" type="search" class="log-search" placeholder="${t('drawer.searchPh')}" aria-label="${t('drawer.searchAria')}">
        <button id="log-errors-only" type="button" class="btn-link log-errors-btn" aria-pressed="false">${t('drawer.errorsOnly')}</button>
        <span id="log-count" class="drawer-count" hidden></span>
      </div>
      <div class="drawer-body" id="log-drawer-body"><pre class="output" id="output">${t('drawer.empty')}</pre></div>
    </div>
  </div>

  <div class="modal" id="modal" hidden>
    <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="modal-title">
      <h2 id="modal-title">${t('modal.planTitle')}</h2>
      <p>${t('modal.planDesc')}</p>
      <ul class="modal-list" id="modal-list"></ul>
      <p class="modal-warning">${t('modal.planWarn')}</p>
      <div class="modal-actions">
        <button id="btn-cancel-apply" class="btn secondary">${t('modal.cancel')}</button>
        <button id="btn-confirm-apply" class="btn danger ready">${t('modal.confirmApply')}</button>
      </div>
    </div>
  </div>

  <div class="modal" id="shortcuts-modal" hidden>
    <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="shortcuts-title">
      <h2 id="shortcuts-title">${t('shortcuts.button')}</h2>
      <ul class="shortcuts-list">
        <li><kbd>1</kbd>–<kbd>4</kbd> ${t('shortcuts.tabs')}</li>
        <li><kbd>←</kbd> <kbd>→</kbd> · <kbd>Home</kbd> <kbd>End</kbd> ${t('shortcuts.arrows')}</li>
        <li><kbd>?</kbd> ${t('shortcuts.question')}</li>
        <li><kbd>Esc</kbd> ${t('shortcuts.escape')}</li>
      </ul>
      <div class="modal-actions">
        <button id="shortcuts-close" class="btn small primary" type="button">${t('shortcuts.close')}</button>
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
const logSearchEl = document.getElementById("log-search");
const logErrorsBtn = document.getElementById("log-errors-only");
const logCountEl = document.getElementById("log-count");
const drawerEl = document.getElementById("drawer");
const drawerHeadEl = document.getElementById("drawer-head");
document.querySelector('.skip-link')?.addEventListener('click', (e) => {
  e.preventDefault();
  document.getElementById('main-content')?.focus();
});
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
const trialCard = document.getElementById("trial-card");
const areaCard = document.getElementById("area-card");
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

// Language switch: persist and reload (backend state/scan restore on boot).
const localeSelectEl = document.getElementById('locale-select');
if (localeSelectEl) {
  localeSelectEl.value = getLocale();
  localeSelectEl.addEventListener('change', () => {
    saveLocale(localeSelectEl.value);
    window.location.reload();
  });
}

// Hatırlanan envanter: betiğin sakladığı son ölçümün özeti. Taze tarama
// bu kartı yeni toplamlarla günceller.
const inventoryView = createInventoryView({
  document,
  invResultsEl, invGrowEl, invFilesEl, invRememberedEl,
  fsTextEl, fsFillEl,
  refreshResultsEmpty,
  updateTabBadges,
});
const renderInventory = inventoryView.renderInventory;
const renderRemembered = inventoryView.renderRemembered;
const setFolderExclusions = inventoryView.setFolderExclusions;

let availableSteps = [];
let decisionAreaByID = {};
let availableCategories = [];
let currentPlan = null;
// Tamamlanan son uygulamanin rapor verisi (madde 8); yeni plan gelince temizlenir.
let lastCleanupReportData = null;
let excludedPaths = new Set();
let folderExclusionList = [];
let busy = false;

// Açılış hataları: yükleyiciler bölüm yer tutucularını çizmeyi sürdürür;
// boot() bitince tek özet durum hapına ve (çekmece kapalıyken) günlük
// girdisine yazılır. Günlük yazıcısı logDrawer kurulunca bağlanır;
// reporter mühürlendikten sonra tazeleme yüklemeleri özet toplamaz.
let bootLogWriter = null;
const bootReporter = createBootFailureReporter({
  showStatus,
  writeLog: (text, label, open) => {
    if (bootLogWriter) bootLogWriter(text, label, open);
    else console.error(text);
  },
  t, plural,
  translateMessage: translateKnownMessage,
});
function noteBootFailure(nameKey, err) {
  console.error(err);
  bootReporter.note(nameKey, err);
}

// Kesinti sonrası son iyi duruma dönüş önerisi (bkz. betikte onceki_durum_al):
// kart yalnızca görüntü varken çizilir; onayda Go geri yükler ve sayfa tazelenir.
function renderRestoreCard() {
  const el = document.getElementById('restore-card');
  if (!el) return;
  el.hidden = false;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head"><h3>${t('restore.title')}</h3></div>
      <div class="scan-desc">${t('restore.body')}</div>
      <div class="scan-actions">
        <button id="restore-apply" class="btn small danger" type="button">${t('restore.button')}</button>
        <button id="restore-dismiss" class="btn small" type="button">${t('restore.dismiss')}</button>
      </div>
    </div>`;
  document.getElementById('restore-dismiss').addEventListener('click', () => { el.hidden = true; });
  document.getElementById('restore-apply').addEventListener('click', async () => {
    setBusy(true);
    try {
      const restored = await RestoreStateSnapshot();
      if (restored) {
        window.location.reload();
        return;
      }
      showStatus(t('restore.missing'), 'error');
    } catch (err) {
      showStatus(t('restore.failed', {error: String(err?.message || err)}), 'error');
    } finally {
      setBusy(false);
    }
  });
}

// Load and render steps, then restore a plan left by an interrupted apply.
function loadStepsAndPendingPlan() {
  return GetAvailableSteps()
    .then((steps) => {
      availableSteps = steps || [];
      renderSteps();
      return PendingPlan();
    })
    .then((plan) => {
      if (plan && planHasWork(plan)) {
        // Geri yuklenen plan Temizlik sekmesinde: kayitli baska sekme
        // aciksa plan gorunmez kalmasin (madde 4 incelemesi).
        activateTab('temizlik');
        renderPlan(plan);
        const detail = plan.fileCount > 0 ? plural('common.files', plan.fileCount) : plural('common.dirs', plan.dirCount);
        showStatus(t('status.planRestored', {detail}), "success");
        if (plan.snapshotAvailable) renderRestoreCard();
      }
    })
    .catch((err) => {
      noteBootFailure('steps.title', err);
      if (availableSteps.length === 0) {
        // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
        stepsGrid.innerHTML = `<p class="error-text">${t('steps.loadError')}</p>`;
      }
    });
}

function loadCategories() {
  return GetCategories()
    .then((cats) => {
      availableCategories = cats || [];
      renderCategories();
    })
    .catch((err) => {
      noteBootFailure('cats.title', err);
    });
}

// Show the last stored scan at startup; no new measurement runs.
// renderScan keeps the placeholder when the stored scan has no spots.
function loadLastScan() {
  return LastKesif().then(renderScan).catch(() => { /* son tarama yoksa yer tutucu kalır */ });
}

// Deneme geçmişi kalıcı kartı: açılışta son kayıtlar, plan uygulamasından
// sonra yenilenir. Hata yer tutucuya işlenir ve açılış özetine not edilir.
let trialLoadSeq = 0;
function loadTrialHistory() {
  const seq = ++trialLoadSeq;
  // Eski istek geç biterse kartı geri sarmasın: yalnız en güncel istek yazar.
  const isCurrent = () => seq === trialLoadSeq;
  return TrialHistory()
    .then((records) => {
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      if (isCurrent()) trialCard.innerHTML = trialHistoryHTML(records, t, escapeHTML, formatBytes); // deneme geçmişi kartı (kalıcı yüzey)
    })
    .catch((err) => {
      if (!isCurrent()) return;
      noteBootFailure('trial.title', err);
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      trialCard.innerHTML = `<div class="result-empty">${escapeHTML(t('trial.loadError'))}</div>`;
    });
}

// Karar alanı dökümü: açılışta + adım aç/kapa ve plan uygulamasından
// sonra tazelenir. Kartlar adıma göre yeniden çizilir (çip durumu buradan).
let areaLoadSeq = 0;
function loadDecisionArea() {
  const seq = ++areaLoadSeq;
  // Eski istek geç biterse kartı/çipleri geri sarmasın.
  const isCurrent = () => seq === areaLoadSeq;
  return DecisionArea()
    .then((info) => {
      if (!isCurrent()) return;
      decisionAreaByID = {};
      for (const a of info?.steps || []) {
        if (a?.id) decisionAreaByID[a.id] = a;
      }
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      areaCard.innerHTML = areaSummaryHTML(info, t, escapeHTML);
      renderSteps();
    })
    .catch((err) => {
      if (!isCurrent()) return;
      noteBootFailure('area.title', err);
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      areaCard.innerHTML = `<div class="result-empty">${escapeHTML(t('area.loadError'))}</div>`;
    });
}

function loadLastInventory() {
  return LastInventory().then(renderRemembered).catch(() => { /* yer tutucu metin kalır */ });
}

// Klasör izlerinden türeyen hariç dizinler: geri alma geçmişi + elle
// işaretlenenler. Liste gelince envanter görünümü rozetleri günceller.
function loadFolderExclusions() {
  return FolderExclusions()
    .then((list) => {
      folderExclusionList = Array.isArray(list) ? list : [];
      setFolderExclusions(folderExclusionList);
    })
    .catch((err) => { noteBootFailure('inv.title', err); });
}

function isPathExcluded(p) {
  const s = String(p || '');
  return folderExclusionList.some((e) => s === e.path || s.startsWith(`${e.path}/`));
}

// Açılış yüklemeleri tek akışta: adımlar bu sırayla başlar (deterministik
// başlatma sırası), her adım kendi hatasını yer tutucu ile yutar ve biri
// düşerse diğerleri sürer; boot() tamamlama sözü Promise.allSettled ile
// izlenir. Adım içi hatalar yükleyicinin .catch'inde not edilir; adım
// dışına taşan (senkron fırlama vb.) reddler burada aynı havuza girer ve
// açılış bitince tek özet durum hapı + günlük girdisi olur. Son tarama,
// son envanter ve güncelleme denetimindeki beklenen-boş/çevrimdışı
// durumları hata sayılmaz — iç .catch'leri bilinçli sessizdir.
async function boot() {
  const steps = [
    ['steps.title', loadStepsAndPendingPlan],
    ['cats.title', loadCategories],
    ['profile.title', loadProfile],
    ['sched.title', loadScheduledTasks],
    ['kesif.title', loadKesifAyarlar],
    ['trash.title', loadTrashStatus],
    ['health.title', loadDoctorHealth],
    ['update.title', checkForUpdates],
    ['inv.title', loadLastInventory],
    ['inv.title', loadFolderExclusions],
    ['scanPanel.title', loadLastScan],
    ['trial.title', loadTrialHistory],
    ['area.title', loadDecisionArea],
  ];
  const results = await Promise.allSettled(steps.map(([, step]) => {
    try {
      return step();
    } catch (err) {
      return Promise.reject(err);
    }
  }));
  results.forEach((result, i) => {
    if (result.status === 'rejected') noteBootFailure(steps[i][0], result.reason);
  });
  bootReporter.report();
}

boot();

function isPlanStepId(id) {
  return PLAN_STEPS.includes(id);
}

// Silme semantiği etiketi (Go Semantics alanıyla aynı anahtarlar; README matrisi).
const SEMANTICS_KEYS = {
  'yeniden-indirilebilir': 'semantics.redownloadable',
  'gerçek-silme': 'semantics.realDelete',
  'komut-kaldırma': 'semantics.commandRemove',
  'kullanıcı-dosya': 'semantics.userFile',
  'asla-dokunulmaz': 'semantics.neverTouch',
};
const SEMANTICS_TITLE_KEYS = {
  'kullanıcı-dosya': 'semantics.userFileTitle',
  'asla-dokunulmaz': 'semantics.neverTouchTitle',
};

function renderSteps() {
  // Kayitli adim secimi (madde 4): anahtar yoksa varsayilan (tum etkinler).
  const storedSteps = parseStoredSteps(
    storageGet(UI_STEPS_KEY),
    availableSteps.map((s) => s.id),
  );
  const storedSet = storedSteps ? new Set(storedSteps) : null;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- tum interpolasyonlar escapeHTML'li
  stepsGrid.innerHTML = availableSteps.map(s => `
    <label class="step-card${isPlanStepId(s.id) ? ' file-step' : ''}">
      <span class="row">
        <input type="checkbox" class="step-cb" value="${escapeHTML(s.id)}"${s.disabled ? ' disabled' : (storedSet && !storedSet.has(s.id) ? '' : ' checked')}>
        <span class="step-name">${escapeHTML(s.id)}</span>
        <span class="tag ${isPlanStepId(s.id) ? 'file' : 'sys'}">${isPlanStepId(s.id) ? t('steps.tagPlan') : t('steps.tagSystem')}</span>
        ${SEMANTICS_KEYS[s.semantics] ? `<span class="tag sem"${SEMANTICS_TITLE_KEYS[s.semantics] ? ` title="${escapeHTML(t(SEMANTICS_TITLE_KEYS[s.semantics]))}"` : ''}>${t(SEMANTICS_KEYS[s.semantics])}</span>` : ''}
        ${s.disabled ? `<span class="tag off">${t('steps.off')}</span>` : ''}
      </span>
      <span class="step-desc">${escapeHTML(localizedStepLabel(s.id, s.label))}</span>
      ${lastRunChipHTML(s, t, escapeHTML, formatBytes)}
      ${s.disabled ? `<span class="step-enable-row"><button type="button" class="btn small enable-step" data-step="${escapeHTML(s.id)}">${t('steps.enable')}</button></span>` : `<span class="step-enable-row"><button type="button" class="btn small disable-step" data-step="${escapeHTML(s.id)}">${t('steps.disable')}</button></span>`}
      ${skipRecheckHintHTML(s, t, escapeHTML, formatBytes)}
      ${decisionReasonHTML(s, t, escapeHTML)}
      ${lockVerdictHTML(s, t, escapeHTML)}
      ${stepAreaChipHTML(decisionAreaByID[s.id], t, escapeHTML)}
    </label>
  `).join("");
  syncStepCards();
  syncCats();
}

function renderCategories() {
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  catsGrid.innerHTML = availableCategories.map((c) => `
    <label class="chip"><input type="checkbox" class="cat-cb" value="${escapeHTML(c.id)}"><span>${escapeHTML(localizedCategoryLabel(c.id, c.label))}</span></label>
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
  catNoteEl.textContent = hasFileStep ? t('cats.noteOn') : t('cats.noteDim');
}

function stepLabel(id) {
  const step = availableSteps.find((s) => s.id === id);
  return step ? localizedStepLabel(step.id, step.label) : id;
}

function getSelectedSteps() {
  return Array.from(document.querySelectorAll(".step-cb:checked:not(:disabled)"))
    .map((cb) => cb.value);
}

// Adim secimini kalici depoya yaz (madde 4). Adimlar henuz yuklenmediyse
// yazma: bos liste kayitli secimi silmesin.
function persistSelectedSteps() {
  if (!document.querySelectorAll('.step-cb').length) return;
  storageSet(UI_STEPS_KEY, serializeSteps(getSelectedSteps()));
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

function showBusyStatus(text = t('status.busyDefault')) {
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

// Çıkış günlüğü çekmecesi (log-drawer.mjs): tampon + süzgeç + kopyala/temizle
// orada yaşar; main yalnızca setOutput'u çağırır. Makbuz kartı onOutput ile
// beslenir, temizleme durum yazısı onCleared ile yazılır.
const logDrawer = createLogDrawer({
  document,
  outputEl, drawerEl, drawerHeadEl, drawerMetaEl,
  logSearchEl, logErrorsBtn, logCountEl,
  btnCopy, btnClear,
  clipboard: globalThis.navigator?.clipboard,
  t, plural, escapeHTML, logLabel, formatDateTime,
  showStatus,
  onOutput: (body) => syncReceiptCard(body),
  onCleared: () => {
    if (currentPlan === null) {
      showStatus(t('app.readyTitle'));
    } else {
      showStatus(t('status.pressApply'), 'success');
    }
  },
});
const setOutput = logDrawer.setOutput;
bootLogWriter = setOutput;

function planHasWork(plan) {
  return !!plan && ((plan.fileCount || 0) > 0 || (plan.dirCount || 0) > 0);
}

function syncApply() {
  const ready = !busy && currentPlan !== null && planHasWork(currentPlan);
  btnApply.disabled = !ready;
  btnApply.classList.toggle('ready', ready);
  applyNoteEl.textContent = ready ? t('act.applyNoteReady') : t('act.applyNoteNone');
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
    <div class="result-head"><h3>${t('receipt.title')}</h3><span class="when">${t('receipt.lastOp')}</span></div>
    <ul class="receipt-lines">${lines.map((l) => `<li>${escapeHTML(l)}</li>`).join('')}</ul>
  `);
}

function downloadTextFile(filename, text) {
  const blob = new Blob([text], {type: 'text/plain;charset=utf-8'});
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

// Temizlik raporu karti (madde 8): tamamlanan uygulamanin plan + makbuz
// kaydini indirilebilir/kopyalanabilir metne donusturur.
function renderCleanupReportCard(data) {
  lastCleanupReportData = data;
  const card = showCard('cleanupReportCard', `
    <div class="result-head"><h3>${t('cleanupReport.title')}</h3></div>
    <p>${escapeHTML(t('cleanupReport.cardText'))}</p>
    <div class="group">
      <button type="button" class="btn small" id="cleanup-report-download">${escapeHTML(t('cleanupReport.download'))}</button>
      <button type="button" class="btn small secondary" id="cleanup-report-copy">${escapeHTML(t('cleanupReport.copy'))}</button>
    </div>`);
  card.querySelector('#cleanup-report-download')?.addEventListener('click', downloadCleanupReport);
  card.querySelector('#cleanup-report-copy')?.addEventListener('click', copyCleanupReport);
}

async function currentCleanupReportText() {
  const version = await GetScriptVersion().catch(() => null);
  return buildCleanupReport({
    plan: lastCleanupReportData?.plan,
    output: lastCleanupReportData?.output,
    excludedPaths: lastCleanupReportData?.excludedPaths,
    version,
    generatedAt: lastCleanupReportData?.at,
    t,
    formatBytes,
  });
}

function cleanupReportFilename() {
  const d = new Date(lastCleanupReportData?.at || Date.now());
  const p = (n) => String(n).padStart(2, '0');
  return `guvenli-temizlik-raporu-${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}.txt`;
}

async function downloadCleanupReport() {
  try {
    downloadTextFile(cleanupReportFilename(), await currentCleanupReportText());
    showStatus(t('cleanupReport.saved'), 'success');
  } catch {
    showStatus(t('cleanupReport.failed'), 'error');
  }
}

async function copyCleanupReport() {
  try {
    const text = await currentCleanupReportText();
    try {
      await navigator.clipboard.writeText(text);
      showStatus(t('cleanupReport.copied'), 'success');
    } catch {
      downloadTextFile(cleanupReportFilename(), text);
      showStatus(t('cleanupReport.saved'), 'success');
    }
  } catch {
    showStatus(t('cleanupReport.failed'), 'error');
  }
}

function showCard(id, html) {
  removeCard(id);
  const card = document.createElement('div');
  card.className = 'result-card';
  card.id = id;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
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
    t.tabIndex = on ? 0 : -1;
  });
  for (const n of TAB_NAMES) {
    document.getElementById('panel-' + n).hidden = n !== name;
  }
  // The action bar follows the active tab: each tab shows only its own
  // actions; the system tab (dashboard + settings) hides the bar entirely.
  document.querySelectorAll('[data-tab-actions]').forEach((el) => {
    el.hidden = el.dataset.tabActions !== name;
  });
  const barEl = document.getElementById('actionbar');
  if (barEl) barEl.hidden = name === 'sistem';
  // Son sekmeyi hatirla (madde 4): programatik gecisler de yazilir.
  if (isTabName(name)) storageSet(UI_TAB_KEY, name);
}

// Ana sekme rozetleri: sonuç sayısını başlıkta göster (0 → düz metin).
function updateTabBadges(counts = {}) {
  const labels = {temizlik: t('tab.cleanup'), envanter: t('tab.inventory'), tarama: t('tab.scan'), sistem: t('tab.system')};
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
// Son sekme kaliciligi (madde 4): kayitli gecerli sekme varsayilanin yerine gecer.
activateTab(parseStoredTab(storageGet(UI_TAB_KEY)) ?? 'temizlik');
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
  showStatus(t('status.stepChanged'));
}

stepsGrid.addEventListener("change", (event) => {
  if (event.target.classList.contains("step-cb")) {
    syncStepCards();
    syncCats();
    persistSelectedSteps();
    invalidatePlan();
  }
});

// Kalıcı kapalı adımın "Etkinleştir" düğmesi: ATLA listesinden çıkarır ve
// kartları tazeler. Düğme <label> içinde; preventDefault, kartın
// işaretlenmesini engeller (geri alma Go tarafında kalıcıdır).
stepsGrid.addEventListener("click", async (event) => {
  const btn = event.target.classList?.contains("enable-step") ? event.target : null;
  if (!btn) return;
  event.preventDefault();
  const stepId = btn.dataset.step;
  try {
    await SetStepSkipped(stepId, false, 0);
    availableSteps = await GetAvailableSteps();
    // Seçim fotoğrafı render'dan hemen önce alınır (beklerken yapılan
    // değişiklikler korunur); yeni etkinleşen adım işaretli gelir.
    const checkedNow = new Set(
      Array.from(document.querySelectorAll(".step-cb:checked")).map((cb) => cb.value)
    );
    renderSteps();
    document.querySelectorAll(".step-cb").forEach((cb) => {
      cb.checked = cb.value === stepId || checkedNow.has(cb.value);
    });
    syncStepCards();
    syncCats();
    persistSelectedSteps();
    invalidatePlan();
    showStatus(t('steps.enabledNow', {step: stepId}), "success");
    loadDecisionArea();
  } catch (err) {
    showStatus(t('steps.enableFailed', {error: String(err?.message || err)}), "error");
  }
});
// Kalıcı kapatma düğmesi: önce gerekçe seçimi (modal); vazgeçme kapatmayı
// iptal eder. Kapatma, seçimi (checkedBefore) koruyarak kartları tazeler.
stepsGrid.addEventListener("click", async (event) => {
  const btn = event.target.classList?.contains("disable-step") ? event.target : null;
  if (!btn) return;
  event.preventDefault();
  const stepId = btn.dataset.step;
  const reason = await confirmModal.choose({
    title: t('steps.disableReasonTitle'),
    description: t('steps.disableReasonDesc', {step: stepId}),
    options: [
      {value: 1, label: t('steps.reasonNeeded')},
      {value: 2, label: t('steps.reasonLater')},
      {value: 3, label: t('steps.reasonRisky')},
      {value: 0, label: t('steps.reasonNone')},
    ],
  });
  if (reason === null) return;
  // Eski plan kapatılan adımın satırlarını içerebilir: doğrulamayı
  // işlemden ÖNCE geçersiz kıl (tazeleme başarısız olsa bile eski
  // plan uygulanamaz).
  invalidatePlan();
  try {
    await SetStepSkipped(stepId, true, reason);
    availableSteps = await GetAvailableSteps();
    // Seçim fotoğrafı render'dan hemen önce alınır; beklerken yapılan
    // seçim değişiklikleri geri alınmaz.
    const checkedNow = new Set(
      Array.from(document.querySelectorAll(".step-cb:checked")).map((cb) => cb.value)
    );
    renderSteps();
    document.querySelectorAll(".step-cb").forEach((cb) => {
      cb.checked = cb.value !== stepId && checkedNow.has(cb.value);
    });
    syncStepCards();
    syncCats();
    persistSelectedSteps();
    showStatus(t('steps.disabledNow', {step: stepId}), "success");
    loadDecisionArea();
  } catch (err) {
    showStatus(t('steps.disableFailed', {error: String(err?.message || err)}), "error");
  }
});
document.addEventListener("change", (event) => {
  if (event.target.classList && event.target.classList.contains("cat-cb")) {
    syncCats();
    invalidatePlan();
  }
});

document.getElementById("btn-select-all").onclick = () => {
  document.querySelectorAll(".step-cb:not(:disabled)").forEach((cb) => (cb.checked = true));
  syncStepCards();
  syncCats();
  persistSelectedSteps();
  invalidatePlan();
};

document.getElementById("btn-select-none").onclick = () => {
  document.querySelectorAll(".step-cb").forEach((cb) => (cb.checked = false));
  syncStepCards();
  syncCats();
  persistSelectedSteps();
  invalidatePlan();
};

// Karta bağlı alt sekmeler: ilgili bölümler (adım dosyaları, envanter
// grupları) kart içinde sekmeli açılır; dosyalar panelin içinde görünür.
initSubtabClicks(document);

// İlk açılış rehberliği: işaret yoksa üç adımlık akışı özetleyen kart
// gösterilir; "Anladım" işareti localStorage'a yazıp kartı gizler.
function renderFirstRunCard() {
  const el = document.getElementById('first-run-card');
  if (!el) return;
  let seen = null;
  seen = storageGet(FIRST_RUN_KEY);
  if (!shouldShowFirstRun(seen)) return;
  el.hidden = false;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  el.innerHTML = `
    <div class="result-card first-run-card">
      <div class="result-head"><h2>${t('firstRun.title')}</h2></div>
      <ol class="first-run-steps">
        <li>${t('firstRun.step1')}</li>
        <li>${t('firstRun.step2')}</li>
        <li>${t('firstRun.step3')}</li>
      </ol>
      <button id="first-run-dismiss" class="btn small primary">${t('firstRun.dismiss')}</button>
    </div>`;
  document.getElementById('first-run-dismiss')?.addEventListener('click', () => {
    storageSet(FIRST_RUN_KEY, '1');
    el.hidden = true;
  });
}
renderFirstRunCard();

// Baska pencerede kapatilirsa bu pencere de gizler (storage olayi);
// isaret baska pencerede kaldirilirsa bu pencere de yeniden gosterir.
window.addEventListener('storage', (e) => {
  // localStorage.clear() key=null gonderir: isaretleri yeniden oku.
  if (e.key === UI_STEPS_KEY) {
    // Pencereler arasi adim secimi senkronu (madde 4 incelemesi): baska
    // pencerenin yazdigi secim bu pencereye de uygulanir; boylece sonraki
    // kalici yazma bayat tam-kume anlik goruntusuyle ezmez. Depoya geri
    // yazilmaz (yanki yok) ve plan gecersiz kilinmaz.
    const stored = parseStoredSteps(e.newValue, availableSteps.map((s) => s.id));
    if (stored) {
      const set = new Set(stored);
      document.querySelectorAll('.step-cb').forEach((cb) => {
        cb.checked = !cb.disabled && set.has(cb.value);
      });
      syncStepCards();
      syncCats();
    }
    return;
  }
  if (e.key !== null && e.key !== FIRST_RUN_KEY) return;
  const seen = e.key === null ? storageGet(FIRST_RUN_KEY) : e.newValue;
  if (shouldShowFirstRun(seen)) {
    activateTab('temizlik'); // kart Temizlik sekmesinde; gizli panelde kalmasin
    renderFirstRunCard();
  } else {
    const el = document.getElementById('first-run-card');
    if (el) el.hidden = true;
  }
});

// Karti yeniden goster (madde 4): goruldu isaretini kaldirip temizlik
// sekmesinde karti acar; odak kapatma dugmesine tasinir.
document.getElementById('btn-first-run-show')?.addEventListener('click', () => {
  storageRemove(FIRST_RUN_KEY);
  activateTab('temizlik');
  renderFirstRunCard();
  document.getElementById('first-run-dismiss')?.focus();
});

// Klavye kisayollari (madde 9): "?" yardimi acar, 1-4 ana sekmeleri
// degistirir. Yazim alanlarindaki tuslar ve tarayici kisayollari (meta/
// ctrl/alt) el degmeden kalir; onay penceresi acikken sekme degismez.
let shortcutsReturnFocus = null;
function openShortcuts() {
  const modal = document.getElementById('shortcuts-modal');
  if (!modal || !modal.hidden) return;
  shortcutsReturnFocus = document.activeElement;
  modal.hidden = false;
  document.getElementById('shortcuts-close')?.focus();
}
function closeShortcuts() {
  const modal = document.getElementById('shortcuts-modal');
  if (!modal || modal.hidden) return;
  modal.hidden = true;
  shortcutsReturnFocus?.focus?.();
}
document.getElementById('btn-shortcuts-show')?.addEventListener('click', openShortcuts);
document.getElementById('shortcuts-close')?.addEventListener('click', closeShortcuts);
document.getElementById('shortcuts-modal')?.addEventListener('click', (e) => {
  if (e.target.id === 'shortcuts-modal') closeShortcuts();
});
function isTypingTarget(el) {
  return typeof el?.closest === 'function'
    && !!el.closest('input, textarea, select, [contenteditable]');
}
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') {
    closeShortcuts();
    return;
  }
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const shortcutsModal = document.getElementById('shortcuts-modal');
  if (shortcutsModal && !shortcutsModal.hidden) return;
  const confirmModalEl = document.getElementById('modal');
  if (confirmModalEl && !confirmModalEl.hidden) return;
  if (isTypingTarget(e.target)) return;
  if (e.key === '?') {
    e.preventDefault();
    openShortcuts();
    return;
  }
  if (/^[1-4]$/.test(e.key)) {
    const name = TAB_NAMES[Number(e.key) - 1];
    if (name) activateTab(name);
  }
});

const planView = createPlanView({
  document,
  showCard,
  syncApply,
  announcer,
  onPlanRendered: (plan) => {
    currentPlan = plan;
    lastCleanupReportData = null;
    removeCard('cleanupReportCard');
  },
  stepLabel,
});
const renderPlan = planView.renderPlan;

// The backend caps step.paths, so the rest of the step is only a count.
function renderConfirmStep(step) {
  const paths = step.paths || [];
  const remaining = step.count - paths.length;
  return `
    <li class="modal-group">
      <div class="modal-group-head">
        <span>${escapeHTML(step.id)} — ${escapeHTML(stepLabel(step.id))}</span>
        <span>${plural('common.files', step.count)} · ${formatBytes(step.bytes)}</span>
      </div>
      <input class="path-filter" data-step="${escapeHTML(step.id)}" placeholder="${t('plan.pathFilterPlaceholder')}" />
      <ul class="modal-paths" id="paths-${escapeHTML(step.id)}">
        ${paths.map((path, idx) => `<li data-path="${escapeHTML(path.toLowerCase())}"><label><input type="checkbox" class="path-cb" value="${escapeHTML(path)}" ${excludedPaths.has(path) ? '' : 'checked'}> <code>${escapeHTML(path)}</code>${(step.signals || [])[idx] ? ` <span class="path-signals">${escapeHTML(translateSignalText(step.signals[idx]))}</span>` : ''}${(step.recs || [])[idx] ? ` <span class="path-rec" title="${t('plan.recommendationTitle')}">${escapeHTML(translateRecommendation(step.recs[idx]))}</span>` : ''}</label></li>`).join("")}
        ${remaining > 0 ? `<li class="modal-more">${plural('plan.moreFilesShort', remaining)}</li>` : ""}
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
        <span>${t('plan.confirmDirsTitle')}</span>
        <span>${plural('common.dirs', currentPlan.dirCount)}</span>
      </div>
      <ul class="modal-paths">
        ${dirs.map((dir) => `<li><label><input type="checkbox" class="path-cb" value="${escapeHTML(dir)}" ${excludedPaths.has(dir) ? '' : 'checked'}> <code>${escapeHTML(dir)}</code></label></li>`).join("")}
        ${currentPlan.dirCount > dirs.length ? `<li class="modal-more">${plural('plan.moreDirs', currentPlan.dirCount - dirs.length)}</li>` : ""}
      </ul>
    </li>`;
}

function openConfirm() {
  if (currentPlan === null) {
    return;
  }
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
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
    showStatus(t('status.selectStep'), "error");
    return;
  }
  if (!selected.some(isPlanStepId)) {
    showStatus(t('status.planFileStepsOnly'), "error");
    return;
  }

  rememberRetry(() => btnPlan.click());
  setBusy(true);
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus(t('status.planPreparing'), "running");
  setOutput(t('status.waiting'), 'plan', false);

  try {
    const plan = await CreatePlanFiltered(selected, getSelectedCategories());
    setOutput(plan.output, 'plan oluşturuldu');
    if (plan.fileCount === 0) {
      showStatus(t('status.planEmpty'), "error");
    } else {
      renderPlan(plan, {focusHeading: true});
      showStatus(t('status.pressApply'), 'success');
    }
  } catch (err) {
    const msg = String(err);
    setOutput(msg, 'plan oluşturulamadı');
    showRunFailure(err, t('status.planFailed', {error: translateKnownMessage(msg)}));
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
  showStatus(t('status.applying'), "running");
  setOutput(t('status.waiting'), 'uygulama', false);

  try {
    if (excludedPaths.size > 0) {
      await ExcludePlanPaths(Array.from(excludedPaths));
    }
    const output = await ApplyPlan();
    const reportData = {plan: currentPlan, output, excludedPaths: Array.from(excludedPaths), at: new Date()};
    setOutput(output, 'uygulama');
    currentPlan = null;
    excludedPaths = new Set();
    removeCard('planCard');
    syncApply();
    showStatus(t('status.applyDone'), "success");
    renderCleanupReportCard(reportData);
    loadTrashStatus();
  } catch (err) {
    setOutput(String(err), 'uygulama');
    // Plan hata ya da kesintide korunur; aynı planla yeniden denemek zaten
    // silinmiş dosyaları atlar.
    showRunFailure(
      err,
      t('status.applyInterrupted'),
      t('status.applyBusy')
    );
  } finally {
    // Deneme kaydı kısmi başarısız koşuda da yazılmış olabilir (betik
    // satırı yazıp çıkış 1 döner); kart her sonuçta yenilenir.
    loadTrialHistory();
    loadDecisionArea();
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
    showStatus(t('status.selectStep'), "error");
    return;
  }

  rememberRetry(() => btnDryRun.click());
  setBusy(true);
  showStatus(t('status.dryRunRunning', {count: selected.length}), "running");
  setOutput(t('status.waiting'), 'dry-run', false);

  try {
    const result = await DryRunCleanup(selected);
    setOutput(result, 'dry-run');
    showStatus(t('status.dryRunDone'), "success");
  } catch (err) {
    setOutput(String(err), 'dry-run');
    showRunFailure(err, t('status.genericFailure'));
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
    const trendHtml = trend ? ` <span class="trend delta ${trend.delta > 0 ? 'up' : 'down'}" title="${t('scan.trendTitle', {count: trend.points})}"><svg class="spark" viewBox="0 0 48 14" width="48" height="14" aria-hidden="true"><polyline points="${sparklinePoints(spot.trend, 48, 14)}" fill="none" stroke="currentColor" stroke-width="1.5"/></svg> ${signedDelta(trend.delta).text} ${t('scan.trendWord')}</span>` : '';
    const forecast = growthForecastText(spot, t);
    const forecastHtml = forecast ? ` <span class="muted">${escapeHTML(forecast)}</span>` : '';
    const reason = spot.note === 'sudo'
      ? t('scan.reasonSudo')
      : spot.status === 'denied' ? t('scan.reasonDenied')
      : spot.status === 'error' ? t('scan.reasonError')
      : spot.status === 'partial' ? t('scan.reasonPartial') : '';
    const acts = [];
    if (spot.step && measured(spot)) {
      acts.push(`<button class="btn-link scan-clean-btn" data-index="${i}" data-action="clean">${t('scan.clean')}</button>`);
    }
    if (String(spot.path || '').startsWith('/')) {
      acts.push(`<button class="btn-link scan-open-btn" data-index="${i}" data-action="open">${t('scan.folder')}</button>`);
    }
    acts.push(`<button class="btn-link scan-copy-btn" data-index="${i}" data-action="copy">${t('scan.copy')}</button>`);

    const detailActs = [];
    if (spot.step && measured(spot)) {
      detailActs.push(`<button class="btn primary small scan-clean-btn" data-index="${i}" data-action="clean">${t('scan.cleanDryrun')}</button>`);
    }
    if (String(spot.path || '').startsWith('/')) {
      detailActs.push(`<button class="btn secondary small scan-open-btn" data-index="${i}" data-action="open">${t('scan.openFolder')}</button>`);
    }
    detailActs.push(`<button class="btn secondary small scan-copy-btn" data-index="${i}" data-action="copy">${t('scan.copyPath')}</button>`);

    const deltaText = delta ? `<span class="delta ${delta.kind}">${delta.text}</span>` : `<span class="muted">${t('scan.noPrev')}</span>`;
    const trendText = trend
      ? `<span class="delta ${trend.delta > 0 ? 'up' : 'down'}">${signedDelta(trend.delta).text} ${t('scan.trendOf', {count: trend.points})}</span>`
      : `<span class="muted">${t('scan.noHistory')}</span>`;
    const hint = spot.hint ? escapeHTML(localizedSpotHint(spot.hint)) : '—';
    const note = reason || (spot.note ? escapeHTML(spot.note) : '—');

    return `
    <div class="scan-row${measured(spot) ? '' : ' dim'}" data-scan-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(t('scan.detailAria', {path: spot.path}))}">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(spot.path)}">${escapeHTML(spot.path)}</span>
        <span class="scan-desc">${escapeHTML(localizedSpotLabel(spot.label))}${spot.hint ? ` · ${escapeHTML(localizedSpotHint(spot.hint))}` : ''}${reason ? ` · <span class="scan-note">${escapeHTML(reason)}</span>` : ''}</span>
      </span>
      <div class="bar-track"><i style="width:${measured(spot) ? barPercent(spot.bytes, maxBytes) : 0}%"></i></div>
      <span class="v">${spotSizeText(spot)}${delta && delta.kind !== 'flat' ? ` <span class="delta ${delta.kind}">${delta.text}</span>` : ''}${trendHtml}${forecastHtml}</span>
      <span class="scan-actions">${acts.join('')}</span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>${t('scan.fPath')}</b><div class="mono" style="word-break:break-all">${escapeHTML(spot.path)}</div></div>
          <div><b>${t('scan.fSource')}</b><div>${escapeHTML(localizedSpotLabel(spot.label))}</div></div>
          <div><b>${t('scan.fSize')}</b><div>${spotSizeText(spot)}</div></div>
          <div><b>${t('scan.fChange')}</b><div>${deltaText}</div></div>
          <div><b>${t('scan.fTrend')}</b><div>${trendText}</div></div>
          <div><b>${t('scan.fStatus')}</b><div>${escapeHTML(String(spot.status || ''))}${spot.note === 'sudo' ? ' ' + t('scan.sudoSuffix') : ''}</div></div>
          <div><b>${t('scan.fNote')}</b><div>${escapeHTML(String(note))}</div></div>
          <div><b>${t('scan.fHint')}</b><div>${hint}</div></div>
        </div>
        <div class="scan-detail-actions">${detailActs.join('')}</div>
      </div>
    </div>`;
  }).join("");
  const atNote = scan.at > 0 ? t('scan.lastScan', {date: formatDateTime(scan.at * 1000)}) : '';
  const prevNote = scan.prevAt > 0 ? t('scan.prevNote', {date: formatDate(scan.prevAt * 1000)}) : '';
  const partialWarn = scan.extraScanPartial
    ? `<div class="trend-note">${t('scan.partialWarn')}</div>` : '';

  const growBlock = growers.length > 0
    ? `<div class="trend-note"><b class="up">${t('scan.grewSince')}</b> ${growers.slice(0, 6).map((g) => {
        const name = escapeHTML(localizedSpotLabel(g.spot.label || g.spot.path));
        return `<button class="btn-link scan-jump-btn" data-index="${spots.indexOf(g.spot)}" data-action="jump"><span class="scan-grow-badge">+${formatBytes(g.delta)}</span> ${name}</button>`;
      }).join(' · ')}${growers.length > 6 ? ` <span class="muted">${t('scan.moreGrowing', {count: growers.length - 6})}</span>` : ''}<div class="muted" style="margin-top:4px">${t('scan.clickDetail')}</div></div>`
    : (scan.prevAt > 0 ? `<div class="trend-note"><span class="muted">${t('scan.noGrowth')}</span></div>` : '');

  const card = showCard('scanCard', `
    <div class="result-head">
      <h3>${t('scan.title')}</h3><span class="when">${atNote}${t('scan.whenSuffix')}${prevNote}</span>
      <div class="stat-chips">
        ${growers.length > 0 ? `<span class="stat warn">${plural('scan.growingBadge', growers.length)}</span>` : ''}
        <span class="stat">${plural('scan.locations', spots.length)}</span>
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
        showStatus(t('status.folderOpenFailed', {error: translateKnownMessage(err)}), "error");
      }
    });
  });
  card.querySelectorAll('.scan-copy-btn').forEach((btn) => {
    btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      const spot = spots[Number(btn.dataset.index)];
      try {
        await navigator.clipboard.writeText(spot.path);
        showStatus(t('status.pathCopied'), "success");
      } catch {
        showStatus(t('status.pathCopyFailed'), "error");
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
  showStatus(t('status.spotDryRunning', {step: spot.step}), "running");
  setOutput(t('status.waiting'), 'dry-run', false);
  let dryRunOk = false;
  try {
    const result = await DryRunCleanup([spot.step]);
    setOutput(result, 'dry-run');
    dryRunOk = true;
    showStatus(t('status.spotDryDone', {step: spot.step}), "success");
  } catch (err) {
    setOutput(String(err), 'dry-run');
    showRunFailure(err, t('status.spotDryFailed'));
  } finally {
    setBusy(false);
  }
  if (!dryRunOk) return;

  // Ask before doing anything destructive. The dry-run above is the preview.
  const ok = await confirmModal.confirm({
    title: t('confirm.spotTitle'),
    description: t('confirm.spotDesc', {step: spot.step}),
    warning: t('confirm.spotWarn'),
    lines: [t('confirm.spotLineLoc', {path: spot.path}), t('confirm.spotLineSize', {size: spotSizeText(spot)})],
    confirmText: t('confirm.run'),
  });
  if (!ok) {
    showStatus(t('status.cancelled'), "");
    return;
  }

  setBusy(true);
  showStatus(t('status.spotRunning', {step: spot.step}), "running");
  setOutput(t('status.waiting'), spot.step, false);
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
      refreshNote = t('status.spotRefreshFailed');
    }
    showStatus(t('status.spotDone', {step: spot.step, refreshNote}), refreshNote ? 'error' : 'success');
  } catch (err) {
    setOutput(String(err), spot.step);
    showRunFailure(err, t('status.stepFailed'));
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
        html += `<div class="pkg-group-head">${escapeHTML(members[0].app || members[0].name.split('/').pop())} <span class="dim">${plural('pkg.versions', members.length)}</span> <button type="button" class="btn-link pkg-old-plan" data-group="${gi}">${t('pkg.addOldVersions')}</button></div>`;
      }
      html += members.map((p) => pkgRow('appimage', p.name,
        p.name.split('/').pop() + (multi && !p.latest ? t('pkg.oldVersionSuffix') : ''),
        p.version && p.version !== '-' ? p.version : '', p.sizeBytes, p.name)).join('');
    }
    return html;
  };
  const sections = [];
  const add = (label, html) => { if (html) sections.push({label, html}); };
  add(`${t('pkg.localDeb')} ${(groups.local || []).length}`, aptRows(groups.local));
  add(`${t('pkg.thirdParty')} ${(groups.thirdParty || []).length}`, aptRows(groups.thirdParty));
  add(`${t('pkg.residual')} ${(groups.residual || []).length}`, aptRows(groups.residual));
  add(`Snap ${(groups.snap || []).length}`, appRows('snap', groups.snap));
  add(`Flatpak ${(groups.flatpak || []).length}`, appRows('flatpak', groups.flatpak));
  add(`AppImage ${(groups.appImage || []).length}`, imageRows(groups.appImage));
  if (sections.length === 0) {
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    packagesEl.innerHTML = `<div class="result-empty">${t('pkg.empty')}</div>`;
    return;
  }
  const total = sections.reduce((n, s) => n + (s.html.match(/pkg-check/g) || []).length, 0);
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  packagesEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('pkg.title')}</h3><span class="when">${t('pkg.when')}</span>
        <div class="stat-chips"><span class="stat">${plural('pkg.records', total)}</span></div>
      </div>
      ${sections.length > 1 ? subTabsHtml(sections, escapeHTML) : sections[0].html}
      <div class="pkg-actions">
        <button type="button" id="btn-pkg-sim" class="btn secondary small">${t('pkg.sim')}</button>
        <button type="button" id="btn-pkg-remove" class="btn danger small">${t('pkg.remove')}</button>
      </div>
      <p class="card-note">${t('pkg.note')}</p>
    </div>`;
  packagesEl.querySelectorAll('.pkg-old-plan').forEach((btn) => {
    btn.onclick = () => {
      const group = pkgImageGroups[Number(btn.dataset.group)] || [];
      const allowed = group.filter((p) => !isPathExcluded(p));
      const skipped = group.length - allowed.length;
      rememberRetry(() => addAppImagesToPlan(allowed));
      addAppImagesToPlan(allowed);
      if (skipped > 0) showStatus(t('status.pkgOldSkippedExcluded', {count: skipped}), '');
    };
  });
}

function pkgChecked(kind) {
  return [...packagesEl.querySelectorAll(`.pkg-check[data-kind="${kind}"]:checked`)].map((cb) => cb.value);
}

const pkgRemoveGuard = createArmGuard({
  getButton: () => document.getElementById('btn-pkg-remove'),
  idleLabel: () => t('pkg.remove'),
  armedLabel: () => t('pkg.arm'),
});

// Kaldırma akışı (packages-remove.mjs): apt/snap/flatpak doğrudan kaldırılır;
// seçili AppImage'lar — yalnızca onlar seçili olsa bile — silme planına gider,
// sessizce yok sayılmaz. Akışın kendisi birim testli bağımsız modüldedir.
const removeSelectedPackages = createPackagesRemover({
  checked: pkgChecked,
  removePackages: RemovePackages,
  removeApps: RemoveApps,
  addImagesToPlan: (paths) => addAppImagesToPlan(paths, t('plan.imagesEmptyMsg')),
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
    if (names.length === 0) { showStatus(t('status.pkgSimSelect'), 'error'); return; }
    rememberRetry(() => document.getElementById('btn-pkg-sim')?.click());
    setBusy(true);
    showStatus(t('status.pkgSimRunning'), 'running');
    setOutput('Bekleyin...', 'paketler', false);
    try {
      setOutput(await RemovePackages(names, true), 'paketler');
      showStatus(t('status.pkgSimDone'), 'success');
    } catch (err) {
      setOutput(String(err), 'paketler');
      showRunFailure(err, t('status.pkgSimFailed'));
    } finally { setBusy(false); }
  } else if (btn.id === 'btn-pkg-remove') {
    if (!pkgRemoveGuard.handleClick()) return;
    rememberRetry(() => document.getElementById('btn-pkg-remove')?.click());
    await removeSelectedPackages();
  }
});

async function createPlanFromPathsUi(paths, { emptyMessage, emptyPlanMessage } = {}) {
  if (busy) { showBusyStatus(); return; }
  if (!paths || paths.length === 0) {
    if (emptyMessage) showStatus(emptyMessage, 'error');
    return;
  }
  setBusy(true);
  currentPlan = null;
  removeCard('planCard');
  syncApply();
  showStatus(t('status.planPreparing'), 'running');
  try {
    const plan = await CreatePlanFromPaths(paths);
    if (!planHasWork(plan)) {
      showStatus(emptyPlanMessage || t('status.planEmptyGeneric'), 'error');
    } else {
      renderPlan(plan, {focusHeading: true});
      activateTab('temizlik');
      showStatus(t('status.pressApply'), 'success');
    }
  } catch (err) {
    setOutput(String(err), 'plan oluşturulamadı');
    showRunFailure(err, t('status.planFailed', {error: translateKnownMessage(String(err))}));
  } finally {
    setBusy(false);
  }
}

function addAppImagesToPlan(paths, emptyMsg) {
  return createPlanFromPathsUi(paths, {
    emptyMessage: emptyMsg || t('plan.imagesEmptyMsg'),
    emptyPlanMessage: t('plan.imagesNotFound'),
  });
}

const packagesLoader = createPackagesLoader({
  isBusy: () => busy,
  setBusy,
  scan: ScanPackages,
  onStart: () => showStatus(t('status.pkgScanning'), "running"),
  onSuccess: (data) => {
    renderPackages(data);
    showStatus(t('app.ready'));
  },
  onError: (err) => {
    console.error(err);
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    packagesEl.innerHTML = `<div class="result-empty">${t('pkg.scanFailed')}</div>`;
    setOutput(String(err), 'paket taraması');
    showRunFailure(err, t('status.pkgScanFailedMsg'));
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
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    profileEl.innerHTML = `<div class="result-empty">${t('profile.failed')}</div>`;
    return;
  }
  const chips = [];
  if (p.os) chips.push(`<span class="stat">🖥 <b>${escapeHTML(p.os)}</b></span>`);
  if (p.kernel) chips.push(`<span class="stat">${t('profile.kernel')} <b>${escapeHTML(p.kernel)}</b></span>`);
  if (p.cpu) chips.push(`<span class="stat">CPU <b>${escapeHTML(p.cpu)}</b>${p.cores ? plural('profile.cores', p.cores) : ''}</span>`);
  if (p.ramTotalBytes > 0) chips.push(`<span class="stat">RAM <b>${formatBytes(p.ramTotalBytes)}</b>${p.ramAvailableBytes > 0 ? t('profile.ramFree', {size: formatBytes(p.ramAvailableBytes)}) : ''}</span>`);
  if (p.hostname) chips.push(`<span class="stat mono">${escapeHTML(p.hostname)}</span>`);
  for (const w of diskWarnings(p)) {
    chips.push(`<span class="stat warn">${t('insights.diskLow', {path: escapeHTML(w.path), free: formatBytes(w.availableBytes)})}</span>`);
  }
  const diskRows = (p.disks || []).map((d) => `
    <div class="scan-row">
      <span class="scan-main"><span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span></span>
      <div class="bar-track"><i style="width:${barPercent(d.usedBytes, d.totalBytes)}%"></i></div>
      <span class="v">${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)}</span>
      <span></span>
    </div>`).join('');
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  profileEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('profile.title')}</h3><span class="when">${t('profile.when')}</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${diskRows}
    </div>`;
}

function loadProfile() {
  return SystemProfile().then(renderProfile).catch((err) => {
    noteBootFailure('profile.title', err);
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    profileEl.innerHTML = `<div class="result-empty">${t('profile.failed')}</div>`;
  });
}

// Kaldırma onayı görev başına tutulur; düğmeler yeniden çizildiğinde
// getButton canlı DOM'dan bulur. Liste tazelenirken bekleyen onaylar düşer.
const schedGuards = new Map();
function schedUninstallGuard(taskId) {
  let guard = schedGuards.get(taskId);
  if (!guard) {
    guard = createArmGuard({
      getButton: () => scheduledTasksEl.querySelector(
        `button[data-action="uninstall"][data-task-id="${taskId}"]`),
      idleLabel: () => t('sched.uninstall'),
      armedLabel: () => t('sched.confirmUninstall'),
    });
    schedGuards.set(taskId, guard);
  }
  return guard;
}

function loadScheduledTasks() {
  return ScheduledTasks().then((data) => {
    schedGuards.forEach((g) => g.disarm());
    schedGuards.clear();
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    scheduledTasksEl.innerHTML = renderScheduledTasks(data);
    document.getElementById('scheduled-task-refresh')?.addEventListener('click', loadScheduledTasks);
  }).catch((err) => {
    noteBootFailure('sched.title', err);
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    scheduledTasksEl.innerHTML = `<div class="result-empty">${t('sched.failed')}</div>`;
  });
}

// Zamanlanmış görev yönetimi: kur / etkinleştir-devre dışı / kaldır.
// Kaldırma iki tıklama ister (ikinci tıklama 4 sn içinde onay sayılır);
// işlem sürerken düğmeler kilitlidir, bitince liste tazelenir.
let scheduledBusy = false;
scheduledTasksEl.addEventListener('click', (ev) => {
  const btn = ev.target.closest('button[data-action][data-task-id]');
  if (!btn || scheduledBusy) return;
  const {action, taskId} = btn.dataset;
  if (action === 'uninstall' && !schedUninstallGuard(taskId).handleClick()) return;
  scheduledBusy = true;
  scheduledTasksEl.querySelectorAll('button[data-action]').forEach((b) => { b.disabled = true; });
  btn.textContent = t('sched.busy');
  const done = (key) => { showStatus(t(key), 'success'); announcer.announce(t(key)); };
  const fail = (err) => {
    const message = t('sched.actionFailed', {error: String(err?.message || err)});
    showStatus(message, 'error');
    announcer.announce(message, true);
  };
  const finish = () => { scheduledBusy = false; loadScheduledTasks(); };
  if (action === 'install') {
    InstallScheduledTask(taskId).then(() => done('sched.doneInstalled')).catch(fail).finally(finish);
  } else if (action === 'uninstall') {
    UninstallScheduledTask(taskId).then(() => done('sched.doneUninstalled')).catch(fail).finally(finish);
  } else if (action === 'toggle') {
    const enable = btn.dataset.enabled !== 'true';
    SetScheduledTaskEnabled(taskId, enable)
      .then(() => done(enable ? 'sched.doneEnabled' : 'sched.doneDisabled'))
      .catch(fail).finally(finish);
  }
});

// Keşif büyüme uyarı eşikleri: zamanlanan keşfin büyüme karşılaştırmasında
// kullandığı KESIF_ALERT_BYTES/PCT değerleri; yapılandırma dosyasına yazılır
// (ortam değişkeni tanımlıysa o baskın gelir ve burada işaretlenir).
function renderKesifAyarlar(a) {
  if (!a) {
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    kesifAyarEl.innerHTML = `<div class="result-empty">${t('kesif.failed')}</div>`;
    return;
  }
  const gib = a.alertBytes / 1073741824;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  kesifAyarEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('kesif.title')}</h3><span class="when">${t('kesif.when')}</span>
      </div>
      <div class="ayar-grid">
        <label>${t('kesif.gibLabel')} <input id="kesif-alert-gib" type="number" min="0" step="0.25" value="${gib}"></label>
        <label>${t('kesif.pctLabel')} <input id="kesif-alert-pct" type="number" min="0" max="100" step="1" value="${a.alertPct}"></label>
        <button id="kesif-ayar-kaydet" class="btn">${t('kesif.save')}</button>
      </div>
      ${a.envOverride
        ? `<div class="scan-note">${t('kesif.envNote')}</div>`
        : `<div class="scan-desc">${t('kesif.configPath')} <span class="mono">${escapeHTML(a.configPath)}</span></div>`}
      <div id="kesif-ayar-durum" class="scan-desc" role="status"></div>
    </div>`;
  document.getElementById('kesif-ayar-kaydet').addEventListener('click', saveKesifAyarlar);
}

function loadKesifAyarlar() {
  return KesifAyarlari().then(renderKesifAyarlar).catch((err) => {
    noteBootFailure('kesif.title', err);
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    kesifAyarEl.innerHTML = `<div class="result-empty">${t('kesif.failed')}</div>`;
  });
}

function saveKesifAyarlar() {
  const gib = parseFloat(document.getElementById('kesif-alert-gib').value);
  const pct = parseInt(document.getElementById('kesif-alert-pct').value, 10);
  const durum = document.getElementById('kesif-ayar-durum');
  if (!Number.isFinite(gib) || gib < 0 || !Number.isInteger(pct) || pct < 0 || pct > 100) {
    durum.textContent = t('kesif.invalid');
    return;
  }
  KesifAyarlariKaydet(Math.round(gib * 1073741824), pct).then(() => {
    durum.textContent = t('kesif.saved');
    loadKesifAyarlar();
  }).catch((e) => { durum.textContent = t('kesif.saveFailed', {error: translateKnownMessage(e)}); });
}

// Çöp kutusu görünürlüğü: --cop-kutusu-durum özeti; boşaltma çift tıklama
// onaylı tek eylem (paket kaldırma deseni), makbuz çıktı kartına işlenir.
const trashEmptyGuard = createArmGuard({
  getButton: () => document.getElementById('trash-empty-btn'),
  idleLabel: (btn) => btn?.dataset.idleLabel || t('trash.emptyNow'),
  armedLabel: () => t('trash.arm'),
});

function renderTrashStatus(st) {
  const el = document.getElementById('trash-card');
  if (!el) return;
  if (!st) {
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    el.innerHTML = `<div class="result-empty">${t('trash.failed')}</div>`;
    return;
  }
  const oldest = st.oldestName
    ? `<span class="mono">${escapeHTML(st.oldestName)}</span> ${plural('trash.oldestAgo', st.oldestAgeDays, {days: st.oldestAgeDays, date: escapeHTML(st.oldestDate)})}`
    : t('trash.none');
  const reclaim = st.sessions > 0
    ? `<div class="scan-desc"><strong>${t('trash.reclaimLabel')}</strong> ${escapeHTML(st.totalText)} <span class="muted">${t('trash.reclaimNote')}</span></div>`
    : `<div class="scan-desc muted">${t('trash.emptyBox')}</div>`;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('trash.title')}</h3><span class="when">${t('trash.when')}</span>
      </div>
      <div class="scan-desc"><strong>${t('trash.kept')}</strong> ${escapeHTML(st.totalText)} <span class="muted">${t('trash.bytesSuffix', {n: formatInt(st.totalBytes)})}</span></div>
      <div class="scan-desc"><strong>${t('trash.sessions')}</strong> ${st.sessions}</div>
      <div class="scan-desc"><strong>${t('trash.oldest')}</strong> ${oldest}</div>
      <div class="scan-desc">${plural('trash.retentionLine', st.retentionDays, {retention: st.retentionDays, maxBytes: escapeHTML(st.maxBytesText), maxSessions: escapeHTML(st.maxSessionsText)})}</div>
      <div class="scan-desc">${escapeHTML(st.nextPrune || '')}</div>
      ${reclaim}
      <button id="trash-empty-btn" class="btn" ${st.sessions > 0 ? '' : 'disabled'}>${st.sessions > 0 ? t('trash.emptyBtn', {size: escapeHTML(st.totalText)}) : t('trash.alreadyEmpty')}</button>
    </div>`;
  const tbtn = document.getElementById('trash-empty-btn');
  if (tbtn) {
    tbtn.dataset.idleLabel = tbtn.textContent;
    tbtn.addEventListener('click', emptyTrashNow);
  }
}

function loadTrashStatus() {
  return TrashStatus().then(renderTrashStatus).catch((err) => {
    noteBootFailure('trash.title', err);
    const el = document.getElementById('trash-card');
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    if (el) el.innerHTML = `<div class="result-empty">${t('trash.failed')}</div>`;
  });
}

async function emptyTrashNow() {
  const btn = document.getElementById('trash-empty-btn');
  if (!btn || btn.disabled) return;
  if (!trashEmptyGuard.handleClick()) return;
  setBusy(true);
  showStatus(t('status.trashEmptying'), 'running');
  setOutput('Bekleyin...', 'temizlik', false);
  try {
    setOutput(await EmptyTrash(), 'temizlik');
    showStatus(t('status.trashEmptied'), 'success');
  } catch (err) {
    setOutput(String(err), 'temizlik');
    showRunFailure(err, t('status.trashEmptyFailed'));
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
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    el.innerHTML = `<div class="result-empty">${t('health.failed')}</div>`;
    announcer.announce(t('health.failed'), true);
    return;
  }
  const budget = findings.find((f) => f.text.startsWith('Durum bütçesi:'));
  const warns = findings.filter((f) => f.level === 'UYARI' && f !== budget);
  const infos = findings.filter((f) => f.level === 'BILGI');
  const oks = findings.filter((f) => f.level === 'OK' && f !== budget);
  const row = (f) => `<div class="scan-desc"><span class="tag ${f.level === 'UYARI' ? 'file' : 'sys'}">${escapeHTML(doctorLevel(f.level))}</span> ${escapeHTML(f.text)}</div>`;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('health.title')}</h3><span class="when">${t('health.when')}</span>
        <button id="doctor-refresh" class="btn small">${t('sched.refresh')}</button>
      </div>
      <div class="scan-desc">${oks.length} ${t('health.okWord')} · ${plural('health.warnWord', warns.length)} · ${infos.length} ${t('health.infoWord')}</div>
      ${budget ? `<div class="scan-desc"><span class="tag ${budget.level === 'UYARI' ? 'file' : 'sys'}">${t('health.tagState')}</span> ${escapeHTML(budget.text)}</div>` : ''}
      ${warns.map(row).join('')}
      ${infos.map(row).join('')}
    </div>`;
  document.getElementById('doctor-refresh')?.addEventListener('click', loadDoctorHealth);
  announcer.announce(
    `${t('health.donePrefix')}: ${oks.length} ${t('health.okWord')}, ${plural('health.warnWord', warns.length)}, ${infos.length} ${t('health.infoWord')}.`,
    warns.length > 0);
}

// --- Akıllı farkındalık: güncelleme bildirimi + tek tık teknik rapor ---
function renderUpdateCard(current, latest) {
  const el = document.getElementById('update-card');
  if (!el) return;
  el.hidden = false;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  el.innerHTML = `
    <div class="result-card">
      <div class="result-head"><h3>${t('update.title')}</h3></div>
      <div class="scan-desc">${t('update.body', {current: escapeHTML(current), latest: escapeHTML(latest)})}</div>
      <button id="update-open" class="btn small primary">${t('update.open')}</button>
      <button id="update-dismiss" class="btn small">${t('update.dismiss')}</button>
    </div>`;
  document.getElementById('update-open')?.addEventListener('click', () => {
    BrowserOpenURL('https://github.com/sevinsaygi3080-tech/guvenli-temizlik/releases/tag/v' + latest);
  });
  document.getElementById('update-dismiss')?.addEventListener('click', () => {
    storageSet(UPDATE_DISMISSED_KEY, latest);
    el.hidden = true;
  });
}

async function checkForUpdates() {
  try {
    const current = await GetScriptVersion();
    if (!current) return;
    let cache = null;
    try { cache = JSON.parse(storageGet(UPDATE_CACHE_KEY) || 'null'); } catch { cache = null; }
    let dismissed = null;
    dismissed = storageGet(UPDATE_DISMISSED_KEY);
    if (updateCardVisible({current, latest: cache?.latest, dismissed})) {
      renderUpdateCard(current, cache.latest);
    }
    if (!shouldCheckNow(cache, Date.now())) return;
    const res = await fetch(LATEST_RELEASE_URL, {headers: {Accept: 'application/vnd.github+json'}});
    if (!res.ok) return;
    const data = await res.json();
    const latest = String(data.tag_name || '').replace(/^v/, '');
    if (!latest) return;
    storageSet(UPDATE_CACHE_KEY, JSON.stringify({at: Date.now(), latest}));
    if (updateCardVisible({current, latest, dismissed})) renderUpdateCard(current, latest);
  } catch { /* güncelleme denetimi sessizdir; açılış akışını asla bozma */ }
}

async function copyErrorReport() {
  const btn = document.getElementById('btn-error-report');
  if (btn) btn.disabled = true;
  try {
    const settle = (p) => Promise.resolve(p).catch(() => null);
    const [version, profile, findings] = await Promise.all([
      settle(GetScriptVersion()), settle(SystemProfile()), settle(DoctorHealth()),
    ]);
    const text = buildErrorReport({
      version, profile, findings,
      journalText: currentPlan?.journalText || '',
      generatedAt: new Date(),
    });
    try {
      await navigator.clipboard.writeText(text);
      showStatus(t('report.copied'), 'success');
    } catch {
      downloadTextFile('guvenli-temizlik-teknik-rapor.txt', text);
      showStatus(t('report.saved'), 'success');
    }
  } catch {
    showStatus(t('report.failed'), 'error');
  } finally {
    if (btn) btn.disabled = false;
  }
}
document.getElementById('btn-error-report')?.addEventListener('click', copyErrorReport);

function loadDoctorHealth() {
  const el = document.getElementById('health-card');
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  if (el) el.innerHTML = `<div class="result-empty">${t('health.running')}</div>`;
  return DoctorHealth().then(renderDoctorHealth).catch((err) => {
    noteBootFailure('health.title', err);
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    if (el) el.innerHTML = `<div class="result-empty">${t('health.failed')}</div>`;
    announcer.announce(t('health.failed'), true);
  });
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
    showStatus(t('status.scanRunning', {sec, detail}), "running");
  };
  tick();
  const scanTimer = setInterval(tick, 1000);
  setOutput(t('status.waiting'), 'sistem taraması', false);

  try {
    const scan = await ScanBloat();
    const elapsed = Math.max(0, Math.floor((Date.now() - started) / 1000));
    setOutput(scan.output, 'sistem taraması');
    renderScan(scan);
    // Tarama sonrası adım kartları tazelenir: son koşum çipi ve M1/M5
    // ipuçları yeni tarama geçmişiyle hesaplanır. Kullanıcı seçimi
    // korunur; tazeleme başarısızsa tarama sonucu yine de gösterilir.
    try {
      availableSteps = await GetAvailableSteps();
      // Secim fotografi await SONRASI alinir: istek sirasinda yapilan
      // degisiklikler (change dinleyicisi depoya da yazdi) korunur.
      const checkedBefore = new Set(
        Array.from(document.querySelectorAll(".step-cb:checked")).map((cb) => cb.value)
      );
      renderSteps();
      document.querySelectorAll(".step-cb").forEach((cb) => {
        cb.checked = checkedBefore.has(cb.value);
      });
      syncStepCards();
      syncCats();
      persistSelectedSteps();
    } catch (refreshErr) {
      console.error(refreshErr);
    }
    updateTabBadges({tarama: scan.spots?.length || 0});
    showStatus(
      t('status.scanDone', {sec: elapsed, count: scan.spots.length, bytes: formatBytes(scan.totalBytes)}),
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'sistem taraması');
    if (String(err).includes('iptal edildi')) {
      showStatus(t('status.scanCancelled'), "");
    } else {
      showRunFailure(err, t('status.scanFailed'));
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
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  folderCrumbsEl.innerHTML = breadcrumbParts(relPath).map((p, i, arr) => {
    const sep = i > 0 ? '<span class="crumb-sep" aria-hidden="true">/</span>' : '';
    const last = i === arr.length - 1;
    return `${sep}<button type="button" class="crumb${last ? ' current' : ''}" data-path="${escapeHTML(p.path)}"${last ? ' aria-current="page" disabled' : ''}>${escapeHTML(p.label)}</button>`;
  }).join('');
}

function renderFolderShortcuts() {
  const active = folderState.path;
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  folderShortcutsEl.innerHTML = (folderState.shortcuts || []).map((s) => `
    <button type="button" class="folder-chip${active === s.path ? ' active' : ''}" data-path="${escapeHTML(s.path)}" title="${escapeHTML(s.path)}">${escapeHTML(s.label)}</button>
  `).join('');
}

function renderFolderEntries() {
  const info = folderState.info;
  const q = folderState.query;
  const visible = sortBrowseEntries(filterBrowseEntries(info?.entries, q), folderState.sort);
  const sum = browseSummary(info);
  const bits = [plural('folder.metaDirs', sum.dirs), plural('common.files', sum.files)];
  if (q) bits.push(t('folder.filterNote', {q: escapeHTML(q), n: visible.length}));
  if (sum.truncated) bits.push(`<span class="warn">${t('folder.truncatedNote')}</span>`);
  if (sum.warnings) bits.push(`<span class="warn">${plural('folder.warningsNote', sum.warnings)}</span>`);
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  folderMetaEl.innerHTML = bits.join(' · ');

  const selected = folderState.selected;
  const rows = visible.map((entry) => {
    const size = entry.sizeComplete
      ? formatBytes(entry.sizeBytes)
      : `≥ ${formatBytes(entry.sizeBytes)}`;
    const type = entry.isSymlink ? t('folder.typeSymlink') : entry.isDir ? t('folder.typeDir') : t('folder.typeFile');
    const open = entry.isDir && !entry.isSymlink
      ? `<button type="button" class="btn secondary tiny folder-go" data-path="${escapeHTML(entry.path)}">${t('folder.open')}</button>`
      : '';
    const sys = `<button type="button" class="btn secondary tiny folder-sys" data-path="${escapeHTML(entry.path)}" title="${t('folder.openSystemTitle')}">↗</button>`;
    const pick = entry.isSymlink
      ? '<span class="folder-pick-gap" aria-hidden="true"></span>'
      : `<input type="checkbox" class="folder-pick" data-path="${escapeHTML(entry.path)}" aria-label="${escapeHTML(t('folder.pickAria', {name: entry.name}))}" ${selected.has(entry.path) ? 'checked' : ''}>`;
    return `
      <div class="inv-browser-entry folder-row" data-name="${escapeHTML(entry.name)}">
        ${pick}
        <span class="folder-name">${entry.isDir ? '📁' : '📄'} ${escapeHTML(entry.name)}</span>
        <span class="folder-type">${type}</span>
        <span class="folder-size">${size}</span>
        <span class="folder-acts">${open}${sys}</span>
      </div>`;
  }).join('');

  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  folderEntriesEl.innerHTML = rows ||
    `<div class="result-empty">${q ? t('folder.emptyFiltered') : t('folder.emptyDir')}</div>`;
  syncFolderPlanButton();
}

function syncFolderPlanButton() {
  if (!folderPlanBtn) return;
  const n = folderState.selected.size;
  folderPlanBtn.disabled = busy || n === 0;
  folderPlanBtn.textContent = n > 0 ? plural('folder.planSelectedCount', n) : t('folder.planIdle');
}

async function loadFolderBrowser(relPath) {
  const path = relPath || '.';
  folderState.path = path;
  folderState.selected = new Set();
  syncFolderPlanButton();
  renderFolderCrumbs(path);
  renderFolderShortcuts();
  // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
  folderEntriesEl.innerHTML = `<div class="result-empty">${t('folder.loadingShort')}</div>`;
  try {
    folderState.info = await BrowseInventoryDirectory(path);
    renderFolderEntries();
    folderOpenOsBtn.disabled = false;
  } catch (err) {
    folderState.info = null;
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    folderEntriesEl.innerHTML = `<div class="inv-browser-warning">${escapeHTML(translateKnownMessage(String(err)))}</div>`;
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
      showStatus(t('status.folderOpened'), 'success');
    } catch (err) {
      showStatus(t('status.openFailedShort', {error: translateKnownMessage(err)}), 'error');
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
  const paths = [...folderState.selected];
  rememberRetry(() => document.getElementById('folder-plan')?.click());
  await createPlanFromPathsUi(paths, {
    emptyPlanMessage: t('plan.emptyFromFolder'),
  });
  syncFolderPlanButton();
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
    showStatus(t('status.folderOpenOsOk'), 'success');
  } catch (err) {
    showStatus(t('status.folderOpenFailed', {error: translateKnownMessage(err)}), 'error');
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
  const excludeBtn = e.target.closest('.inv-exclude-btn');
  if (excludeBtn) {
    e.stopPropagation();
    const path = excludeBtn.dataset.path || '';
    const excluded = excludeBtn.dataset.excluded === 'true';
    const wasBusy = busy;
    if (!wasBusy) setBusy(true);
    try {
      await MarkFolderExcluded(path, !excluded);
      await loadFolderExclusions();
      showStatus(t(excluded ? 'status.folderUnexcluded' : 'status.folderExcluded'), 'success');
    } catch (err) {
      showStatus(t('status.folderExcludeFailed', {error: translateKnownMessage(err)}), 'error');
    } finally {
      if (!wasBusy) setBusy(false);
    }
    return;
  }
  const openBtn = e.target.closest('.inv-open-btn');
  if (openBtn) {
    e.stopPropagation();
    try { await OpenFolder(openBtn.dataset.path); } catch (err) { showStatus(t('status.folderOpenFailed', {error: translateKnownMessage(err)}), "error"); }
    return;
  }
  const copyBtn = e.target.closest('.inv-copy-btn');
  if (copyBtn) {
    e.stopPropagation();
    const text = copyBtn.dataset.path || '';
    try { await navigator.clipboard.writeText(text); showStatus(t('status.pathCopied'), 'success'); }
    catch { showStatus(t('status.pathCopyFailed'), 'error'); }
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
  btn.textContent = n > 0 ? plural('inv.planGrowersSelected', n) : t('inv.planGrowers');
});

document.addEventListener('click', async (e) => {
  if (e.target.id !== 'btn-inv-plan') return;
  const paths = [...document.querySelectorAll('.inv-grow-check:checked')].map((cb) => cb.value);
  rememberRetry(() => document.getElementById('btn-inv-plan')?.click());
  await createPlanFromPathsUi(paths, {
    emptyPlanMessage: t('plan.growersNotFound'),
  });
});

btnInventory.onclick = async () => {
  activateTab('envanter');
  rememberRetry(() => btnInventory.click());
  setBusy(true);
  btnInventoryCancel.hidden = false;
  const started = Date.now();
  const tick = () => {
    const sec = Math.max(0, Math.floor((Date.now() - started) / 1000));
    showStatus(t('status.invRunning', {sec}), "running");
  };
  tick();
  const invTimer = setInterval(tick, 1000);
  setOutput(t('status.waiting'), 'envanter', false);
  try {
    const inv = await ScanInventory();
    await loadFolderExclusions();
    const elapsed = Math.max(0, Math.floor((Date.now() - started) / 1000));
    setOutput(inv.output, 'envanter');
    renderInventory(inv);
    renderRemembered(rememberedFromInfo(inv));
    showStatus(
      t('status.invDone', {sec: elapsed, count: inv.trackedFiles || 0, bytes: formatBytes(inv.totalDiskBytes), partialNote: inv.complete ? '' : t('status.invPartialNote')}),
      "success"
    );
  } catch (err) {
    setOutput(String(err), 'envanter');
    if (String(err).includes('iptal edildi')) {
      showStatus(t('status.invCancelled'), "");
    } else {
      showRunFailure(err, t('status.invFailed'));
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

