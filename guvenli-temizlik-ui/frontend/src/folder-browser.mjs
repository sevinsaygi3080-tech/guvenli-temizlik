// Klasör gezgini için saf yardımcılar: breadcrumb, kısayol ve liste
// süzme/sıralama. DOM/main.js bunları çağırır; birim test burada kilitlenir.
// Süzme katlaması plan filtresiyle ortaktır (noktalı İ → i).
import {normalizeQuery} from './plan-filter.mjs';
import {t, localeTag, shortcutLabel} from './i18n.mjs';

// Kırılım yolu → breadcrumb parçaları. "." / boş → yalnız Ev.
export function breadcrumbParts(relPath) {
  const raw = String(relPath ?? '').trim();
  if (!raw || raw === '.' || raw === './') {
    return [{ label: t('folder.home'), path: '.' }];
  }
  const clean = raw.replace(/^\.\/+/, '').replace(/\/+$/, '');
  const segs = clean.split('/').filter(Boolean);
  const parts = [{ label: t('folder.home'), path: '.' }];
  let acc = '';
  for (const seg of segs) {
    acc = acc ? `${acc}/${seg}` : seg;
    parts.push({ label: seg, path: acc });
  }
  return parts;
}

// Üst klasör yolu: "a/b/c" → "a/b", "a" → ".", "." → null (üst yok).
export function parentRelPath(relPath) {
  const raw = String(relPath ?? '').trim();
  if (!raw || raw === '.' || raw === './') return null;
  const clean = raw.replace(/^\.\/+/, '').replace(/\/+$/, '');
  const i = clean.lastIndexOf('/');
  if (i < 0) return '.';
  const parent = clean.slice(0, i);
  return parent === '' ? '.' : parent;
}

// Türkçe duyarlı, büyük/küçük harf duyarsız alt dize eşleşmesi.
export function filterBrowseEntries(entries, query) {
  const q = normalizeQuery(query);
  const list = Array.isArray(entries) ? entries : [];
  if (!q) return list.slice();
  return list.filter((e) =>
    normalizeQuery(e?.name).includes(q) || normalizeQuery(e?.path).includes(q));
}

// Sıralama: önce klasörler, sonra tercih edilen anahtar. Adımda
// büyük/küçük harf duyarsız alfabetik; boyutta büyükten küçüğe.
export function sortBrowseEntries(entries, mode = 'name') {
  const list = (Array.isArray(entries) ? entries : []).slice();
  const byName = (a, b) =>
    normalizeQuery(a.name).localeCompare(normalizeQuery(b.name), localeTag());
  list.sort((a, b) => {
    if (!!a.isDir !== !!b.isDir) return a.isDir ? -1 : 1;
    if (mode === 'size') {
      const d = (b.sizeBytes || 0) - (a.sizeBytes || 0);
      if (d !== 0) return d;
    }
    return byName(a, b);
  });
  return list;
}

// Hazır kısayollar (Go InventoryShortcuts gelmezse yedek liste).
export const FALLBACK_SHORTCUTS = [
  { id: 'home', label: 'Ev', path: '.' },
  { id: 'indirilenler', label: 'İndirilenler', path: 'Downloads' },
  { id: 'belgeler', label: 'Belgeler', path: 'Documents' },
  { id: 'masaustu', label: 'Masaüstü', path: 'Desktop' },
  { id: 'gorseller', label: 'Görüntüler', path: 'Pictures' },
  { id: 'muzik', label: 'Müzik', path: 'Music' },
  { id: 'videolar', label: 'Videolar', path: 'Videos' },
  { id: 'onbellek', label: 'Önbellek', path: '.cache' },
];

// Birincil liste önce; aynı id yalnız bir kez. Backend yalnız var olan
// klasörleri döndürür, bu yüzden exists alanı yoktur.
export function mergeShortcuts(primary, fallback) {
  const list = fallback ?? FALLBACK_SHORTCUTS;
  const out = [];
  const seen = new Set();
  for (const s of [...(primary || []), ...(list || [])]) {
    if (!s?.id || seen.has(s.id) || !s.path) continue;
    seen.add(s.id);
    out.push({ id: s.id, label: shortcutLabel(s.id, s.label || s.id), path: s.path });
  }
  return out;
}

// Klasör listesi özeti: dosya/klasör sayımı + bayraklar.
export function browseSummary(info) {
  const entries = info?.entries || [];
  let dirs = 0;
  let files = 0;
  for (const e of entries) {
    if (e.isDir) dirs += 1;
    else files += 1;
  }
  return {
    dirs,
    files,
    truncated: !!info?.truncated,
    warnings: (info?.warnings || []).length,
  };
}
