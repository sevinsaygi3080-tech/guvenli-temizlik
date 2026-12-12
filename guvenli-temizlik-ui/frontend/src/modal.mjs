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
        onConfirm: confirmBtn.onclick, onCancel: cancelBtn.onclick,
      };
      const doRestore = () => {
        titleEl.textContent = saved.title;
        descEl.textContent = saved.desc;
        warnEl.textContent = saved.warn;
        listEl.innerHTML = saved.list;
        confirmBtn.textContent = saved.confirm;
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
      listEl.innerHTML = lines.map((l) => `<li>${escapeHTML(l)}</li>`).join("");
      confirmBtn.textContent = confirmText;
      confirmBtn.onclick = () => { doRestore(); modalEl.hidden = true; resolve(true); };
      cancelBtn.onclick = () => { doRestore(); modalEl.hidden = true; resolve(false); };
      modalEl.hidden = false;
      confirmBtn.focus();
    });
  }

  // Escape kapatma: bekleyen onay varsa false ile çözüp true döner.
  function handleEscape() {
    if (!pendingResolve) return false;
    const resolve = pendingResolve;
    if (restore) restore();
    modalEl.hidden = true;
    resolve(false);
    return true;
  }

  return {confirm, handleEscape};
}
