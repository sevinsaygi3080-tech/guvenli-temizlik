// Update awareness: compare the installed script version (the single
// version source, read through GetScriptVersion) against the latest
// GitHub release and decide when to check and when to show the card.
// All decisions are pure; the fetch/cache wiring lives in main.js.
export const UPDATE_CACHE_KEY = 'gt-update-check';
export const UPDATE_DISMISSED_KEY = 'gt-update-dismissed';
export const UPDATE_CHECK_INTERVAL_MS = 24 * 60 * 60 * 1000;
export const LATEST_RELEASE_URL =
  'https://api.github.com/repos/sevinsaygi3080-tech/guvenli-temizlik/releases/latest';

export function parseVersion(value) {
  const m = String(value ?? '').trim().replace(/^v/, '').match(/^(\d+)\.(\d+)\.(\d+)/);
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
}

// Unparseable versions compare equal: a malformed string must never
// raise a false "update available" alarm.
export function compareVersions(a, b) {
  const pa = parseVersion(a);
  const pb = parseVersion(b);
  if (!pa || !pb) return 0;
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] > pb[i] ? 1 : -1;
  }
  return 0;
}

export function isNewerVersion(latest, current) {
  return compareVersions(latest, current) > 0;
}

export function shouldCheckNow(cache, nowMs) {
  if (!cache || typeof cache.at !== 'number') return true;
  return nowMs - cache.at >= UPDATE_CHECK_INTERVAL_MS;
}

export function updateCardVisible({current, latest, dismissed} = {}) {
  if (!current || !latest) return false;
  if (dismissed === latest) return false;
  return isNewerVersion(latest, current);
}
