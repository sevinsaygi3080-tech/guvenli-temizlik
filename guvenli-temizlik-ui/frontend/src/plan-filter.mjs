// Path and signal filtering for plan candidate lists (Madde 6).
//
// Pure helpers so the matching rules are unit-testable without a DOM:
// matching is case-insensitive, substring-based, and an empty/whitespace
// query matches everything. Yol, sinyal (aynı klasör, kullanıcı yükleme,
// sistemle ilgisi olmayan) ve öneri metni üzerinden aranır; dizin hizası
// korunur.

function fold(value) {
  return String(value ?? '').toLowerCase().replace(/\u0069\u0307/g, 'i');
}

export function normalizeQuery(query) {
  return fold(String(query ?? '').trim());
}

export function pathMatches(path, normalizedQuery) {
  if (!normalizedQuery) return true;
  return fold(path).includes(normalizedQuery);
}

// entries: [{stepId, path, signals?, rec?}] in display order. Returns the
// subset matching the query, preserving order and original indexes (signals
// arrays in the plan payload are index-aligned with paths).
export function filterEntries(entries, query) {
  const q = normalizeQuery(query);
  const out = [];
  entries.forEach((entry, index) => {
    if (!q) {
      out.push({ ...entry, index });
      return;
    }
    const hay = fold(
      `${entry.path ?? ''}\n${entry.signals ?? ''}\n${entry.rec ?? ''}`
    );
    if (hay.includes(q)) out.push({ ...entry, index });
  });
  return out;
}

// shortRecommendation, sinyal metninden kısa öneri üretir
// (candidate_recommendation / candidateRecommendation ile aynı kurallar).
export function shortRecommendation(signals) {
  const s = fold(signals ?? '');
  if (!s) return '';
  if (s.startsWith('sistem ·') || s === 'sistem') {
    return 'sistem yolu — temizleme önerilmez';
  }
  if (s.includes('aynı klasör')) {
    return 'aynı klasörde çokluk — kopya temizliği önerilir';
  }
  if (
    s.includes('yeniden indirilebilir') ||
    s.includes('kullanıcı yükleme') ||
    s.includes('önbellek') ||
    s.includes('indirme')
  ) {
    return 'kullanıcı yüklemesi / yeniden indirilebilir — silinebilir';
  }
  if (
    s.includes('sistemle ilgisi olmayan') ||
    s.includes('sistemle-ilgisiz') ||
    s.startsWith('dış')
  ) {
    return 'sistemle etkileşimi olmayan — yer kaplayan silinebilir';
  }
  if (s.includes('proje')) {
    return 'proje dosyası — yedeklemeden silme';
  }
  return 'incele — öneri belirsiz';
}
