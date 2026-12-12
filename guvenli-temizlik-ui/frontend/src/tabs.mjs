// Sekme adları ve sonuç kartı → sekme eşlemesi. Saf yardımcılar: DOM işi
// main.js'de kalır, burası birim testle kilitlenir (tabs.test.mjs).

export const TAB_NAMES = ['temizlik', 'envanter', 'tarama'];

// Hangi sonuç kartının hangi sekmede görüneceği. Bilinmeyen kartlar
// (plan özeti dahil) varsayılan temizlik sekmesine düşer.
const CARD_TABS = {
  invCard: 'envanter',
  scanCard: 'tarama',
};

export function tabForCard(cardId) {
  return CARD_TABS[cardId] ?? 'temizlik';
}

export function isTabName(name) {
  return TAB_NAMES.includes(name);
}
