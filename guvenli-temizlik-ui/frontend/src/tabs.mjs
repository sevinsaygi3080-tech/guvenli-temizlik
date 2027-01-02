// Sekme adları, alt sekme listeleri, sonuç kartı → sekme eşlemesi ve ortak
// alt sekme iskeleti/tıklaması. Saf yardımcılar birim testle kilitlenir
// (tabs.test.mjs); DOM dinleyicisi tek noktadan initSubtabClicks ile kurulur.

export const TAB_NAMES = ['temizlik', 'envanter', 'tarama', 'sistem'];

// Envanter ve tarama alt sekmeleri tek kaynaktan: HTML data-subtab
// değerleriyle birebir aynı sıra (ok tuşu gezinmesi bu sırayı izler).
export const INV_SUBTABS = ['ozet', 'buyuyen', 'dosyalar', 'klasorler'];
export const TARAMA_SUBTABS = ['kesif', 'uygulamalar'];

// Hangi sonuç kartının hangi sekmede görüneceği. Bilinmeyen kartlar
// (plan özeti dahil) varsayılan temizlik sekmesine düşer.
const CARD_TABS = {
  invCard: 'envanter',
  invGrowCard: 'envanter',
  invFilesCard: 'envanter',
  scanCard: 'tarama',
};

export function tabForCard(cardId) {
  return CARD_TABS[cardId] ?? 'temizlik';
}

export function isTabName(name) {
  return TAB_NAMES.includes(name);
}

export function isSubtab(list, name) {
  return Array.isArray(list) && list.includes(name);
}

// Klavye gezinmesinde ok tuşları/Home/End'in gideceği sekme (sarmalar).
// Geçersiz giriş null döner; dinleyen taraf yok sayar.
function nextInList(list, current, key) {
  const i = list.indexOf(current);
  if (i < 0) return null;
  const n = list.length;
  switch (key) {
    case 'ArrowRight': return list[(i + 1) % n];
    case 'ArrowLeft': return list[(i - 1 + n) % n];
    case 'Home': return list[0];
    case 'End': return list[n - 1];
    default: return null;
  }
}

export function nextTabName(current, key) {
  return nextInList(TAB_NAMES, current, key);
}

// Alt sekme çubukları için de aynı ok/Home/End deseni.
export function nextSubtab(list, current, key) {
  if (!Array.isArray(list) || list.length === 0) return null;
  return nextInList(list, current, key);
}

// Sekme başlığına sonuç sayısını rozet olarak ekler (0/boş → düz metin).
export function tabLabel(base, count) {
  const n = Number(count) || 0;
  return n > 0 ? `${base} (${n})` : base;
}

import {t} from './i18n.mjs';

// Alt sekme kimliği → görünen etiket (rozetli güncelleme tek kaynaktan).
// Türkçe değerler sözlük anahtarı olarak korunur; görünüm i18n üzerinden.
export const SUBTAB_LABELS = {
  ozet: 'Özet',
  buyuyen: 'Büyüyenler',
  dosyalar: 'Dosyalar',
  klasorler: 'Klasörler',
  kesif: 'Keşif',
  uygulamalar: 'Uygulamalar',
};

const SUBTAB_I18N_KEYS = {
  ozet: 'invTab.summary',
  buyuyen: 'invTab.growing',
  dosyalar: 'invTab.files',
  klasorler: 'invTab.folders',
  kesif: 'scanTab.explore',
  uygulamalar: 'scanTab.apps',
};

export function subtabLabel(id, count) {
  const key = SUBTAB_I18N_KEYS[id];
  const base = key ? t(key) : (SUBTAB_LABELS[id] ?? id);
  return tabLabel(base, count);
}

// Alt sekme başlık/panel iskeleti (plan ve paket kartları paylaşır); ilk
// panel varsayılan açıktır, tıklamalar initSubtabClicks ile değişir.
// Sekme deseni: tablist/tab/tabpanel + karşılıklı aria bağlantısı ve roving
// tabindex (yalnız seçili hap odaklanabilir). Kimlik önekleri sayaçla tekil.
let subtabSeq = 0;

export function subTabsHtml(sections, escapeHTML) {
  subtabSeq += 1;
  const pre = `gen-subtab-${subtabSeq}`;
  const tabs = sections.map((s, i) =>
    `<button type="button" class="pill-tab subtab${i === 0 ? ' active' : ''}" data-sub="${i}" role="tab" id="${pre}-tab-${i}" aria-controls="${pre}-panel-${i}" aria-selected="${i === 0}" tabindex="${i === 0 ? 0 : -1}">${escapeHTML(s.label)}</button>`).join('');
  const panels = sections.map((s, i) =>
    `<div class="subpanel" data-subpanel="${i}" role="tabpanel" id="${pre}-panel-${i}" aria-labelledby="${pre}-tab-${i}" tabindex="0"${i === 0 ? '' : ' hidden'}>${s.html}</div>`).join('');
  return `<div class="subtabs-host"><div class="subtabs" role="tablist">${tabs}</div>${panels}</div>`;
}

// Alt sekme etkinleştirme: seçili sınıfı + aria + roving tabindex + panel
// gizliliğini tek yerden günceller (tık ve klavye ortak kullanır).
function activateSubtab(host, tab) {
  host.querySelectorAll('.subtab').forEach((t) => {
    const on = t === tab;
    t.classList.toggle('active', on);
    t.setAttribute('aria-selected', String(on));
    t.tabIndex = on ? 0 : -1;
  });
  host.querySelectorAll('.subpanel').forEach((p) => { p.hidden = p.dataset.subpanel !== tab.dataset.sub; });
}

// Alt sekme tıklama + klavye yetkilendirmesi: belgede bir kez kurulur (main.js).
export function initSubtabClicks(doc) {
  doc.addEventListener('click', (e) => {
    const tab = e.target.closest('.subtab');
    if (!tab) return;
    const host = tab.closest('.subtabs-host');
    if (!host) return;
    activateSubtab(host, tab);
  });
  doc.addEventListener('keydown', (e) => {
    if (!['ArrowRight', 'ArrowLeft', 'Home', 'End'].includes(e.key)) return;
    const tab = e.target.closest?.('.subtab');
    if (!tab) return;
    const host = tab.closest('.subtabs-host');
    if (!host) return;
    const tabs = [...host.querySelectorAll('.subtab')];
    const i = tabs.indexOf(tab);
    if (i < 0) return;
    const n = tabs.length;
    let j;
    if (e.key === 'ArrowRight') j = (i + 1) % n;
    else if (e.key === 'ArrowLeft') j = (i - 1 + n) % n;
    else if (e.key === 'Home') j = 0;
    else j = n - 1;
    e.preventDefault();
    activateSubtab(host, tabs[j]);
    tabs[j].focus();
  });
}
