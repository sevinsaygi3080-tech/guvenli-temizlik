// Genel onay modalı: plan onayının da kullanıldığı aynı #modal öğesini
// geçici olarak devralır, işi bitince önceki içeriği (metinler, liste,
// düğme başlıkları ve onclick işleyicileri) aynen geri yükler.
import {escapeHTML} from './scan-format.mjs';

export function mountConfirmModal(doc) {
  const modalEl = doc.getElementById('modal');
  const titleEl = doc.getElementById('modal-title');
  const descEl = modalEl.querySelector('.modal-card > p');
  const warnEl = modalEl.querySelector('.modal-warning');
  const listEl = doc.getElementById('modal-list');
  const confirmBtn = doc.getElementById('btn-confirm-apply');
  const cancelBtn = doc.getElementById('btn-cancel-apply');
  let restore = null;
  let pendingResolve = null;

  function confirm({title, description, warning, lines, confirmText}) {
    return new Promise((resolve) => {
      const saved = {
        title: titleEl.textContent, desc: descEl.textContent, warn: warnEl.textContent,
        list: listEl.innerHTML, confirm: confirmBtn.textContent,
        confirmHidden: confirmBtn.hidden,
        onConfirm: confirmBtn.onclick, onCancel: cancelBtn.onclick,
      };
      const doRestore = () => {
        titleEl.textContent = saved.title;
        descEl.textContent = saved.desc;
        warnEl.textContent = saved.warn;
        // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
        listEl.innerHTML = saved.list;
        confirmBtn.textContent = saved.confirm;
        confirmBtn.hidden = saved.confirmHidden;
        confirmBtn.onclick = saved.onConfirm;
        cancelBtn.onclick = saved.onCancel;
        restore = null;
        pendingResolve = null;
      };
      restore = doRestore;
      pendingResolve = resolve;
      titleEl.textContent = title;
      descEl.textContent = description;
      warnEl.textContent = warning;
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      listEl.innerHTML = lines.map((l) => `<li>${escapeHTML(l)}</li>`).join("");
      confirmBtn.textContent = confirmText;
      confirmBtn.onclick = () => { doRestore(); modalEl.hidden = true; resolve(true); };
      cancelBtn.onclick = () => { doRestore(); modalEl.hidden = true; resolve(false); };
      modalEl.hidden = false;
      confirmBtn.focus();
    });
  }

  // Seçim modalı: seçenek düğmeleri seçenek değerini çözer; vazgeçme ve
  // Escape null çözer. Onay düğmesi seçim sırasında gizlidir.
  function choose({title, description, options}) {
    return new Promise((resolve) => {
      const saved = {
        title: titleEl.textContent, desc: descEl.textContent, warn: warnEl.textContent,
        list: listEl.innerHTML, confirm: confirmBtn.textContent,
        confirmHidden: confirmBtn.hidden,
        onConfirm: confirmBtn.onclick, onCancel: cancelBtn.onclick,
      };
      const doRestore = () => {
        titleEl.textContent = saved.title;
        descEl.textContent = saved.desc;
        warnEl.textContent = saved.warn;
        // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
        listEl.innerHTML = saved.list;
        confirmBtn.textContent = saved.confirm;
        confirmBtn.hidden = saved.confirmHidden;
        confirmBtn.onclick = saved.onConfirm;
        cancelBtn.onclick = saved.onCancel;
        restore = null;
        pendingResolve = null;
      };
      restore = doRestore;
      // Escape yolu false ile çağırır; seçim modalında iptal null demektir.
      pendingResolve = (v) => resolve(v === false ? null : v);
      titleEl.textContent = title;
      descEl.textContent = description;
      warnEl.textContent = '';
      // nosemgrep: javascript.browser.security.insecure-innerhtml, javascript.browser.security.insecure-document-method -- interpolasyonlar escapeHTML'li
      listEl.innerHTML = options.map((o) => `<li><button type="button" class="btn small reason-opt" data-value="${escapeHTML(String(o.value))}">${escapeHTML(o.label)}</button></li>`).join("");
      confirmBtn.hidden = true;
      cancelBtn.onclick = () => { doRestore(); modalEl.hidden = true; resolve(null); };
      listEl.querySelectorAll('.reason-opt').forEach((b) => {
        b.onclick = () => { const v = Number(b.dataset.value); doRestore(); modalEl.hidden = true; resolve(v); };
      });
      modalEl.hidden = false;
      const first = listEl.querySelector('.reason-opt');
      if (first) first.focus();
    });
  }

  // Escape kapatma: bekleyen onay varsa false ile (seçimde null'a
  // çevrilerek) çözüp true döner.
  function handleEscape() {
    if (!pendingResolve) return false;
    const resolve = pendingResolve;
    if (restore) restore();
    modalEl.hidden = true;
    resolve(false);
    return true;
  }

  return {confirm, choose, handleEscape};
}
