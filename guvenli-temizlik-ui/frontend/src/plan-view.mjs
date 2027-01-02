// Plan result card: per-step byte bars, the file listing (with signal and
// recommendation annotations), lifecycle/diff chips and the path filter.
// Rendering only — the plan object comes from the backend and the caller
// owns applying/discarding it. Mounted once from main.js.

import {t, plural, translateSignalText, translateRecommendation} from './i18n.mjs';
import {barPercent, escapeHTML, formatBytes} from './scan-format.mjs';
import {filterEntries, normalizeQuery} from './plan-filter.mjs';
import {subTabsHtml} from './tabs.mjs';

function planSummaryText(plan) {
  let text = t('plan.summaryText', {files: plan.fileCount, bytes: formatBytes(plan.totalBytes)});
  if (plan.dirCount > 0) text += ' ' + plural('plan.summaryDirs', plan.dirCount);
  if (plan.missing > 0) text += ' ' + plural('plan.summaryMissing', plan.missing);
  if (plan.diffPrevCreated) {
    text += ' ' + t('plan.summaryDiff', {added: plan.diffAdded, removed: plan.diffRemoved, changed: plan.diffChanged});
  }
  return text;
}

export function createPlanView({
  document,
  showCard, syncApply, announcer, onPlanRendered,
  stepLabel,
}) {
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
      const keep = new Set(
        filterEntries(
          rows.map((r) => ({
            path: r.dataset.path,
            signals: r.dataset.signals || '',
            rec: r.dataset.rec || '',
          })),
          query
        ).map((e) => e.index)
      );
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
      if (countEl) countEl.textContent = filtering ? plural('plan.showingPaths', keep.size) : '';
    };
    input.addEventListener('input', apply);
  }

  function renderPlan(plan, options = {}) {
    onPlanRendered?.(plan);
    const steps = plan.steps || [];
    const maxBytes = Math.max(1, ...steps.map((s) => s.bytes || 0));
    const rows = steps.map((step) => `
    <div class="bar-row plan-row">
      <span class="p" title="${escapeHTML(stepLabel(step.id))}">${escapeHTML(step.id)}</span>
      <div class="bar-track"><i style="width:${barPercent(step.bytes, maxBytes)}%"></i></div>
      <span class="v">${plural('common.files', step.count)}</span>
      <span class="v">${formatBytes(step.bytes)}</span>
    </div>
  `).join("");
    const stepSections = steps.map((s) => {
      const paths = s.paths || [];
      const shown = paths.slice(0, 15);
      const more = s.count > shown.length
        ? `<div class="more-note plan-more-note">${plural('plan.moreFiles', s.count - shown.length)}</div>` : '';
      const list = shown.length > 0
        ? shown.map((p, idx) => {
            const sig = (s.signals || [])[idx] || '';
            const rec = (s.recs || [])[idx] || '';
            return `<div class="file-row" data-step="${escapeHTML(s.id)}" data-path="${escapeHTML(p)}" data-signals="${escapeHTML(sig)}" data-rec="${escapeHTML(rec)}"><span class="p" title="${escapeHTML(p)}">${escapeHTML(p)}</span>${sig ? ` <span class="path-signals">${escapeHTML(translateSignalText(sig))}</span>` : ''}${rec ? ` <span class="path-rec" title="${t('plan.recommendationTitle')}">${escapeHTML(translateRecommendation(rec))}</span>` : ''}</div>`;
          }).join('') + more
        : `<div class="more-note plan-more-note">${t('plan.pathsLimited')}</div>`;
      return {label: `${s.id} · ${plural('common.files', s.count)}`, html: list};
    });
    const planFiles = stepSections.length > 1 ? subTabsHtml(stepSections, escapeHTML) : (stepSections[0]?.html || '');
    const shownCount = steps.reduce((n, s) => n + Math.min(s.count || 0, (s.paths || []).length), 0);
    const planFilter = shownCount > 0
      ? `<div class="plan-filter-row"><input id="plan-filter" type="search" placeholder="${t('plan.filterPlaceholder')}" aria-label="${t('plan.filterAria')}" autocomplete="off" spellcheck="false"><span id="plan-filter-count" class="more-note" role="status"></span></div>`
      : '';
    const diffChip = plan.diffPrevCreated
      ? `<span class="stat">${t('plan.diffChip', {added: plan.diffAdded, removed: plan.diffRemoved, changed: plan.diffChanged})}</span>` : '';
    const missingChip = plan.missing > 0
      ? `<span class="stat warn">${plural('plan.missingChip', plan.missing)}</span>` : '';
    const dirChip = plan.dirCount > 0
      ? `<span class="stat">${plural('plan.dirChip', plan.dirCount)}</span>` : '';
    const lifecycleChip = plan.status
      ? `<span class="stat">${t('plan.lifecycle', {status: escapeHTML(plan.status), runs: plan.runs, lastRun: escapeHTML(plan.lastRun || '?'), deleted: plan.deleted, stale: plan.stale, skipped: plan.skipped})}${plan.failed ? t('plan.lifecycleFailed', {failed: plan.failed}) : ''}</span>` : '';
    const journal = (plan.journalText && (plan.journalStatus === 'suruyor' || plan.status === 'yarim' || plan.journalStatus === 'yarim'))
      ? `<details class="receipt-details" open><summary>${t('plan.journalSummary')}</summary><pre class="mono out">${escapeHTML(plan.journalText)}</pre></details>`
      : '';
    showCard('planCard', `
    <div class="result-head">
      <h3 id="plan-heading" class="plan-heading" tabindex="-1">${t('plan.readyTitle')}</h3><span class="when">${t('plan.readyWhen')}</span>
      <div class="stat-chips">
        <span class="stat">${plural('common.files', plan.fileCount)}</span>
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
    <p class="card-note">${t('plan.cardNote')}</p>
  `);
    wirePlanFilter();
    announcer.announce(planSummaryText(plan));
    syncApply();
    // Kullanici istegiyle olusan planda odak karta tasinir (madde 9);
    // acilis geri-yuklemesinde odak calinmaz (varsayilan false).
    if (options.focusHeading) {
      document.getElementById('plan-heading')?.focus();
    }
  }

  return {renderPlan};
}
