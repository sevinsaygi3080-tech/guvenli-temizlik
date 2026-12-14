// Path filtering for plan candidate lists (Madde 6).
//
// Pure helpers so the matching rules are unit-testable without a DOM:
// matching is case-insensitive, substring-based, and an empty/whitespace
// query matches everything.

function fold(value) {
  return String(value).toLowerCase().replace(/\u0069\u0307/g, 'i');
}

export function normalizeQuery(query) {
  return fold(String(query ?? '').trim());
}

export function pathMatches(path, normalizedQuery) {
  if (!normalizedQuery) return true;
  return fold(path).includes(normalizedQuery);
}

// entries: [{stepId, path}] in display order. Returns the subset matching
// the query, preserving order and original indexes (signals arrays in the
// plan payload are index-aligned with paths).
export function filterEntries(entries, query) {
  const q = normalizeQuery(query);
  const out = [];
  entries.forEach((entry, index) => {
    if (pathMatches(entry.path, q)) out.push({ ...entry, index });
  });
  return out;
}
