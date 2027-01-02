// Guvenli localStorage erisimi: WebView baglamlarinda depolama reddedilebilir
// (erisim bile firlatabilir); tum okuma/yazmalar sessizce yutulur, okuma
// "yok" sayilir. i18n (dil) ve main.js (guncelleme/ilk-acilis isaretleri)
// tekrarlanan try/catch yerine burayi kullanir.

export function browserStorage() {
  try { return globalThis.localStorage ?? null; } catch { return null; }
}

export function storageGet(key, storage = browserStorage()) {
  try { return storage?.getItem(key) ?? null; } catch { return null; }
}

export function storageSet(key, value, storage = browserStorage()) {
  try { storage?.setItem(key, value); } catch { /* ignore */ }
}

export function storageRemove(key, storage = browserStorage()) {
  try { storage?.removeItem(key); } catch { /* ignore */ }
}
