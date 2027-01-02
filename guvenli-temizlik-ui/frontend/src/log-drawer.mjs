// Output drawer: the single chronological log stream (operation header +
// body), its search/error filter, copy and clear. The pure filter/highlight
// helpers stay in log-filter.mjs; this module owns the buffer state and the
// DOM wiring. Copy always takes the full canonical buffer — the filter only
// narrows the display. Mounted once from main.js.

import {filterLogLines, highlightHTML} from './log-filter.mjs';

function colorizeLog(escaped) {
  return escaped
    .replace(/\[(TAMAM|OK|PASS)\]/g, '<span class="ok">[$1]</span>')
    .replace(/\[(DİKKAT|UYARI)\]/g, '<span class="warn">[$1]</span>')
    .replace(/\[(HATA|FAIL)\]/g, '<span class="err">[$1]</span>')
    .replace(/(^|\n)(DİKKAT|UYARI|HATA):/g, '$1<span class="warn">$2:</span>');
}

// Çıktı günlüğü tek bir kronolojik akıştır: her işlem çıktısı başlığı
// (işlem etiketi + zaman) ile akışa eklenir. Eskiden her işlem etiketi
// kendi sekmesindeydi; aynı bilgiyi sonuç kartında ve günlük sekmesinde
// aramak gerekiyordu. Makbuz kartı yalnız en son çıktıyı özetler.
const LOG_MAX_LINES = 5000;

export function createLogDrawer({
  document,
  outputEl, drawerEl, drawerHeadEl, drawerMetaEl,
  logSearchEl, logErrorsBtn, logCountEl,
  btnCopy, btnClear,
  clipboard,
  t, plural, escapeHTML, logLabel, formatDateTime,
  showStatus, onOutput, onCleared,
}) {
  let logBuffer = '';
  let lastLogLabel = null;

  // Günlük süzgeci: logBuffer kanonik metindir; süzgeç yalnızca gösterimi
  // değiştirir (kopyalama her zaman tam metni alır).
  const logFilterState = {query: '', errorsOnly: false};

  function logFilterActive() {
    return Boolean(logFilterState.query.trim() || logFilterState.errorsOnly);
  }

  function renderLog() {
    if (logBuffer) {
      const lines = logBuffer.split("\n").length;
      drawerMetaEl.textContent = plural('drawer.lastOp', lines, {label: logLabel(lastLogLabel || 'genel'), lines});
      if (logFilterActive()) {
        const filtered = filterLogLines(logBuffer, logFilterState);
        // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
        outputEl.innerHTML = highlightHTML(colorizeLog(escapeHTML(filtered.lines.join('\n'))), logFilterState.query);
        logCountEl.hidden = false;
        logCountEl.textContent = t('drawer.linesShown', {shown: filtered.shown, total: filtered.total});
      } else {
        // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
        outputEl.innerHTML = colorizeLog(escapeHTML(logBuffer));
        logCountEl.hidden = true;
      }
    } else {
      outputEl.innerText = t('drawer.empty');
      drawerMetaEl.textContent = t('drawer.noOutputYet');
      logCountEl.hidden = true;
    }
  }

  function setOutput(text, label, open = true) {
    const body = text && String(text).trim() ? String(text) : t('log.emptyOutput');
    lastLogLabel = label || 'genel';
    const header = `${logLabel(lastLogLabel)} · ${formatDateTime(Date.now())}`;
    logBuffer = (logBuffer ? `${logBuffer}\n\n` : '') + header + '\n' + body;
    const allLines = logBuffer.split("\n");
    if (allLines.length > LOG_MAX_LINES) logBuffer = allLines.slice(-LOG_MAX_LINES).join("\n");
    onOutput?.(body);
    renderLog();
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
    // Süzgeç görünümü daraltsa bile kopyalama tam günlüğü alır.
    const text = logBuffer || outputEl.textContent || "";
    let ok = true;
    try {
      await clipboard.writeText(text);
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
      btnCopy.innerText = t('log.copied');
      setTimeout(() => { btnCopy.innerText = old; }, 1400);
      showStatus(t('log.copiedMsg'), "success");
    } else {
      showStatus(t('log.copyUnsupported'), "error");
    }
  };

  btnClear.onclick = () => {
    logBuffer = '';
    lastLogLabel = null;
    renderLog();
    drawerEl.classList.remove('open');
    drawerHeadEl.setAttribute('aria-expanded', 'false');
    onCleared?.();
  };

  logSearchEl.addEventListener('input', () => {
    logFilterState.query = logSearchEl.value;
    renderLog();
  });
  logErrorsBtn.addEventListener('click', () => {
    logFilterState.errorsOnly = !logFilterState.errorsOnly;
    logErrorsBtn.setAttribute('aria-pressed', String(logFilterState.errorsOnly));
    logErrorsBtn.classList.toggle('active', logFilterState.errorsOnly);
    renderLog();
  });

  return {setOutput};
}
