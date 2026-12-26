// Sekme adları, alt sekme listeleri ve sonuç kartı → sekme eşlemesi.
// Saf yardımcılar: DOM işi main.js'de kalır, burası birim testle kilitlenir
// (tabs.test.mjs).

export const TAB_NAMES = ['temizlik', 'envanter', 'tarama'];

// Envanter ve tarama alt sekmeleri tek kaynaktan: HTML data-subtab
// değerleriyle birebir aynı sıra (ok tuşu gezinmesi bu sırayı izler).
export const INV_SUBTABS = ['ozet', 'buyuyen', 'dosyalar', 'klasorler'];
export const TARAMA_SUBTABS = ['kesif', 'uygulamalar', 'sistem', 'ayarlar'];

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
  sistem: 'Sistem',
  ayarlar: 'Ayarlar',
};

const SUBTAB_I18N_KEYS = {
  ozet: 'invTab.summary',
  buyuyen: 'invTab.growing',
  dosyalar: 'invTab.files',
  klasorler: 'invTab.folders',
  kesif: 'scanTab.explore',
  uygulamalar: 'scanTab.apps',
  sistem: 'scanTab.system',
  ayarlar: 'scanTab.settings',
};

export function subtabLabel(id, count) {
  const key = SUBTAB_I18N_KEYS[id];
  const base = key ? t(key) : (SUBTAB_LABELS[id] ?? id);
  return tabLabel(base, count);
}
