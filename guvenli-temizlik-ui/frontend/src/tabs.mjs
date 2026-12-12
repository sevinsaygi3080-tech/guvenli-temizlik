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

// Klavye gezinmesinde ok tuşları/Home/End'in gideceği sekme (sarmalar).
// Geçersiz giriş null döner; dinleyen taraf yok sayar.
export function nextTabName(current, key) {
  const i = TAB_NAMES.indexOf(current);
  if (i < 0) return null;
  const n = TAB_NAMES.length;
  switch (key) {
    case 'ArrowRight': return TAB_NAMES[(i + 1) % n];
    case 'ArrowLeft': return TAB_NAMES[(i - 1 + n) % n];
    case 'Home': return TAB_NAMES[0];
    case 'End': return TAB_NAMES[n - 1];
    default: return null;
  }
}
