// Inventory views: the remembered (last stored) measurement card, the
// fresh-scan panels (directories, growers, large/deleted-but-open files) and
// the top-bar filesystem mini-meter. Rendering only — measurements come from
// the backend inventory object. Mounted once from main.js.

import {t, plural, formatDate, formatDateShort, formatDateTime, inventoryLabel} from './i18n.mjs';
import {barPercent, escapeHTML, formatBytes, labelClass, signedDelta, sparklinePoints} from './scan-format.mjs';
import {INV_SUBTABS, subtabLabel} from './tabs.mjs';

function parentDir(p) {
  const s = String(p || '');
  const i = s.lastIndexOf('/');
  return i > 0 ? s.slice(0, i) : '/';
}

// Shape a fresh inventory result into the remembered-record form (the
// "last measurement" card after a scan that just ran).
export function rememberedFromInfo(inv) {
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

export function createInventoryView({
  document,
  invResultsEl, invGrowEl, invFilesEl, invRememberedEl,
  fsTextEl, fsFillEl,
  refreshResultsEmpty, updateTabBadges,
}) {
  // Klasör izlerinden türeyen hariç dizinler (geri alma geçmişi + elle
  // işaretlenenler). Liste Go tarafında türetilir; görünüm yalnızca çizer
  // ve işaretlemeyi main.js üzerinden geri ister.
  let folderExclusions = [];
  let lastInventory = null;

  const isExcludedPath = (p) => {
    const s = String(p || '');
    return folderExclusions.some((e) => s === e.path || s.startsWith(`${e.path}/`));
  };
  const isExcludedDir = (p) => folderExclusions.some((e) => e.path === p);
  const excludedBadgeHTML = (p) =>
    isExcludedPath(p) ? `<span class="excluded-badge">${t('inv.excludedBadge')}</span>` : '';
  const excludeButtonHTML = (p) =>
    `<button type="button" class="btn secondary tiny inv-exclude-btn" data-path="${escapeHTML(p)}" data-excluded="${isExcludedDir(p)}">${isExcludedDir(p) ? t('inv.unexclude') : t('inv.exclude')}</button>`;

  function excludedBlockHTML() {
    if (folderExclusions.length === 0) return '';
    const exRows = folderExclusions.map((e) => `
    <div class="scan-row excluded-row">
      <span class="scan-main">
        <span class="p mono" title="${escapeHTML(e.path)}">${escapeHTML(e.path)}</span>
        <span class="scan-desc">${e.source === 'kullanici' ? t('inv.exclSourceUser') : t('inv.exclSourceRestore')}${e.when ? ` \u00b7 ${escapeHTML(e.when)}` : ''}</span>
      </span>
      <div class="bar-track"></div>
      <span class="v"></span>
      <span class="scan-actions">${excludeButtonHTML(e.path)}</span>
    </div>`).join('');
    return `
      <div class="mini-title" style="margin-top:10px">${t('inv.excludedTitle')} <span class="mini-note">${plural('inv.excludedCount', folderExclusions.length)}</span></div>
      ${exRows}
      <div class="more-note">${t('inv.excludedNote')}</div>`;
  }

  // The home filesystem meter in the top bar follows the latest inventory.
  function updateFsMini(fs) {
    if (!fs || !fs.totalBytes) return;
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    fsTextEl.innerHTML = t('fs.text', {total: formatBytes(fs.totalBytes), free: formatBytes(fs.availableBytes)});
    const usedPct = barPercent(fs.usedBytes, fs.totalBytes);
    fsFillEl.style.width = `${usedPct}%`;
    const freeRatio = fs.availableBytes / fs.totalBytes;
    fsFillEl.style.background = freeRatio <= 0.1 ? '#ef4444' : freeRatio <= 0.25 ? '#f59e0b' : '#22c55e';
  }

  function renderRemembered(rem) {
    if (!rem || !rem.hasPrevious) {
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invRememberedEl.innerHTML = `<div class="result-empty">${t('rem.empty')}</div>`;
      return;
    }
    const when = rem.createdEpoch > 0 ? formatDateTime(rem.createdEpoch * 1000) : '—';
    const chips = [
      `<span class="stat">${plural('rem.files', rem.trackedFiles || 0)}</span>`,
      `<span class="stat">${t('rem.onDisk', {size: formatBytes(rem.totalDiskBytes)})}</span>`,
    ];
    if (rem.filesystem && rem.filesystem.availableBytes) {
      chips.push(`<span class="stat">${t('rem.freeSpace', {size: formatBytes(rem.filesystem.availableBytes)})}</span>`);
    }
    if (rem.hasEarlierRecord) {
      const d = signedDelta((rem.totalDiskBytes || 0) - (rem.prevTotalDiskBytes || 0));
      const prevWhen = rem.prevCreatedEpoch > 0 ? formatDate(rem.prevCreatedEpoch * 1000) : '';
      const fileDelta = (rem.trackedFiles || 0) - (rem.prevTrackedFiles || 0);
      const fileText = fileDelta === 0 ? t('rem.sameFileCount')
        : t('rem.fileDelta', {delta: `${fileDelta > 0 ? '+' : ''}${fileDelta}`});
      chips.push(`<span class="stat" title="${escapeHTML(t('rem.prevRecordTitle', {date: prevWhen, fileText}))}">${t('rem.vsPrev')} <span class="${d.kind}">${d.text}</span></span>`);
    }
    if (!rem.complete) chips.push(`<span class="stat warn">${t('rem.partial')}</span>`);
    const dirs = [...(rem.dirs || [])].sort((a, b) => (b.diskBytes || 0) - (a.diskBytes || 0)).slice(0, 5);
    const maxDir = Math.max(1, dirs[0]?.diskBytes || 0);
    const dirRows = dirs.map((d) => `
    <div class="bar-row">
      <span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</span>
      <div class="bar-track"><i style="width:${barPercent(d.diskBytes, maxDir)}%"></i></div>
      <span class="v">${formatBytes(d.diskBytes)}</span>
      <span class="v">${plural('common.files', d.count || 0)}</span>
    </div>`).join('');
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    invRememberedEl.innerHTML = `
    <div class="result-card">
      <div class="result-head">
        <h3>${t('rem.title')}</h3><span class="when">${t('rem.when', {when: escapeHTML(when)})}</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${dirRows}
    </div>`;
  }

  // The inventory tracks where space actually sits (directory rollups) and
  // what grew since the last snapshot. Labels such as "korumali" mean the file
  // is measured but never offered for deletion. Top-file rows carry no action;
  // growers below can be picked into a plan (applying re-verifies every path).
  function renderInventory(inv) {
    lastInventory = inv;
    const dirs = [...(inv.dirs || [])].sort((a, b) => (b.diskBytes || 0) - (a.diskBytes || 0));
    const files = inv.topFiles || [];
    const growing = (inv.growing || []).filter((g) => (g.deltaDiskBytes || 0) > 0);
    const openDeleted = inv.openDeleted || [];
    if (dirs.length === 0 && files.length === 0 && growing.length === 0 && openDeleted.length === 0) {
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invResultsEl.innerHTML = `<div class="result-empty">${t('inv.emptyNoMeasure')}</div>${excludedBlockHTML()}`;
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invGrowEl.innerHTML = `<div class="result-empty">${t('inv.empty')}</div>`;
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invFilesEl.innerHTML = `<div class="result-empty">${t('inv.empty')}</div>`;
      for (const name of INV_SUBTABS) {
        const b = document.querySelector(`.inv-subtab[data-subtab="${name}"]`);
        if (b) b.textContent = subtabLabel(name, 0);
      }
      refreshResultsEmpty();
      return;
    }
    updateFsMini(inv.filesystem);

    const chips = [`<span class="stat">${plural('inv.tracked', inv.trackedFiles || 0)}</span>`,
      `<span class="stat">${t('rem.onDisk', {size: formatBytes(inv.totalDiskBytes)})}</span>`];
    if (inv.changes?.hasPrevious && inv.changes.deltaDiskBytes != null) {
      const d = signedDelta(inv.changes.deltaDiskBytes);
      chips.push(`<span class="stat">${t('inv.delta')} <span class="${d.kind}">${d.text}</span></span>`);
    }
    if (growing.length > 0) {
      chips.push(`<span class="stat warn">${plural('scan.growingBadge', growing.length)}</span>`);
    }
    if (inv.openDeletedBytes > 0) {
      chips.push(`<span class="stat">${t('inv.deletedOpenChip', {size: formatBytes(inv.openDeletedBytes)})}</span>`);
    }
    if (!inv.complete) {
      chips.push(`<span class="stat warn">${t('inv.partialScan')}</span>`);
    }

    const maxDir = Math.max(1, dirs[0]?.diskBytes || 0);
    const dirRows = dirs.slice(0, 8).map((d, i) => {
      const sd = signedDelta(d.deltaDiskBytes);
      const deltaText = sd.text || '—';
      return `
    <div class="scan-row inv-row" data-inv-kind="dir" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(t('scan.detailAria', {path: d.path}))}">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}${excludedBadgeHTML(d.path)}</span>
        <span class="scan-desc">${t('inv.dirMeta')}</span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(d.diskBytes, maxDir)}%"></i></div>
      <span class="v">${formatBytes(d.diskBytes)} <span class="d ${sd.kind}">${deltaText}</span></span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-browse-btn" data-path="${escapeHTML(d.path)}">${t('inv.viewContents')}</button>
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(d.path)}">${t('scan.copyPath')}</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(d.path)}">${t('scan.openFolder')}</button>
        ${excludeButtonHTML(d.path)}
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>${t('scan.fPath')}</b><div class="mono" title="${escapeHTML(d.path)}">${escapeHTML(d.path)}</div></div>
          <div><b>${t('inv.dOnDisk')}</b><div>${formatBytes(d.diskBytes)}</div></div>
          <div><b>${t('inv.dPrev')}</b><div class="${sd.kind}">${deltaText}</div></div>
          <div><b>${t('inv.dContent')}</b><div>${t('inv.dContentText')}</div></div>
        </div>
      </div>
    </div>`;
    }).join('');
    const moreDirs = dirs.length > 8
      ? `<div class="more-note">${plural('inv.moreDirs', dirs.length - 8)}</div>` : '';

    let trend = '';
    const history = inv.history || [];
    if (history.length >= 2) {
      const td = signedDelta(history[history.length - 1].totalDiskBytes - history[0].totalDiskBytes);
      const growDir = dirs.reduce((best, d) =>
        (d.deltaDiskBytes || 0) > (best?.deltaDiskBytes || 0) ? d : best, null);
      const growText = growDir && growDir.deltaDiskBytes > 0
        ? t('inv.growSuffix', {path: `<span class="mono">${escapeHTML(growDir.path)}</span>`}) : '.';
      trend = `<div class="trend-note">${t('inv.trendLine')} <b class="${td.kind}">${td.text}</b>${growText}</div>`;
    }

    const histAll = (inv.history || []).filter((p) => p.createdEpoch > 0 && (p.totalDiskBytes || 0) > 0);
    const histComplete = histAll.filter((p) => p.complete);
    const hist = histComplete.length >= 2 ? histComplete : histAll;
    let histBlock = '';
    if (hist.length >= 2) {
      const values = hist.map((p) => p.totalDiskBytes);
      const line = sparklinePoints(values, 100, 32);
      const fmtDate = (epoch) => formatDateShort(epoch * 1000);
      histBlock = `
      <div class="mini-title">${t('inv.historyTitle')} <span class="mini-note">${plural('inv.historyNote', hist.length, {from: fmtDate(hist[0].createdEpoch), to: fmtDate(hist[hist.length - 1].createdEpoch)})}</span></div>
      <svg class="hist-svg" viewBox="0 0 100 32" preserveAspectRatio="none" aria-hidden="true">
        <polygon class="hist-area" points="${line} 100,32 0,32"></polygon>
        <polyline class="hist-line" points="${line}" vector-effect="non-scaling-stroke"></polyline>
      </svg>`;
    }

    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    invResultsEl.innerHTML = `
    <div class="result-card" id="invCard">
      <div class="result-head">
        <h3>${t('invCard.title')}</h3><span class="when">${t('invCard.when')}</span>
        <div class="stat-chips">${chips.join('')}</div>
      </div>
      ${trend}${histBlock}
      ${dirRows ? `<div class="mini-title" style="margin-top:10px">${t('inv.dirsBlockTitle')} <span class="mini-note">${plural('inv.dirsBlockNote', dirs.length)}</span></div>${dirRows}${moreDirs}` : `<div class="result-empty">${t('inv.noDirData')}</div>`}
      ${excludedBlockHTML()}
    </div>`;
    updateTabBadges({envanter: dirs.length + growing.length + files.length});

    // Büyüyenler paneli
    let growBlock = '';
    if (growing.length > 0) {
      const maxGrow = Math.max(1, ...growing.map((x) => x.deltaDiskBytes || 0));
      const growRows = growing.slice(0, 8).map((g, i) => `
    <div class="scan-row inv-row" data-inv-kind="grow" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(t('scan.detailAria', {path: g.path}))}">
      <span class="scan-main grow-main">
        <label class="grow-pick" title="${t('inv.pickTitle')}"><input type="checkbox" class="inv-grow-check" value="${escapeHTML(g.path)}"${isExcludedPath(g.path) ? ' disabled' : ''}></label>
        <span class="grow-text">
          <span class="p" title="${escapeHTML(g.path)}">${escapeHTML(g.path)}${excludedBadgeHTML(g.path)}</span>
          <span class="scan-desc">${t('inv.growMeta')}</span>
        </span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(g.deltaDiskBytes, maxGrow)}%"></i></div>
      <span class="v"><span class="delta up">+${formatBytes(g.deltaDiskBytes)}</span></span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(g.path)}">${t('scan.copyPath')}</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(parentDir(g.path))}">${t('scan.openFolder')}</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>${t('scan.fPath')}</b><div class="mono" title="${escapeHTML(g.path)}">${escapeHTML(g.path)}</div></div>
          <div><b>${t('inv.dGrowth')}</b><div class="delta up">+${formatBytes(g.deltaDiskBytes)}</div></div>
          <div><b>${t('inv.dAction')}</b><div>${t('inv.dActionText')}</div></div>
        </div>
      </div>
    </div>`).join('');
      const moreGrow = growing.length > 8
        ? `<div class="more-note">${plural('inv.moreGrow', growing.length - 8)}</div>` : '';
      growBlock = `
      ${growRows}${moreGrow}
      <div style="margin-top:10px"><button id="btn-inv-plan" class="btn secondary small" disabled>${t('inv.planGrowers')}</button></div>`;
    }
    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    invGrowEl.innerHTML = `
    <div class="result-card" id="invGrowCard">
      <div class="result-head">
        <h3>${t('inv.growTitle')}</h3><span class="when">${t('inv.growWhen')}</span>
        <div class="stat-chips">${growing.length > 0 ? `<span class="stat warn">${plural('scan.growingBadge', growing.length)}</span>` : `<span class="stat">${t('inv.noGrowthChip')}</span>`}</div>
      </div>
      ${growBlock || `<div class="result-empty">${t('inv.noGrowthEmpty')}</div>`}
    </div>`;

    // Büyük dosyalar + silinmiş-açık paneli
    const maxFile = Math.max(1, ...files.map((f) => f.diskBytes || 0));
    const fileRows = files.slice(0, 6).map((f, i) => `
    <div class="scan-row inv-row" data-inv-kind="file" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(t('scan.detailAria', {path: f.path}))}">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(f.path)}">${escapeHTML(f.path)}${excludedBadgeHTML(f.path)}</span>
        <span class="scan-desc">${(f.labels || []).length ? (f.labels || []).map((l) => escapeHTML(inventoryLabel(l))).join(', ') : t('inv.bigFileMeta')}</span>
      </span>
      <div class="bar-track"><i style="width:${barPercent(f.diskBytes, maxFile)}%"></i></div>
      <span class="v">${formatBytes(f.diskBytes)}</span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(f.path)}">${t('scan.copyPath')}</button>
        <button type="button" class="btn secondary tiny inv-open-btn" data-path="${escapeHTML(parentDir(f.path))}">${t('scan.openFolder')}</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>${t('scan.fPath')}</b><div class="mono" title="${escapeHTML(f.path)}">${escapeHTML(f.path)}</div></div>
          <div><b>${t('scan.fSize')}</b><div>${formatBytes(f.diskBytes)}</div></div>
          <div><b>${t('inv.dLabels')}</b><div>${(f.labels || []).length ? (f.labels || []).map((l) => `<span class="${labelClass(l)}">${escapeHTML(inventoryLabel(l))}</span>`).join(' ') : '—'}</div></div>
        </div>
      </div>
    </div>`).join('');
    const moreFiles = files.length > 6
      ? `<div class="more-note">${plural('inv.moreFiles', files.length - 6)}</div>` : '';

    let openBlock = '';
    if (openDeleted.length > 0) {
      const odRows = openDeleted.slice(0, 5).map((o, i) => `
    <div class="scan-row inv-row" data-inv-kind="open" data-inv-index="${i}" tabindex="0" role="button" aria-expanded="false" aria-label="${escapeHTML(t('scan.detailAria', {path: o.path}))}">
      <span class="scan-main">
        <span class="p" title="${escapeHTML(o.path)}">${escapeHTML(o.path)}</span>
        <span class="scan-desc">${t('inv.odMeta', {pid: escapeHTML(o.pid)})}</span>
      </span>
      <div class="bar-track"><i style="width:0%"></i></div>
      <span class="v">${formatBytes(o.sizeBytes)}</span>
      <span class="scan-actions">
        <button type="button" class="btn secondary tiny inv-copy-btn" data-path="${escapeHTML(o.path)}">${t('scan.copyPath')}</button>
      </span>
      <div class="scan-detail" aria-hidden="true">
        <div class="scan-detail-grid">
          <div><b>${t('scan.fPath')}</b><div class="mono" title="${escapeHTML(o.path)}">${escapeHTML(o.path)}</div></div>
          <div><b>${t('scan.fSize')}</b><div>${formatBytes(o.sizeBytes)}</div></div>
          <div><b>${t('inv.dProcess')}</b><div class="mono">PID ${escapeHTML(o.pid)} · ${escapeHTML(o.command)}</div></div>
          <div><b>${t('scan.fNote')}</b><div>${t('inv.dNoteText')}</div></div>
        </div>
      </div>
    </div>`).join('');
      const moreOd = openDeleted.length > 5
        ? `<div class="more-note">${plural('inv.moreFiles', openDeleted.length - 5)}</div>` : '';
      openBlock = `
      <div class="mini-title" style="margin-top:10px">${t('inv.odTitle')} <span class="mini-note">${plural('inv.recordsNote', openDeleted.length)}</span></div>
      ${odRows}${moreOd}
      <div class="od-guide">${t('inv.odGuide')}</div>`;
    }

    // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
    invFilesEl.innerHTML = `
    <div class="result-card" id="invFilesCard">
      <div class="result-head">
        <h3>${t('inv.filesCardTitle')}</h3><span class="when">${t('inv.filesCardWhen')}</span>
        <div class="stat-chips"><span class="stat">${plural('common.files', files.length)}</span>${openDeleted.length > 0 ? `<span class="stat warn">${plural('inv.odChip', openDeleted.length)}</span>` : ''}</div>
      </div>
      ${fileRows ? `<div class="mini-title">${t('inv.bigFilesTitle')} <span class="mini-note">${plural('inv.recordsNote', files.length)}</span></div>${fileRows}${moreFiles}` : `<div class="result-empty">${t('inv.noBigFiles')}</div>`}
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

  // Hariç listesi tazelenince son envanter yeniden çizilir (rozetler ve
  // işaret düğmeleri güncel durumla).
  function setFolderExclusions(list) {
    folderExclusions = Array.isArray(list) ? list : [];
    if (lastInventory) {
      renderInventory(lastInventory);
      return;
    }
    // Henüz envanter çizilmediyse bile işaretler görülebilmeli/kaldırılabilmeli.
    if (folderExclusions.length > 0) {
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invResultsEl.innerHTML = `<div class="result-card" id="invCard">${excludedBlockHTML()}</div>`;
    } else if (invResultsEl.innerHTML.includes('excluded-row')) {
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      invResultsEl.innerHTML = `<div class="result-empty">${t('inv.emptyNoMeasure')}</div>`;
      refreshResultsEmpty();
    }
  }

  return {renderInventory, renderRemembered, setFolderExclusions, isExcludedPath};
}
