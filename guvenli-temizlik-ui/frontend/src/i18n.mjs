// UI localization (GUI only; the shell script and CLI stay Turkish).
//
// The backend (Go) and the script keep producing their stable Turkish
// vocabulary: plan signals/recommendations, step/category labels, scan spot
// labels and log output are NOT translated at the source, because the plan
// file format and the shell↔Go parity contract are locked to those strings.
// This module is the display-side translation layer: every user-visible
// string the frontend builds goes through t(), and backend-provided Turkish
// display strings are translated here by ID or by exact value.
//
// Default locale is Turkish (tr). The user can switch to English from the
// top bar; the choice is stored in localStorage ('gt-ui-locale') and
// ?lang=en on the URL also selects English for that load.
//
// Maintainers: adding ANY user-visible text means adding the key to BOTH
// dictionaries below (en may use '{key}.one' / '{key}.other' plural forms
// where Turkish has a single invariant form). i18n.test.mjs enforces the
// parity and that backend-owned labels (Go steps/categories, shell scan
// spots) have English entries.

export const DEFAULT_LOCALE = 'tr';
export const SUPPORTED_LOCALES = ['tr', 'en'];
export const LOCALE_STORAGE_KEY = 'gt-ui-locale';

const LOCALE_TAGS = {tr: 'tr-TR', en: 'en-US'};

let currentLocale = DEFAULT_LOCALE;

export function normalizeLocale(value) {
  const v = String(value ?? '').trim().toLowerCase();
  if (v === 'en' || v.startsWith('en-') || v.startsWith('en_')) return 'en';
  return DEFAULT_LOCALE;
}

export function getLocale() {
  return currentLocale;
}

export function setLocale(locale) {
  currentLocale = normalizeLocale(locale);
  return currentLocale;
}

export function localeTag(locale) {
  return LOCALE_TAGS[normalizeLocale(locale ?? currentLocale)] || LOCALE_TAGS.tr;
}

// Pure resolution for tests: URL ?lang= wins over the stored choice, which
// wins over the Turkish default.
export function detectInitialLocale(storage, search) {
  try {
    const params = new URLSearchParams(search || '');
    const fromUrl = params.get('lang');
    if (fromUrl) return normalizeLocale(fromUrl);
  } catch { /* malformed search string: fall through */ }
  try {
    const stored = storage?.getItem?.(LOCALE_STORAGE_KEY);
    if (stored) return normalizeLocale(stored);
  } catch { /* storage unavailable (privacy mode): fall through */ }
  return DEFAULT_LOCALE;
}

export function saveLocale(locale) {
  const loc = setLocale(locale);
  try { globalThis.localStorage?.setItem(LOCALE_STORAGE_KEY, loc); } catch { /* ignore */ }
  return loc;
}

// Browser entry point: pick the initial locale and stamp <html lang>.
export function initBrowserLocale() {
  if (typeof globalThis === 'undefined' || !globalThis.document) return getLocale();
  const loc = detectInitialLocale(
    (() => { try { return globalThis.localStorage; } catch { return null; } })(),
    globalThis.location?.search || '',
  );
  setLocale(loc);
  try { globalThis.document.documentElement.lang = loc; } catch { /* ignore */ }
  return loc;
}

function interpolate(template, params) {
  return String(template).replace(/\{(\w+)\}/g, (m, name) =>
    (params && Object.prototype.hasOwnProperty.call(params, name)) ? String(params[name]) : m);
}

function lookup(locale, key) {
  return MESSAGES[locale]?.[key];
}

// Translate a key. Lookup order: current locale, then Turkish (authoring
// language), then the key itself so missing entries stay visible.
export function t(key, params) {
  const s = lookup(currentLocale, key) ?? lookup(DEFAULT_LOCALE, key);
  if (s == null) return key;
  return interpolate(s, params);
}

// Plural-aware translate: '{key}.one' for 1, '{key}.other' otherwise, each
// falling back to '{key}'. Turkish only defines the base form.
export function plural(key, count, params = {}) {
  const suffix = Number(count) === 1 ? 'one' : 'other';
  const s = lookup(currentLocale, `${key}.${suffix}`)
    ?? lookup(currentLocale, key)
    ?? lookup(DEFAULT_LOCALE, `${key}.${suffix}`)
    ?? lookup(DEFAULT_LOCALE, key);
  if (s == null) return key;
  return interpolate(s, {...params, count});
}

export function formatInt(n) {
  return new Intl.NumberFormat(localeTag()).format(Number(n) || 0);
}

export function formatDateTime(ms) {
  return new Intl.DateTimeFormat(localeTag(), {
    day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit',
  }).format(new Date(ms));
}

export function formatDate(ms) {
  return new Intl.DateTimeFormat(localeTag(), {
    day: 'numeric', month: 'short', year: 'numeric',
  }).format(new Date(ms));
}

export function formatDateShort(ms) {
  return new Intl.DateTimeFormat(localeTag(), {
    day: 'numeric', month: 'short',
  }).format(new Date(ms));
}

// ---------------------------------------------------------------------------
// Backend-owned display strings (translated by ID or exact Turkish value).
// The Turkish source of truth stays in Go / the shell script; these tables
// only carry the English renderings. Coverage is enforced by i18n.test.mjs.
// ---------------------------------------------------------------------------

const STEP_LABELS_EN = {
  apt: 'APT package cache',
  journal: 'systemd journals older than 14 days',
  tmpfiles: 'Expired temporary files',
  npm: 'npm download cache',
  docker: 'Unused Docker images and build cache',
  pip: 'pip and uv package caches',
  pycache: 'Python __pycache__ directories',
  cache: 'Regenerable user caches',
  crash: 'Crash reports',
  coredump: 'Core dumps',
  oldlogs: 'Old (rotated) log files',
  aptlists: 'APT package lists',
  browsercache: 'Browser caches',
  dup: 'Identical files',
  big: 'Large files',
};

const CATEGORY_LABELS_EN = {
  belgeler: 'Documents',
  gorseller: 'Images',
  arsivler: 'Archives',
  video: 'Video',
  diger: 'Other',
};

const SHORTCUT_LABELS_EN = {
  home: 'Home',
  indirilenler: 'Downloads',
  belgeler: 'Documents',
  masaustu: 'Desktop',
  gorseller: 'Images',
  muzik: 'Music',
  videolar: 'Videos',
  genel: 'Public',
  onbellek: 'Cache',
  yapilandirma: 'Configuration',
  yerel: 'Local data',
};

const SCHEDULED_TASK_LABELS_EN = {
  'cop-kutusu': 'Trash cleanup',
  envanter: 'Smart inventory',
  'haftalik-temizlik': 'Weekly low-risk cleanup',
  kesif: 'Scheduled discovery',
};

const SPOT_LABELS_EN = {
  'Çekirdek dökümleri (crash core)': 'Core dumps (crashes)',
  'Docker imajları, konteynerleri ve build cache': 'Docker images, containers and build cache',
  'systemd günlükleri (kalıcı + geçici)': 'systemd journals (persistent + temporary)',
  'APT paket önbelleği': 'APT package cache',
  'APT paket listeleri': 'APT package lists',
  'Flatpak uygulamaları ve depoları': 'Flatpak apps and repositories',
  'Süresi dolmuş geçici dosyalar': 'Expired temporary files',
  'Eski günlük dosyaları (rotasyonlu, journald hariç)': 'Old log files (rotated, excluding journald)',
  'Küçük resim önbelleği': 'Thumbnail cache',
  'Yazı tipi önbelleği': 'Font cache',
  'Gölgelendirici (shader) önbelleği': 'Shader cache',
  'Go derleme önbelleği': 'Go build cache',
  'pip indirme önbelleği': 'pip download cache',
  'uv indirme önbelleği': 'uv download cache',
  'Firefox önbellekleri': 'Firefox caches',
  'Chromium önbellekleri': 'Chromium caches',
  'Chrome önbellekleri': 'Chrome caches',
  'Brave önbellekleri': 'Brave caches',
  'Edge önbellekleri': 'Edge caches',
  'Vivaldi önbellekleri': 'Vivaldi caches',
  'Geçici dosyalar': 'Temporary files',
  'NPM indirme önbelleği': 'npm download cache',
  'Masaüstü çöp kutusu': 'Desktop trash box',
  'Çökme raporları': 'Crash reports',
  'Snap paket revizyonları': 'Snap package revisions',
  'Podman depolama (kök kullanıcısız)': 'Podman storage (rootless)',
  'Sanal makine diskleri (libvirt)': 'Virtual machine disks (libvirt)',
  'Listede olmayan büyük dizin': 'Large directory not in the list',
};

const SPOT_HINTS_EN = {
  'betik adımı: coredump; üst sınır için coredump.conf MaxUse/KeepFree': 'script step: coredump; cap it with coredump.conf MaxUse/KeepFree',
  "docker image prune -a; betik kullanılmayan imajları siler (DOCKER_KORU_IMAJLAR hariç), build cache'in tamamını temizler": "docker image prune -a; the script deletes unused images (except DOCKER_KORU_IMAJLAR) and clears the whole build cache",
  'betik adımı: journal': 'script step: journal',
  'betik adımı: apt': 'script step: apt',
  'betik adımı: aptlists': 'script step: aptlists',
  'flatpak uninstall --unused': 'flatpak uninstall --unused',
  'betik adımı: tmpfiles': 'script step: tmpfiles',
  'betik adımı: oldlogs': 'script step: oldlogs',
  'betik adımı: cache': 'script step: cache',
  'betik adımı: pip': 'script step: pip',
  'betik adımı: crash': 'script step: crash',
  'betik adımı: browsercache': 'script step: browsercache',
  'betik adımı: npm': 'script step: npm',
  'elle boşalt': 'Empty manually',
  'snap list --all ile eski revizyonları gör': 'See old revisions with snap list --all',
  'podman system prune': 'podman system prune',
  'kullanılmayanları virt-manager ya da virsh üzerinden sil': 'Remove unused ones via virt-manager or virsh',
  'listede yok; elle temizlenir — silmeden önce içeriğe bak': 'not in the list; cleaned manually — check the contents before deleting',
};

const LOG_LABELS_EN = {
  'plan': 'plan',
  'plan oluşturuldu': 'plan created',
  'plan oluşturulamadı': 'plan creation failed',
  'uygulama': 'apply',
  'dry-run': 'dry-run',
  'sistem taraması': 'system scan',
  'paketler': 'packages',
  'paket taraması': 'package scan',
  'envanter': 'inventory',
  'temizlik': 'cleanup',
  'genel': 'general',
};

const DOCTOR_LEVELS_EN = {OK: 'OK', UYARI: 'WARNING', BILGI: 'INFO'};

// Plan signal tokens (backend vocabulary; see app_plan_signals.go and the
// trailing-newline contract in the parity test). Only the rendering changes.
const SIGNAL_TOKENS_EN = {
  'sistem': 'system',
  'sistemle-ilgisiz': 'unrelated to the system',
  'dış': 'external',
  'ev': 'home',
  'önbellek': 'cache',
  'indirme': 'downloads',
  'proje': 'project',
  'kullanıcı yükleme': 'user upload',
  'paket izi': 'package trace',
  'aynı klasör': 'same folder',
  'hardlink': 'hardlink',
  'başka sahip': 'other owner',
  'yetki yok': 'no write permission',
  'yeniden indirilebilir olabilir': 'may be re-downloadable',
};

const RECOMMENDATIONS_EN = {
  'sistem yolu — temizleme önerilmez': 'system path — cleaning not recommended',
  'yetki gerekli — silmeden önce incele': 'permission needed — inspect before deleting',
  'aynı klasörde çokluk — kopya temizliği önerilir': 'multiple copies in the same folder — copy cleanup suggested',
  'kullanıcı yüklemesi / yeniden indirilebilir — silinebilir': 'user upload / re-downloadable — can be deleted',
  'sistemle etkileşimi olmayan — yer kaplayan silinebilir': 'unrelated to the system — space-consuming, can be deleted',
  'proje dosyası — yedeklemeden silme': 'project file — do not delete without a backup',
  'incele — öneri belirsiz': 'inspect — no clear recommendation',
};

function enOnly(table, key, fallback) {
  if (currentLocale !== 'en') return fallback;
  return table[key] ?? fallback;
}

export function stepLabel(id, fallback) {
  return enOnly(STEP_LABELS_EN, id, fallback ?? id);
}

export function categoryLabel(id, fallback) {
  return enOnly(CATEGORY_LABELS_EN, id, fallback ?? id);
}

export function shortcutLabel(id, fallback) {
  return enOnly(SHORTCUT_LABELS_EN, id, fallback ?? id);
}

export function scheduledTaskLabel(id, fallback) {
  return enOnly(SCHEDULED_TASK_LABELS_EN, id, fallback ?? id);
}

export function spotLabel(text) {
  const s = String(text ?? '');
  return enOnly(SPOT_LABELS_EN, s, s);
}

export function spotHint(text) {
  const s = String(text ?? '');
  return enOnly(SPOT_HINTS_EN, s, s);
}

export function logLabel(label) {
  const s = String(label ?? '');
  return enOnly(LOG_LABELS_EN, s, s);
}

export function doctorLevel(level) {
  const s = String(level ?? '');
  return enOnly(DOCTOR_LEVELS_EN, s, s);
}

// Inventory file labels come from the inventory script (korumali / cache /
// cop / sparse / eski-Ng). They stay Turkish in the data; translate here.
export function inventoryLabel(text) {
  const s = String(text ?? '');
  if (currentLocale !== 'en') return s;
  const m = /^eski-(\d+)g$/.exec(s);
  if (m) return `old-${m[1]}d`;
  const table = {korumali: 'protected', cache: 'cache', cop: 'trash', sparse: 'sparse'};
  return table[s] ?? s;
}

// Translate one backend plan-signal string token by token. Tokens that are
// unknown (future vocabulary) pass through unchanged rather than vanishing.
export function translateSignalText(text) {
  const s = String(text ?? '');
  if (!s || currentLocale !== 'en') return s;
  return s.split(' · ').map((token) => {
    if (SIGNAL_TOKENS_EN[token]) return SIGNAL_TOKENS_EN[token];
    let m = /^yaş (\d+)g$/.exec(token);
    if (m) return `age ${m[1]}d`;
    m = /^erişim (\d+)g$/.exec(token);
    if (m) return `accessed ${m[1]}d`;
    m = /^(\d+) kopya$/.exec(token);
    if (m) return m[1] === '1' ? '1 copy' : `${m[1]} copies`;
    m = /^(\d+) aynı boyutta aday$/.exec(token);
    if (m) return m[1] === '1' ? '1 same-size candidate' : `${m[1]} same-size candidates`;
    return token;
  }).join(' · ');
}

export function translateRecommendation(text) {
  const s = String(text ?? '');
  if (!s || currentLocale !== 'en') return s;
  return RECOMMENDATIONS_EN[s] ?? s;
}

// Known Go error messages that the UI surfaces verbatim (status lines, the
// folder-browser error box). Prefix-matched so suffix detail survives.
const KNOWN_MESSAGE_PREFIXES_EN = [
  ['işlem iptal edildi', 'operation cancelled'],
  ['betik zaman aşımına uğradı', 'script timed out'],
  ['Zamanlanmış görevler yalnızca Linux systemd ortamında izlenebilir.', 'Scheduled tasks can only be listed in a Linux systemd environment.'],
  ['Uygulanacak plan yok. Önce plan oluşturun.', 'No plan to apply. Create a plan first.'],
  ['Bekleyen plan dosyası bulunamadı; planı yeniden oluşturun.', 'No pending plan file found; create the plan again.'],
  ['Plana alınacak geçerli dosya ya da klasör yok.', 'No valid file or folder to add to the plan.'],
  ['kaldırılacak paket yok', 'no packages to remove'],
  ['kaldırılacak uygulama yok', 'no applications to remove'],
];

export function translateKnownMessage(text) {
  const s = String(text ?? '');
  if (!s || currentLocale !== 'en') return s;
  for (const [prefix, replacement] of KNOWN_MESSAGE_PREFIXES_EN) {
    if (s.startsWith(prefix)) return replacement + s.slice(prefix.length);
  }
  return s;
}

// Exported for the coverage test (backend label completeness).
export const BACKEND_LABEL_TABLES = {
  stepsEn: STEP_LABELS_EN,
  categoriesEn: CATEGORY_LABELS_EN,
  shortcutsEn: SHORTCUT_LABELS_EN,
  scheduledTasksEn: SCHEDULED_TASK_LABELS_EN,
  spotLabelsEn: SPOT_LABELS_EN,
  spotHintsEn: SPOT_HINTS_EN,
  recommendationsEn: RECOMMENDATIONS_EN,
  signalTokensEn: SIGNAL_TOKENS_EN,
};

// ---------------------------------------------------------------------------
// Dictionaries. Turkish is the authoring language; every key must exist in
// both. English plural forms use '.one' / '.other' suffixes (see plural()).
// ---------------------------------------------------------------------------

export const MESSAGES = {
  tr: {
    'app.title': 'Güvenli Temizlik',
    'app.subtitle': 'Ölç → planla → gözden geçir → uygula. Silme yalnızca onaylı plandan olur.',
    'app.language': 'Dil',
    'app.homeWaiting': 'Ev · ölçüm bekleniyor',
    'app.ready': 'Hazır',
    'app.readyTitle': 'Hazır. Hiçbir dosya silinmez.',
    'app.retry': 'Yeniden dene',

    'tab.cleanup': 'Temizlik',
    'tab.inventory': 'Envanter',
    'tab.scan': 'Tarama',
    'tab.system': 'Sistem',
    'tabs.aria': 'Bölümler',
    'inv.subtabsAria': 'Envanter alt bölümleri',
    'scan.subtabsAria': 'Tarama alt bölümleri',
    'invTab.summary': 'Özet',
    'invTab.growing': 'Büyüyenler',
    'invTab.files': 'Dosyalar',
    'invTab.folders': 'Klasörler',
    'scanTab.explore': 'Keşif',
    'scanTab.apps': 'Uygulamalar',

    'steps.lastRunOk': 'Son koşum {when}: başarılı',
    'steps.lastRunError': 'Son koşum {when}: hata',
    'steps.lastRunSkipped': 'Son koşum {when}: atlandı',
    'steps.lastRunInterrupted': 'Son koşum {when}: kesildi (sonuçsuz)',
    'steps.title': 'Temizlik adımları',
    'steps.note': 'Sistem adımları doğrudan, dosya adımları plan ile çalışır',
    'steps.selectAll': 'Tümünü seç',
    'steps.selectNone': 'Hiçbirini seçme',
    'steps.hint': 'Plan/uygula yalnızca dosya adımlarını (<code>dup</code>, <code>big</code>) kapsar. APT, günlük, npm gibi sistem adımları uçbirimdeki betikle çalıştırılır; Dry-Run hepsini raporlar.',
    'steps.tagPlan': 'PLAN İLE',
    'steps.tagSystem': 'SİSTEM',
    'steps.loadError': 'Adımlar yüklenemedi.',
    'cats.title': 'Kategoriler',
    'cats.noteDim': 'yalnızca dup / big için — dosya adımı seçince etkinleşir',
    'cats.noteOn': 'yalnızca dup / big için — etkin',
    'results.title': 'Sonuçlar',
    'results.note': 'ölçüm hiçbir şeyi silmez — özet kartları ve ham günlük',
    'results.empty': 'Henüz sonuç yok. Plan oluşturursanız özeti burada görünür; envanter ve tarama sonuçları ilgili sekmelerdedir.',

    'inv.title': 'Hatırlanan envanter',
    'inv.note': 'betiğin sakladığı son ölçüm — yeni tarama yapmadan disk özeti; taze ölçüm burayı günceller',
    'inv.loading': 'Hatırlanan envanter yükleniyor…',
    'inv.emptyNoMeasure': 'Henüz envanter ölçümü yok. Aşağıdan Envanter düğmesiyle ölçüm yapın.',
    'inv.empty': 'Henüz envanter ölçümü yok.',
    'inv.dirsTitle': 'Dizin özeti',
    'inv.dirsNote': 'nerede yer kaplıyor; satıra tıklayınca ayrıntı ve kopyalama',
    'inv.growingTitle': 'Büyüyen dosyalar',
    'inv.growingNote': 'önceki görüntüye göre büyüyenler — seçip plana alabilirsiniz',
    'inv.filesTitle': 'Büyük dosyalar ve silinmiş-açık',
    'inv.filesNote': 'büyük dosyalar izlenir; silinmiş-açık alan süreç kapanınca boşalır',
    'inv.folderTitle': 'Klasör gezgini',
    'inv.folderNote': 'ev altı klasörleri incelenir; seçtikleriniz önce plana alınır, silme yalnızca onaydan sonra yapılır',

    'folder.shortcutsAria': 'Hızlı klasörler',
    'folder.crumbsAria': 'Yol',
    'folder.searchLabel': 'Klasörde ara',
    'folder.searchPlaceholder': 'Bu klasörde ara…',
    'folder.sortLabel': 'Sırala',
    'folder.sortName': 'Ad (klasör önce)',
    'folder.sortSize': 'Boyut (büyükten)',
    'folder.up': 'Üst klasör',
    'folder.planIdle': 'Seçilenleri plana al',
    'folder.planSelectedCount': 'Seçilen {count} öğeyi plana al',
    'folder.planSelectedCount.one': 'Seçilen {count} öğeyi plana al',
    'folder.planSelectedCount.other': 'Seçilen {count} öğeyi plana al',
    'folder.openOs': 'Sistemde aç',
    'folder.loading': 'Klasör yükleniyor…',
    'folder.loadingShort': 'Yükleniyor…',
    'folder.home': 'Ev',
    'folder.metaDirs': '{count} klasör',
    'folder.metaDirs.one': '{count} klasör',
    'folder.metaDirs.other': '{count} klasör',
    'folder.filterNote': 'süzme: “{q}” → {n}',
    'folder.truncatedNote': 'ilk 500 girdi gösteriliyor',
    'folder.warningsNote': '{count} uyarı',
    'folder.warningsNote.one': '{count} uyarı',
    'folder.warningsNote.other': '{count} uyarı',
    'folder.typeSymlink': 'sembolik bağlantı',
    'folder.typeDir': 'klasör',
    'folder.typeFile': 'dosya',
    'folder.open': 'Aç',
    'folder.openSystemTitle': 'Sistem dosya yöneticisinde aç',
    'folder.pickAria': '{name} seç',
    'folder.emptyFiltered': 'Süzmeye uyan girdi yok.',
    'folder.emptyDir': 'Klasör boş.',

    'scanPanel.title': 'Sistem keşfi',
    'scanPanel.note': 'büyüyen kaynaklar önce gösterilir; “Temizle” önce dry-run yapar',
    'scanPanel.empty': 'Henüz tarama sonucu yok. Aşağıdan Sistem Tara düğmesiyle ölçüm yapın.',
    'scanPanel.appsTitle': 'Harici uygulamalar',
    'scanPanel.appsNote': 'elle ya da harici kaynaktan yüklenenler — seçimle kaldırmaya hazır tutulur',
    'scanPanel.appsLoading': 'Paketler taranıyor…',
    'scanPanel.systemTitle': 'Sistem profili ve sağlık',
    'scanPanel.systemNote': 'anlık ölçüm, hiçbir şeyi değiştirmez',
    'scanPanel.profileLoading': 'Sistem profili yükleniyor…',
    'scanPanel.healthLoading': 'Sağlık denetimi yükleniyor…',
    'scanPanel.scheduledLoading': 'Zamanlanmış görevler yükleniyor…',
    'scanPanel.settingsTitle': 'Ayarlar ve çöp',
    'scanPanel.settingsNote': 'eşikler yapılandırmaya yazılır; çöp kutusu ayrı yönetilir',
    'scanPanel.kesifLoading': 'Keşif eşikleri yükleniyor…',
    'scanPanel.trashLoading': 'Çöp kutusu durumu yükleniyor…',

    'act.scan': 'Sistem Tara',
    'act.cancel': 'İptal',
    'act.inventory': 'Envanter',
    'act.applyNoteNone': 'Uygula için önce plan oluşturun',
    'act.applyNoteReady': 'plan bekliyor — silinen her yol yeniden doğrulanır',
    'act.dryrun': 'Dry-Run',
    'act.plan': 'Plan Oluştur',
    'act.apply': 'Uygula',

    'drawer.title': 'Çıktı günlüğü',
    'drawer.empty': 'Çıktı burada görünecek...',
    'drawer.noOutputYet': 'henüz çıktı yok',
    'drawer.lastOp': 'son işlem: {label} · {lines} satır',
    'drawer.lastOp.one': 'son işlem: {label} · {lines} satır',
    'drawer.lastOp.other': 'son işlem: {label} · {lines} satır',
    'drawer.copy': 'Kopyala',
    'drawer.clear': 'Temizle',
    'drawer.searchPh': 'Günlükte ara…',
    'drawer.searchAria': 'Günlük arama',
    'drawer.errorsOnly': 'Yalnızca hata/uyarı',
    'drawer.linesShown': '{shown}/{total} satır',
    'log.copied': 'Kopyalandı ✓',
    'log.copiedMsg': 'Çıktı panoya kopyalandı.',
    'log.copyUnsupported': 'Kopyalama desteklenmiyor; günlüğü seçip kopyalayın.',
    'log.emptyOutput': '(Boş çıktı)',
    'log.noOutputParen': '(çıktı yok)',

    'modal.planTitle': 'Temizliği uygula?',
    'modal.planDesc': 'Plandaki dosyalar kalıcı olarak silinecek. Bu işlem geri alınamaz.',
    'modal.planWarn': 'Her yol silinmeden hemen önce yeniden doğrulanır; plandan sonra değişen ya da silinmiş dosyalar atlanır.',
    'modal.cancel': 'Vazgeç',
    'modal.confirmApply': 'Onayla ve uygula',

    'semantics.redownloadable': 'YENİDEN İNDİRİLİR',
    'semantics.realDelete': 'GERÇEK SİLME',
    'semantics.commandRemove': 'KOMUTLA KALDIRMA',
    'semantics.userFile': 'KULLANICI DOSYASI',
    'semantics.neverTouch': 'ASLA DOKUNULMAZ',
    'semantics.userFileTitle': 'Varsayılan kalıcı silme (geri indirilemez); çöp kutusu açıksa geçici karantina uygulanır.',
    'semantics.neverTouchTitle': 'Korunan yollar ölçülür ama silinmez.',

    'common.files': '{count} dosya',
    'common.files.one': '{count} dosya',
    'common.files.other': '{count} dosya',
    'common.dirs': '{count} dizin',
    'common.dirs.one': '{count} dizin',
    'common.dirs.other': '{count} dizin',
    'common.unmeasured': 'ölçülemedi',
    'common.partialSize': '{size} (kısmi)',

    'status.busyDefault': 'Meşgul: başka bir temizlik işlemi sürüyor. Kilit serbest kalınca yeniden deneyin.',
    'status.planRestored': 'Yarım kalan plan geri yüklendi: {detail}. “Uygula” kaldığı yerden devam eder; silinmiş dosyalar atlanır.',
    'status.selectStep': 'En az bir adım seçmelisiniz.',
    'status.planFileStepsOnly': 'Plan yalnızca dosya adımlarını kapsar (dup, big). Sistem adımları için Dry-Run kullanın.',
    'status.planPreparing': 'Plan hazırlanıyor... hiçbir dosya silinmez',
    'status.waiting': 'Bekleyin...',
    'status.planEmpty': 'Planda dosya yok; uygulanacak bir şey bulunamadı.',
    'status.planEmptyGeneric': 'Planda öğe yok.',
    'status.pressApply': 'Uygulamak için “Uygula”ya basın.',
    'status.planFailed': 'Plan oluşturulamadı: {error}',
    'status.applying': 'Temizlik uygulanıyor...',
    'status.applyDone': 'Uygulama tamamlandı. Ayrıntılar çıktı günlüğünde.',
    'status.applyInterrupted': 'Uygulama yarıda kaldı. Plan korundu: “Uygula” ile kaldığı yerden devam edebilirsiniz.',
    'status.applyBusy': 'Meşgul: başka işlem kilidi tutuyor. Plan korundu; kilit kalkınca “Uygula” ile yeniden deneyin.',
    'status.dryRunRunning': 'Dry-run çalışıyor ({count} adım)... dosya silinmez',
    'status.dryRunDone': 'Dry-run tamamlandı. Hiçbir dosya silinmedi.',
    'status.genericFailure': 'Hata oluştu (günlüğe bakın)',
    'status.stepChanged': 'Adım seçimi değişti. Planı yeniden oluşturun.',
    'status.cancelled': 'İptal edildi. Hiçbir dosya silinmedi.',
    'status.pathCopied': 'Yol kopyalandı.',
    'status.pathCopyFailed': 'Yol kopyalanamadı.',
    'status.folderOpenFailed': 'Klasör açılamadı: {error}',
    'status.folderOpened': 'Sistem dosya yöneticisinde açıldı.',
    'status.folderOpenOsOk': 'Klasör sistem dosya yöneticisinde açıldı.',
    'status.openFailedShort': 'Açılamadı: {error}',
    'status.spotDryRunning': 'Dry-run: {step}...',
    'status.spotDryDone': 'Dry-run tamamlandı: {step}.',
    'status.spotDryFailed': 'Dry-run başarısız (günlüğe bakın).',
    'confirm.spotTitle': 'Temizlik adımını çalıştır?',
    'confirm.spotDesc': '“{step}” adımı gerçekten çalıştırılsın mı? Bu işlem geri alınamaz.',
    'confirm.spotWarn': 'Önce dry-run çıktısı gösterildi; gerçek çalıştırmada adım kendi güvenlik kontrollerini yapar.',
    'confirm.spotLineLoc': 'Konum: {path}',
    'confirm.spotLineSize': 'Ölçülen: {size}',
    'confirm.run': 'Çalıştır',
    'status.spotRunning': '{step} çalıştırılıyor...',
    'status.spotRefreshFailed': ' Boyut tazelemesi başarısız: listedeki değerler temizlik öncesi hâlini gösterebilir.',
    'status.spotDone': '{step} tamamlandı.{refreshNote}',
    'status.stepFailed': 'Adım başarısız (günlüğe bakın).',
    'status.scanRunning': 'Sistem taranıyor… {sec} sn{detail} · hiçbir dosya silinmez',
    'status.scanDone': 'Tarama tamamlandı ({sec} sn): {count} konum, ölçülen toplam {bytes}. Hiçbir dosya silinmedi.',
    'status.scanCancelled': 'Tarama iptal edildi. Hiçbir dosya silinmedi.',
    'status.scanFailed': 'Sistem taraması yapılamadı (günlüğe bakın).',
    'status.invRunning': 'Envanter çıkarılıyor… {sec} sn · hiçbir dosya silinmez',
    'status.invDone': 'Envanter tamamlandı ({sec} sn): {count} izlenen dosya, diskte {bytes}.{partialNote}',
    'status.invPartialNote': ' Tarama kısmi (süre aşımı); toplamlar eksik olabilir.',
    'status.invCancelled': 'Envanter taraması iptal edildi. Hiçbir dosya silinmez.',
    'status.invFailed': 'Envanter çıkarılamadı (günlüğe bakın).',
    'status.trashEmptying': 'Çöp kutusu boşaltılıyor...',
    'status.trashEmptied': 'Çöp kutusu boşaltıldı. Makbuz çıktı günlüğünde.',
    'status.trashEmptyFailed': 'Çöp kutusu boşaltılamadı (günlüğe bakın).',

    'plan.readyTitle': '📋 Plan hazır',
    'plan.readyWhen': 'uygulama her yolu silmeden önce yeniden doğrular',
    'plan.moreFiles': '+{count} dosya daha — onay penceresinde listelenir',
    'plan.moreFiles.one': '+{count} dosya daha — onay penceresinde listelenir',
    'plan.moreFiles.other': '+{count} dosya daha — onay penceresinde listelenir',
    'plan.pathsLimited': 'Dosya yolları özet için sınırlı; onay penceresinde görünür.',
    'plan.filterPlaceholder': 'Yolda ara…',
    'plan.filterAria': 'Plan dosyalarında ara',
    'plan.showingPaths': '{count} yol gösteriliyor',
    'plan.showingPaths.one': '{count} yol gösteriliyor',
    'plan.showingPaths.other': '{count} yol gösteriliyor',
    'plan.diffChip': 'önceki plana göre +{added} yeni · -{removed} çıkan · {changed} değişen',
    'plan.missingChip': '{count} dosya artık yok (atlandı)',
    'plan.missingChip.one': '{count} dosya artık yok (atlandı)',
    'plan.missingChip.other': '{count} dosya artık yok (atlandı)',
    'plan.dirChip': '{count} dizin (boşalınca kaldırılır)',
    'plan.dirChip.one': '{count} dizin (boşalınca kaldırılır)',
    'plan.dirChip.other': '{count} dizin (boşalınca kaldırılır)',
    'plan.lifecycle': 'durum: {status} · {runs}. koşu ({lastRun}) · silinen {deleted} · eski {stale} · atlanan {skipped}',
    'plan.lifecycleFailed': ' · hatalı {failed}',
    'plan.journalSummary': 'İşlem günlüğü (kesinti/son koşu)',
    'plan.cardNote': '“Uygula”ya bastığınızda onay penceresi açılır; dosyaları ve dizinleri tek tek hariç tutabilirsiniz.',
    'plan.summaryText': 'Plan hazır: {files} dosya, {bytes}.',
    'plan.summaryDirs': '{count} seçili dizin dosyalar silinince boşsa kaldırılır.',
    'plan.summaryDirs.one': '{count} seçili dizin dosyalar silinince boşsa kaldırılır.',
    'plan.summaryDirs.other': '{count} seçili dizin dosyalar silinince boşsa kaldırılır.',
    'plan.summaryMissing': '{count} dosya artık yok ve atlandı.',
    'plan.summaryMissing.one': '{count} dosya artık yok ve atlandı.',
    'plan.summaryMissing.other': '{count} dosya artık yok ve atlandı.',
    'plan.summaryDiff': 'Önceki plana göre {added} yeni, {removed} çıkan, {changed} boyutu değişen dosya.',
    'plan.confirmDirsTitle': 'Seçili dizinler — dosyalar silinince boşsa kaldırılır',
    'plan.moreDirs': '+{count} dizin daha…',
    'plan.moreDirs.one': '+{count} dizin daha…',
    'plan.moreDirs.other': '+{count} dizin daha…',
    'plan.moreFilesShort': '+{count} dosya daha…',
    'plan.moreFilesShort.one': '+{count} dosya daha…',
    'plan.moreFilesShort.other': '+{count} dosya daha…',
    'plan.pathFilterPlaceholder': 'Yolda ara...',
    'plan.recommendationTitle': 'Öneri',
    'plan.emptyFromFolder': 'Planda öğe yok; seçilenler artık bulunamadı.',
    'plan.imagesEmptyMsg': 'Plana eklemek için AppImage seçin.',
    'plan.imagesNotFound': 'Planda dosya yok; seçilen AppImage bulunamadı.',
    'plan.growersNotFound': 'Planda dosya yok; seçilen dosyalar artık bulunamadı.',

    'receipt.title': '🧾 Silme makbuzu',
    'receipt.lastOp': 'son işlem',

    'scan.title': '🔍 Sistem taraması',
    'scan.lastScan': 'son tarama: {date} · ',
    'scan.whenSuffix': 'ölçüm silmez; “Temizle” önce dry-run gösterir',
    'scan.prevNote': ' · farklar önceki taramaya göre ({date})',
    'scan.locations': '{count} konum',
    'scan.locations.one': '{count} konum',
    'scan.locations.other': '{count} konum',
    'scan.growingBadge': '{count} büyüyen',
    'scan.growingBadge.one': '{count} büyüyen',
    'scan.growingBadge.other': '{count} büyüyen',
    'scan.partialWarn': 'DİKKAT: ek tarama tamamlanamadı (süre aşımı ya da okuma hatası); listede olmayan büyük dizinler eksik olabilir.',
    'scan.grewSince': 'Son taramaya göre büyüyenler:',
    'scan.moreGrowing': '(+{count} daha)',
    'scan.clickDetail': 'Ayrıntı ve silme/temizlik için satıra tıklayın.',
    'scan.noGrowth': 'Son taramaya göre belirgin büyüme yok.',
    'scan.clean': 'Temizle',
    'scan.folder': 'Klasör',
    'scan.copy': 'Kopyala',
    'scan.cleanDryrun': 'Temizle (önce dry-run)',
    'scan.openFolder': 'Klasörü aç',
    'scan.copyPath': 'Yolu kopyala',
    'scan.reasonSudo': 'kök yetkisiyle ölçüldü',
    'scan.reasonDenied': 'yetki yok: okunamıyor',
    'scan.reasonError': 'ölçüm başarısız',
    'scan.reasonPartial': 'kısmi ölçüm',
    'scan.trendTitle': 'Son {count} taramanın eğilimi',
    'scan.trendWord': 'eğilim',
    'scan.noPrev': 'önceki tarama yok / karşılaştırılamaz',
    'scan.trendOf': '(son {count} tarama)',
    'scan.noHistory': 'yeterli geçmiş yok',
    'scan.detailAria': '{path} ayrıntısı',
    'scan.fPath': 'Yol',
    'scan.fSource': 'Kaynak',
    'scan.fSize': 'Boyut',
    'scan.fChange': 'Değişim',
    'scan.fTrend': 'Eğilim',
    'scan.fStatus': 'Durum',
    'scan.fNote': 'Not',
    'scan.fHint': 'İpucu',
    'scan.sudoSuffix': '(sudo ile ölçüldü)',

    'pkg.title': '📦 Harici uygulamalar',
    'pkg.when': 'apt purge yapılandırmayı da siler; seçim yapıp kaldırın ya da simüle edin',
    'pkg.records': '{count} kayıt',
    'pkg.records.one': '{count} kayıt',
    'pkg.records.other': '{count} kayıt',
    'pkg.empty': 'Elle ya da harici kaynaktan yüklenmiş uygulama bulunamadı.',
    'pkg.sim': 'Simülasyon (apt)',
    'pkg.remove': 'Seçilenleri kaldır',
    'pkg.arm': 'Emin misiniz? Onay için tekrar basın',
    'pkg.note': '★ elle kurulmuş (apt-mark). Kaynak sınıflandırması apt politika tablosundan tahmin edilir; kaldırma bağımlılıkları apt ile çözer, sudo isteyebilir. AppImage dosyası doğrudan silinmez: seçip kaldırsanız bile silme planına eklenir — Temizlik sekmesinde Uygula’ya basınca silinir.',
    'pkg.versions': '({count} sürüm)',
    'pkg.versions.one': '({count} sürüm)',
    'pkg.versions.other': '({count} sürüm)',
    'pkg.addOldVersions': 'Eski sürümleri plana ekle',
    'pkg.oldVersionSuffix': ' · eski sürüm',
    'pkg.localDeb': 'Yerel .deb',
    'pkg.thirdParty': 'Üçüncü taraf',
    'pkg.residual': 'Artık yapılandırma (rc)',
    'status.pkgScanning': 'Paketler taranıyor…',
    'pkg.scanFailed': 'Paket taraması yapılamadı.',
    'status.pkgScanFailedMsg': 'Paket taraması yapılamadı (Paketler sekmesine bakın).',
    'status.pkgSimSelect': 'Simülasyon için apt paketi seçin.',
    'status.pkgSimRunning': 'Simülasyon çalışıyor... hiçbir şey silinmez',
    'status.pkgSimDone': 'Simülasyon tamamlandı; hiçbir şey silinmedi.',
    'status.pkgSimFailed': 'Simülasyon başarısız (günlüğe bakın).',

    'pkgRemove.none': 'Kaldırmak için en az bir paket/uygulama ya da AppImage seçin.',
    'pkgRemove.running': 'Kaldırma çalışıyor...',
    'pkgRemove.failed': 'Kaldırma tamamlanamadı (günlüğe bakın).',
    'pkgRemove.failedImages': " Seçilen AppImage'lar plana eklenmedi; yeniden deneyin.",
    'pkgRemove.busy': 'Meşgul: başka işlem kilidi tuttu. Kaldırma kısmen uygulanmış olabilir; günlüğü kontrol edip kilit kalkınca yeniden deneyin.',
    'pkgRemove.done': 'Seçilen uygulamalar kaldırıldı.',

    'profile.failed': 'Sistem profili okunamadı.',
    'profile.title': '🖥 Çalışan sistem',
    'profile.when': 'anlık tanıma · ölçüm hiçbir şeyi değiştirmez',
    'profile.kernel': 'çekirdek',
    'profile.cores': ' · {count} çekirdek',
    'profile.cores.one': ' · {count} çekirdek',
    'profile.cores.other': ' · {count} çekirdek',
    'profile.ramFree': ' (boşta {size})',

    'sched.title': '⏱ Zamanlanmış görevler',
    'sched.when': 'systemd user zamanlayıcıları',
    'sched.refresh': 'Yenile',
    'sched.none': 'Zamanlanmış görev bulunamadı.',
    'sched.unavailable': 'systemd --user bilgisi alınamadı.',
    'sched.failed': 'Zamanlanmış görev bilgisi alınamadı.',
    'sched.notInstalled': 'Görev servisi kurulu değil',
    'sched.runningNow': 'Şu anda çalışıyor',
    'sched.lastFailed': 'Son çalışma başarısız',
    'sched.codeSuffix': ' · kod {code}',
    'sched.notRunYet': 'Henüz çalışmadı',
    'sched.lastOk': 'Son çalışma başarılı',
    'sched.unknown': 'Sonuç bilinmiyor',
    'sched.timerMissing': 'Zamanlayıcı kurulu değil',
    'sched.timerActive': 'Zamanlayıcı etkin',
    'sched.timerEnabledInactive': 'Açık, ancak şu an etkin değil',
    'sched.timerDisabled': 'Zamanlayıcı devre dışı',
    'sched.startedAt': 'Başlangıç',
    'sched.lastRun': 'Son çalışma',
    'sched.nextRun': 'Sonraki',
    'sched.enable': 'Etkinleştir',
    'sched.disable': 'Devre dışı bırak',
    'sched.install': 'Kur',
    'sched.uninstall': 'Kaldır',
    'sched.confirmUninstall': 'Emin misiniz? Tekrar tıklayın',
    'sched.busy': 'İşleniyor…',
    'sched.doneEnabled': 'Zamanlanmış görev etkinleştirildi',
    'sched.doneDisabled': 'Zamanlanmış görev devre dışı bırakıldı',
    'sched.doneInstalled': 'Zamanlanmış görev kuruldu ve etkinleştirildi',
    'sched.doneUninstalled': 'Zamanlanmış görev kaldırıldı',
    'sched.actionFailed': 'Görev işlemi başarısız: {error}',
    'sched.defaultLabel': 'Zamanlanmış görev',

    'kesif.title': '📈 Keşif büyüme uyarısı eşikleri',
    'kesif.when': 'zamanlanan keşif karşılaştırması · dosyaya kaydedilir',
    'kesif.gibLabel': 'Büyüme eşiği (GiB)',
    'kesif.pctLabel': 'Yüzde eşiği (%)',
    'kesif.save': 'Kaydet',
    'kesif.envNote': 'KESIF_ALERT_BYTES / KESIF_ALERT_PCT ortam değişkeni tanımlı: zamanlanan keşif yapılandırma yerine ortam değerini kullanır.',
    'kesif.configPath': 'Yapılandırma dosyası:',
    'kesif.failed': 'Keşif eşikleri okunamadı.',
    'kesif.invalid': 'Geçersiz değer: GiB en az 0, yüzde 0-100 olmalı.',
    'kesif.saved': 'Kaydedildi; zamanlanan keşif bir sonraki çalışmada kullanır.',
    'kesif.saveFailed': 'Kaydedilemedi: {error}',

    'trash.title': '🗑️ Çöp kutusu',
    'trash.when': 'yer hesabı · geri alınabilir silmeler',
    'trash.failed': 'Çöp kutusu durumu okunamadı.',
    'trash.kept': 'Tutulan alan:',
    'trash.bytesSuffix': '({n} bayt)',
    'trash.sessions': 'Bekleyen oturum:',
    'trash.oldest': 'En eski kayıt:',
    'trash.oldestAgo': '({days} gün önce, {date})',
    'trash.oldestAgo.one': '({days} gün önce, {date})',
    'trash.oldestAgo.other': '({days} gün önce, {date})',
    'trash.none': 'yok',
    'trash.retentionLine': 'Saklama: {retention} gün · azami boyut: {maxBytes} · azami oturum: {maxSessions}',
    'trash.retentionLine.one': 'Saklama: {retention} gün · azami boyut: {maxBytes} · azami oturum: {maxSessions}',
    'trash.retentionLine.other': 'Saklama: {retention} gün · azami boyut: {maxBytes} · azami oturum: {maxSessions}',
    'trash.reclaimLabel': 'Boşaltınca açılacak alan:',
    'trash.reclaimNote': '(kalıcı silme; geri alınamaz)',
    'trash.emptyBox': 'Çöp kutusu boş; açılacak alan yok.',
    'trash.emptyBtn': 'Şimdi tamamen boşalt ({size} açılacak)',
    'trash.alreadyEmpty': 'Çöp kutusu zaten boş',
    'trash.emptyNow': 'Şimdi tamamen boşalt',
    'trash.arm': 'Emin misiniz? Kalıcı silinecek — tekrar basın',

    'health.title': '🩺 Sağlık',
    'health.when': 'durum dosyaları · salt okunur denetim',
    'health.failed': 'Sağlık denetimi okunamadı.',
    'health.running': 'Sağlık denetimi koşuluyor…',
    'health.okWord': 'uygun',
    'health.warnWord': 'uyarı',
    'health.warnWord.one': 'uyarı',
    'health.warnWord.other': 'uyarı',
    'health.infoWord': 'bilgi',
    'health.tagState': 'DURUM',
    'health.donePrefix': 'Sağlık denetimi tamamlandı',

    'rem.empty': 'Henüz hatırlanan envanter yok. Envanter ölçümü yapın; özeti burada saklanır.',
    'rem.files': '{count} kayıtlı dosya',
    'rem.files.one': '{count} kayıtlı dosya',
    'rem.files.other': '{count} kayıtlı dosya',
    'rem.onDisk': 'diskte <b>{size}</b>',
    'rem.freeSpace': 'boş alan <b>{size}</b>',
    'rem.sameFileCount': 'dosya sayısı aynı',
    'rem.fileDelta': '{delta} dosya',
    'rem.vsPrev': 'önceki ölçüme göre',
    'rem.prevRecordTitle': 'Önceki kayıt: {date} · {fileText}',
    'rem.partial': 'KISMİ kayıt',
    'rem.title': '🗄 Son ölçümün kaydı',
    'rem.when': '{when} · yeni ölçüm bu kaydı günceller',
    'fs.text': 'Ev · <b>{total}</b> toplam, <b>{free}</b> boş',

    'invCard.title': '📊 Envanter',
    'invCard.when': 'akıllı takip · önceki görüntüyle karşılaştırmalı',
    'inv.tracked': '{count} izlenen dosya',
    'inv.tracked.one': '{count} izlenen dosya',
    'inv.tracked.other': '{count} izlenen dosya',
    'inv.delta': 'fark',
    'inv.deletedOpenChip': 'silinmiş-açık <b>{size}</b>',
    'inv.partialScan': 'KISMİ tarama',
    'inv.dirMeta': 'dizin · disk kullanımı',
    'inv.viewContents': 'İçeriği gör',
    'inv.bigFilesTitle': 'Büyük dosyalar',
    'inv.dOnDisk': 'Diskte',
    'inv.dPrev': 'Öncekiye göre',
    'inv.dContent': 'İçerik',
    'inv.dContentText': '“İçeriği gör” Klasörler sekmesinde bu klasörü açar (salt okunur).',
    'inv.moreDirs': '+{count} dizin daha — Klasörler sekmesinden tamamına bakılabilir',
    'inv.moreDirs.one': '+{count} dizin daha — Klasörler sekmesinden tamamına bakılabilir',
    'inv.moreDirs.other': '+{count} dizin daha — Klasörler sekmesinden tamamına bakılabilir',
    'inv.trendLine': 'İlk görüntüden bu yana toplam fark:',
    'inv.growSuffix': ' — artışın çoğu {path} altında.',
    'inv.historyTitle': 'Takip geçmişi',
    'inv.historyNote': '{count} kayıt · {from} → {to}',
    'inv.historyNote.one': '{count} kayıt · {from} → {to}',
    'inv.historyNote.other': '{count} kayıt · {from} → {to}',
    'inv.dirsBlockTitle': 'Dizinler',
    'inv.dirsBlockNote': '{count} kayıt · en büyük üstte · “İçeriği gör” ile gezinin',
    'inv.dirsBlockNote.one': '{count} kayıt · en büyük üstte · “İçeriği gör” ile gezinin',
    'inv.dirsBlockNote.other': '{count} kayıt · en büyük üstte · “İçeriği gör” ile gezinin',
    'inv.noDirData': 'Dizin verisi yok.',
    'inv.pickTitle': 'Plana almak için seç',
    'inv.growMeta': 'önceki görüntüye göre büyüme',
    'inv.dGrowth': 'Büyüme',
    'inv.dAction': 'Eylem',
    'inv.dActionText': 'Seçip “Büyüyenleri plana al” ile temizleme planına ekleyin (silme onaylı)',
    'inv.moreGrow': '+{count} büyüyen daha — tamamı çıktı günlüğünde',
    'inv.moreGrow.one': '+{count} büyüyen daha — tamamı çıktı günlüğünde',
    'inv.moreGrow.other': '+{count} büyüyen daha — tamamı çıktı günlüğünde',
    'inv.planGrowers': 'Büyüyenleri plana al',
    'inv.planGrowersSelected': 'Seçilen {count} büyüyen dosyayı plana al',
    'inv.planGrowersSelected.one': 'Seçilen {count} büyüyen dosyayı plana al',
    'inv.planGrowersSelected.other': 'Seçilen {count} büyüyen dosyayı plana al',
    'inv.growTitle': '📈 Büyüyenler',
    'inv.growWhen': 'önceki görüntüye göre artan dosyalar',
    'inv.noGrowthChip': 'büyüme yok',
    'inv.noGrowthEmpty': 'Önceki görüntüye göre belirgin büyüyen dosya yok.',
    'inv.bigFileMeta': 'büyük dosya',
    'inv.dLabels': 'Etiketler',
    'inv.moreFiles': '+{count} dosya daha — tamamı çıktı günlüğünde',
    'inv.moreFiles.one': '+{count} dosya daha — tamamı çıktı günlüğünde',
    'inv.moreFiles.other': '+{count} dosya daha — tamamı çıktı günlüğünde',
    'inv.odMeta': 'silinmiş ama süreç açık tutuyor · PID {pid}',
    'inv.dProcess': 'Süreç',
    'inv.dNoteText': 'Alan, süreç kapanınca/restart olunca geri kazanılır. Betik bu dosyaları silmez.',
    'inv.odTitle': 'Silinmiş ama açık',
    'inv.recordsNote': '{count} kayıt',
    'inv.recordsNote.one': '{count} kayıt',
    'inv.recordsNote.other': '{count} kayıt',
    'inv.odGuide': 'Bu dosyalar diskten silinmiş görünse de süreçler hâlâ açık tutuyor; alan, ilgili süreç yeniden başlatıldığında ya da kapandığında geri kazanılır. Betik bu dosyaları silmez — süreci siz kapatın.',
    'inv.filesCardTitle': '📄 Büyük dosyalar',
    'inv.filesCardWhen': 'izlenen en büyük dosyalar · silme önerisi yok',
    'inv.odChip': '{count} silinmiş-açık',
    'inv.odChip.one': '{count} silinmiş-açık',
    'inv.odChip.other': '{count} silinmiş-açık',
    'inv.noBigFiles': 'Büyük dosya kaydı yok.',
    'update.title': 'Yeni sürüm var',
    'update.body': 'Kurulu sürüm {current}; en güncel sürüm {latest}. Güncellemek için sürüm sayfasını açın.',
    'update.open': 'Sürüm sayfasını aç',
    'update.dismiss': 'Şimdi değil',
    'insights.diskLow': '{path}: yalnızca {free} boş alan kaldı',
    'report.title': 'Teknik rapor',
    'report.note': 'Sorun bildirirken bu raporu ekleyin: sürüm, sistem özeti, sağlık denetimi ve son işlem günlüğü. Parola veya anahtar içermez.',
    'report.button': 'Teknik raporu kopyala',
    'report.copied': 'Teknik rapor panoya kopyalandı',
    'report.saved': 'Teknik rapor dosyası indirildi',
    'report.failed': 'Teknik rapor oluşturulamadı',
  },

  en: {
    'app.title': 'Güvenli Temizlik',
    'app.subtitle': 'Measure → plan → review → apply. Deletion only ever happens from an approved plan.',
    'app.language': 'Language',
    'app.homeWaiting': 'Home · waiting for measurement',
    'app.ready': 'Ready',
    'app.readyTitle': 'Ready. Nothing will be deleted.',
    'app.retry': 'Retry',

    'tab.cleanup': 'Cleanup',
    'tab.inventory': 'Inventory',
    'tab.scan': 'Scan',
    'tab.system': 'System',
    'tabs.aria': 'Sections',
    'inv.subtabsAria': 'Inventory subsections',
    'scan.subtabsAria': 'Scan subsections',
    'invTab.summary': 'Summary',
    'invTab.growing': 'Growing',
    'invTab.files': 'Files',
    'invTab.folders': 'Folders',
    'scanTab.explore': 'Explore',
    'scanTab.apps': 'Apps',

    'steps.lastRunOk': 'Last run {when}: succeeded',
    'steps.lastRunError': 'Last run {when}: failed',
    'steps.lastRunSkipped': 'Last run {when}: skipped',
    'steps.lastRunInterrupted': 'Last run {when}: interrupted',
    'steps.title': 'Cleanup steps',
    'steps.note': 'System steps run directly; file steps run through a plan',
    'steps.selectAll': 'Select all',
    'steps.selectNone': 'Select none',
    'steps.hint': 'Plan/apply covers only file steps (<code>dup</code>, <code>big</code>). System steps such as APT, journal and npm run via the terminal script; Dry-Run reports all of them.',
    'steps.tagPlan': 'VIA PLAN',
    'steps.tagSystem': 'SYSTEM',
    'steps.loadError': 'Could not load steps.',
    'cats.title': 'Categories',
    'cats.noteDim': 'dup / big only — enabled when a file step is selected',
    'cats.noteOn': 'dup / big only — active',
    'results.title': 'Results',
    'results.note': 'measuring deletes nothing — summary cards and raw log',
    'results.empty': 'No results yet. A created plan’s summary appears here; inventory and scan results live in their tabs.',

    'inv.title': 'Remembered inventory',
    'inv.note': 'the script’s last stored measurement — disk summary without a new scan; a fresh scan updates this',
    'inv.loading': 'Loading remembered inventory…',
    'inv.emptyNoMeasure': 'No inventory measurement yet. Run one with the Inventory button below.',
    'inv.empty': 'No inventory measurement yet.',
    'inv.dirsTitle': 'Directory summary',
    'inv.dirsNote': 'where the space is; click a row for details and copying',
    'inv.growingTitle': 'Growing files',
    'inv.growingNote': 'grown since the previous snapshot — select to add to a plan',
    'inv.filesTitle': 'Large files and deleted-but-open',
    'inv.filesNote': 'large files are tracked; deleted-but-open space frees when the process exits',
    'inv.folderTitle': 'Folder browser',
    'inv.folderNote': 'browse folders under home; your selection goes to a plan first, deletion only after approval',

    'folder.shortcutsAria': 'Quick folders',
    'folder.crumbsAria': 'Path',
    'folder.searchLabel': 'Search in folder',
    'folder.searchPlaceholder': 'Search this folder…',
    'folder.sortLabel': 'Sort',
    'folder.sortName': 'Name (folders first)',
    'folder.sortSize': 'Size (largest first)',
    'folder.up': 'Up',
    'folder.planIdle': 'Add selected to plan',
    'folder.planSelectedCount.one': 'Add {count} selected item to plan',
    'folder.planSelectedCount.other': 'Add {count} selected items to plan',
    'folder.openOs': 'Open in file manager',
    'folder.loading': 'Loading folder…',
    'folder.loadingShort': 'Loading…',
    'folder.home': 'Home',
    'folder.metaDirs.one': '{count} folder',
    'folder.metaDirs.other': '{count} folders',
    'folder.filterNote': 'filter: “{q}” → {n}',
    'folder.truncatedNote': 'showing first 500 entries',
    'folder.warningsNote.one': '{count} warning',
    'folder.warningsNote.other': '{count} warnings',
    'folder.typeSymlink': 'symbolic link',
    'folder.typeDir': 'folder',
    'folder.typeFile': 'file',
    'folder.open': 'Open',
    'folder.openSystemTitle': 'Open in system file manager',
    'folder.pickAria': 'Select {name}',
    'folder.emptyFiltered': 'No entries match the filter.',
    'folder.emptyDir': 'Folder is empty.',

    'scanPanel.title': 'System discovery',
    'scanPanel.note': 'growing sources come first; “Clean” runs a dry-run first',
    'scanPanel.empty': 'No scan results yet. Run one with the Scan System button below.',
    'scanPanel.appsTitle': 'External applications',
    'scanPanel.appsNote': 'installed manually or from external sources — kept ready for selective removal',
    'scanPanel.appsLoading': 'Scanning packages…',
    'scanPanel.systemTitle': 'System profile and health',
    'scanPanel.systemNote': 'instant measurement, changes nothing',
    'scanPanel.profileLoading': 'Loading system profile…',
    'scanPanel.healthLoading': 'Running health check…',
    'scanPanel.scheduledLoading': 'Loading scheduled tasks…',
    'scanPanel.settingsTitle': 'Settings and trash',
    'scanPanel.settingsNote': 'thresholds are written to the config; the trash box is managed separately',
    'scanPanel.kesifLoading': 'Loading discovery thresholds…',
    'scanPanel.trashLoading': 'Loading trash status…',

    'act.scan': 'Scan System',
    'act.cancel': 'Cancel',
    'act.inventory': 'Inventory',
    'act.applyNoteNone': 'Create a plan first to apply',
    'act.applyNoteReady': 'plan pending — every path is re-verified before deletion',
    'act.dryrun': 'Dry-Run',
    'act.plan': 'Create Plan',
    'act.apply': 'Apply',

    'drawer.title': 'Output log',
    'drawer.empty': 'Output will appear here...',
    'drawer.noOutputYet': 'no output yet',
    'drawer.lastOp.one': 'last operation: {label} · {lines} line',
    'drawer.lastOp.other': 'last operation: {label} · {lines} lines',
    'drawer.copy': 'Copy',
    'drawer.clear': 'Clear',
    'drawer.searchPh': 'Search log…',
    'drawer.searchAria': 'Log search',
    'drawer.errorsOnly': 'Errors/warnings only',
    'drawer.linesShown': '{shown}/{total} lines',
    'log.copied': 'Copied ✓',
    'log.copiedMsg': 'Output copied to the clipboard.',
    'log.copyUnsupported': 'Copying is not supported; select the log and copy it manually.',
    'log.emptyOutput': '(No output)',
    'log.noOutputParen': '(no output)',

    'modal.planTitle': 'Apply cleanup?',
    'modal.planDesc': 'The files in the plan will be permanently deleted. This cannot be undone.',
    'modal.planWarn': 'Every path is re-verified right before deletion; files changed or deleted since planning are skipped.',
    'modal.cancel': 'Cancel',
    'modal.confirmApply': 'Confirm and apply',

    'semantics.redownloadable': 'RE-DOWNLOADABLE',
    'semantics.realDelete': 'REAL DELETION',
    'semantics.commandRemove': 'COMMAND REMOVAL',
    'semantics.userFile': 'USER FILE',
    'semantics.neverTouch': 'NEVER TOUCHED',
    'semantics.userFileTitle': 'Default is permanent deletion (cannot be re-downloaded); with the trash box on, files go to quarantine first.',
    'semantics.neverTouchTitle': 'Protected paths are measured but never deleted.',

    'common.files.one': '{count} file',
    'common.files.other': '{count} files',
    'common.dirs.one': '{count} directory',
    'common.dirs.other': '{count} directories',
    'common.unmeasured': 'not measured',
    'common.partialSize': '{size} (partial)',

    'status.busyDefault': 'Busy: another cleanup operation is running. Try again when the lock is free.',
    'status.planRestored': 'Restored an interrupted plan: {detail}. “Apply” resumes where it left off; deleted files are skipped.',
    'status.selectStep': 'Select at least one step.',
    'status.planFileStepsOnly': 'A plan covers only file steps (dup, big). Use Dry-Run for system steps.',
    'status.planPreparing': 'Preparing plan... nothing is deleted',
    'status.waiting': 'Please wait...',
    'status.planEmpty': 'The plan has no files; nothing to apply.',
    'status.planEmptyGeneric': 'Plan is empty.',
    'status.pressApply': 'Press “Apply” to apply.',
    'status.planFailed': 'Could not create plan: {error}',
    'status.applying': 'Applying cleanup...',
    'status.applyDone': 'Applied. Details are in the output log.',
    'status.applyInterrupted': 'Apply was interrupted. The plan is kept: press “Apply” to resume.',
    'status.applyBusy': 'Busy: another operation holds the lock. The plan is kept; press “Apply” again once the lock is free.',
    'status.dryRunRunning': 'Dry-run running ({count} steps)... no files are deleted',
    'status.dryRunDone': 'Dry-run finished. No files were deleted.',
    'status.genericFailure': 'Something went wrong (see log)',
    'status.stepChanged': 'Step selection changed. Create the plan again.',
    'status.cancelled': 'Cancelled. No files were deleted.',
    'status.pathCopied': 'Path copied.',
    'status.pathCopyFailed': 'Could not copy path.',
    'status.folderOpenFailed': 'Could not open folder: {error}',
    'status.folderOpened': 'Opened in the system file manager.',
    'status.folderOpenOsOk': 'Folder opened in the system file manager.',
    'status.openFailedShort': 'Could not open: {error}',
    'status.spotDryRunning': 'Dry-run: {step}...',
    'status.spotDryDone': 'Dry-run finished: {step}.',
    'status.spotDryFailed': 'Dry-run failed (see log).',
    'confirm.spotTitle': 'Run this cleanup step?',
    'confirm.spotDesc': '“{step}” will really be run. This cannot be undone.',
    'confirm.spotWarn': 'The dry-run output was shown first; on the real run the step performs its own safety checks.',
    'confirm.spotLineLoc': 'Location: {path}',
    'confirm.spotLineSize': 'Measured: {size}',
    'confirm.run': 'Run',
    'status.spotRunning': 'Running {step}...',
    'status.spotRefreshFailed': ' Size refresh failed: listed values may still show the pre-cleanup state.',
    'status.spotDone': '{step} finished.{refreshNote}',
    'status.stepFailed': 'Step failed (see log).',
    'status.scanRunning': 'Scanning system… {sec}s{detail} · no files are deleted',
    'status.scanDone': 'Scan finished ({sec}s): {count} locations, measured total {bytes}. No files were deleted.',
    'status.scanCancelled': 'Scan cancelled. No files were deleted.',
    'status.scanFailed': 'System scan failed (see log).',
    'status.invRunning': 'Taking inventory… {sec}s · no files are deleted',
    'status.invDone': 'Inventory finished ({sec}s): {count} tracked files, {bytes} on disk.{partialNote}',
    'status.invPartialNote': ' Scan is partial (timeout); totals may be incomplete.',
    'status.invCancelled': 'Inventory scan cancelled. No files are deleted.',
    'status.invFailed': 'Inventory failed (see log).',
    'status.trashEmptying': 'Emptying trash box...',
    'status.trashEmptied': 'Trash box emptied. The receipt is in the output log.',
    'status.trashEmptyFailed': 'Could not empty the trash box (see log).',

    'plan.readyTitle': '📋 Plan ready',
    'plan.readyWhen': 'apply re-verifies every path before deleting',
    'plan.moreFiles.one': '+{count} more file — listed in the confirmation dialog',
    'plan.moreFiles.other': '+{count} more files — listed in the confirmation dialog',
    'plan.pathsLimited': 'File paths are limited in this summary; they appear in the confirmation dialog.',
    'plan.filterPlaceholder': 'Search paths…',
    'plan.filterAria': 'Search plan files',
    'plan.showingPaths.one': '{count} path shown',
    'plan.showingPaths.other': '{count} paths shown',
    'plan.diffChip': 'vs previous plan: +{added} new · -{removed} removed · {changed} changed',
    'plan.missingChip.one': '{count} file no longer exists (skipped)',
    'plan.missingChip.other': '{count} files no longer exist (skipped)',
    'plan.dirChip.one': '{count} directory (removed once empty)',
    'plan.dirChip.other': '{count} directories (removed once empty)',
    'plan.lifecycle': 'status: {status} · run {runs} ({lastRun}) · deleted {deleted} · stale {stale} · skipped {skipped}',
    'plan.lifecycleFailed': ' · failed {failed}',
    'plan.journalSummary': 'Operation log (interruption/last run)',
    'plan.cardNote': 'Pressing “Apply” opens a confirmation dialog; you can exclude files and directories one by one.',
    'plan.summaryText': 'Plan ready: {files} files, {bytes}.',
    'plan.summaryDirs.one': '{count} selected directory will be removed if empty after the files are deleted.',
    'plan.summaryDirs.other': '{count} selected directories will be removed if empty after the files are deleted.',
    'plan.summaryMissing.one': '{count} file no longer exists and was skipped.',
    'plan.summaryMissing.other': '{count} files no longer exist and were skipped.',
    'plan.summaryDiff': 'Compared with the previous plan: {added} new, {removed} removed, {changed} size-changed files.',
    'plan.confirmDirsTitle': 'Selected directories — removed once empty after deletion',
    'plan.moreDirs.one': '+{count} more directory…',
    'plan.moreDirs.other': '+{count} more directories…',
    'plan.moreFilesShort.one': '+{count} more file…',
    'plan.moreFilesShort.other': '+{count} more files…',
    'plan.pathFilterPlaceholder': 'Search paths...',
    'plan.recommendationTitle': 'Recommendation',
    'plan.emptyFromFolder': 'Plan is empty; selected items no longer exist.',
    'plan.imagesEmptyMsg': 'Select an AppImage to add to the plan.',
    'plan.imagesNotFound': 'Plan has no files; the selected AppImage was not found.',
    'plan.growersNotFound': 'Plan has no files; the selected files no longer exist.',

    'receipt.title': '🧾 Deletion receipt',
    'receipt.lastOp': 'last operation',

    'scan.title': '🔍 System scan',
    'scan.lastScan': 'last scan: {date} · ',
    'scan.whenSuffix': 'measuring deletes nothing; “Clean” shows a dry-run first',
    'scan.prevNote': ' · deltas vs previous scan ({date})',
    'scan.locations.one': '{count} location',
    'scan.locations.other': '{count} locations',
    'scan.growingBadge.one': '{count} growing',
    'scan.growingBadge.other': '{count} growing',
    'scan.partialWarn': 'WARNING: the extra scan did not finish (timeout or read error); large directories outside the list may be missing.',
    'scan.grewSince': 'Grew since the last scan:',
    'scan.moreGrowing': '(+{count} more)',
    'scan.clickDetail': 'Click a row for details and deletion/cleanup.',
    'scan.noGrowth': 'No notable growth since the last scan.',
    'scan.clean': 'Clean',
    'scan.folder': 'Folder',
    'scan.copy': 'Copy',
    'scan.cleanDryrun': 'Clean (dry-run first)',
    'scan.openFolder': 'Open folder',
    'scan.copyPath': 'Copy path',
    'scan.reasonSudo': 'measured with root privileges',
    'scan.reasonDenied': 'no permission: unreadable',
    'scan.reasonError': 'measurement failed',
    'scan.reasonPartial': 'partial measurement',
    'scan.trendTitle': 'Trend of the last {count} scans',
    'scan.trendWord': 'trend',
    'scan.noPrev': 'no previous scan / not comparable',
    'scan.trendOf': '(last {count} scans)',
    'scan.noHistory': 'not enough history',
    'scan.detailAria': 'details for {path}',
    'scan.fPath': 'Path',
    'scan.fSource': 'Source',
    'scan.fSize': 'Size',
    'scan.fChange': 'Change',
    'scan.fTrend': 'Trend',
    'scan.fStatus': 'Status',
    'scan.fNote': 'Note',
    'scan.fHint': 'Hint',
    'scan.sudoSuffix': '(measured with sudo)',

    'pkg.title': '📦 External applications',
    'pkg.when': 'apt purge also removes configuration; select, then remove or simulate',
    'pkg.records.one': '{count} entry',
    'pkg.records.other': '{count} entries',
    'pkg.empty': 'No manually or externally installed applications found.',
    'pkg.sim': 'Simulate (apt)',
    'pkg.remove': 'Remove selected',
    'pkg.arm': 'Are you sure? Press again to confirm',
    'pkg.note': '★ manually installed (apt-mark). Source classification is estimated from the apt policy table; removal resolves dependencies with apt and may ask for sudo. An AppImage file is never deleted directly: even when you remove it here, it is added to a deletion plan — it is deleted when you press Apply in the Cleanup tab.',
    'pkg.versions.one': '({count} version)',
    'pkg.versions.other': '({count} versions)',
    'pkg.addOldVersions': 'Add older versions to plan',
    'pkg.oldVersionSuffix': ' · older version',
    'pkg.localDeb': 'Local .deb',
    'pkg.thirdParty': 'Third-party',
    'pkg.residual': 'Residual configuration (rc)',
    'status.pkgScanning': 'Scanning packages…',
    'pkg.scanFailed': 'Package scan failed.',
    'status.pkgScanFailedMsg': 'Package scan failed (see the Packages tab).',
    'status.pkgSimSelect': 'Select an apt package to simulate.',
    'status.pkgSimRunning': 'Simulation running... nothing is deleted',
    'status.pkgSimDone': 'Simulation finished; nothing was deleted.',
    'status.pkgSimFailed': 'Simulation failed (see log).',

    'pkgRemove.none': 'Select at least one package/app or AppImage to remove.',
    'pkgRemove.running': 'Removing...',
    'pkgRemove.failed': 'Removal did not finish (see log).',
    'pkgRemove.failedImages': ' Selected AppImages were not added to the plan; try again.',
    'pkgRemove.busy': 'Busy: another operation held the lock. Removal may be partially applied; check the log and retry once the lock is free.',
    'pkgRemove.done': 'Selected applications removed.',

    'profile.failed': 'Could not read system profile.',
    'profile.title': '🖥 Running system',
    'profile.when': 'instant identification · measuring changes nothing',
    'profile.kernel': 'kernel',
    'profile.cores.one': ' · {count} core',
    'profile.cores.other': ' · {count} cores',
    'profile.ramFree': ' ({size} free)',

    'sched.title': '⏱ Scheduled tasks',
    'sched.when': 'systemd user timers',
    'sched.refresh': 'Refresh',
    'sched.none': 'No scheduled tasks found.',
    'sched.unavailable': 'Could not get systemd user information.',
    'sched.failed': 'Could not get scheduled task information.',
    'sched.notInstalled': 'Task service not installed',
    'sched.runningNow': 'Running now',
    'sched.lastFailed': 'Last run failed',
    'sched.codeSuffix': ' · code {code}',
    'sched.notRunYet': 'Not run yet',
    'sched.lastOk': 'Last run succeeded',
    'sched.unknown': 'Result unknown',
    'sched.timerMissing': 'Timer not installed',
    'sched.timerActive': 'Timer active',
    'sched.timerEnabledInactive': 'Enabled but not currently active',
    'sched.timerDisabled': 'Timer disabled',
    'sched.startedAt': 'Started',
    'sched.lastRun': 'Last run',
    'sched.nextRun': 'Next',
    'sched.enable': 'Enable',
    'sched.disable': 'Disable',
    'sched.install': 'Install',
    'sched.uninstall': 'Remove',
    'sched.confirmUninstall': 'Are you sure? Click again',
    'sched.busy': 'Working…',
    'sched.doneEnabled': 'Scheduled task enabled',
    'sched.doneDisabled': 'Scheduled task disabled',
    'sched.doneInstalled': 'Scheduled task installed and enabled',
    'sched.doneUninstalled': 'Scheduled task removed',
    'sched.actionFailed': 'Task action failed: {error}',
    'sched.defaultLabel': 'Scheduled task',

    'kesif.title': '📈 Discovery growth alert thresholds',
    'kesif.when': 'scheduled discovery comparison · saved to file',
    'kesif.gibLabel': 'Growth threshold (GiB)',
    'kesif.pctLabel': 'Percentage threshold (%)',
    'kesif.save': 'Save',
    'kesif.envNote': 'KESIF_ALERT_BYTES / KESIF_ALERT_PCT environment variables are set: scheduled discovery uses the environment values instead of the config file.',
    'kesif.configPath': 'Config file:',
    'kesif.failed': 'Could not read discovery thresholds.',
    'kesif.invalid': 'Invalid value: GiB must be at least 0, percentage 0–100.',
    'kesif.saved': 'Saved; the next scheduled discovery run will use it.',
    'kesif.saveFailed': 'Could not save: {error}',

    'trash.title': '🗑️ Trash box',
    'trash.when': 'space accounting · recoverable deletions',
    'trash.failed': 'Could not read trash status.',
    'trash.kept': 'Space kept:',
    'trash.bytesSuffix': '({n} bytes)',
    'trash.sessions': 'Pending sessions:',
    'trash.oldest': 'Oldest entry:',
    'trash.oldestAgo.one': '({days} day ago, {date})',
    'trash.oldestAgo.other': '({days} days ago, {date})',
    'trash.none': 'none',
    'trash.retentionLine.one': 'Retention: {retention} day · max size: {maxBytes} · max sessions: {maxSessions}',
    'trash.retentionLine.other': 'Retention: {retention} days · max size: {maxBytes} · max sessions: {maxSessions}',
    'trash.reclaimLabel': 'Space freed on emptying:',
    'trash.reclaimNote': '(permanent deletion; cannot be undone)',
    'trash.emptyBox': 'Trash box is empty; no space to free.',
    'trash.emptyBtn': 'Empty completely now ({size} will be freed)',
    'trash.alreadyEmpty': 'Trash box is already empty',
    'trash.emptyNow': 'Empty completely now',
    'trash.arm': 'Are you sure? This permanently deletes — press again',

    'health.title': '🩺 Health',
    'health.when': 'status files · read-only check',
    'health.failed': 'Could not read health check.',
    'health.running': 'Running health check…',
    'health.okWord': 'passed',
    'health.warnWord.one': 'warning',
    'health.warnWord.other': 'warnings',
    'health.infoWord': 'info',
    'health.tagState': 'STATE',
    'health.donePrefix': 'Health check finished',

    'rem.empty': 'No remembered inventory yet. Run an inventory measurement; its summary is stored here.',
    'rem.files.one': '{count} tracked file',
    'rem.files.other': '{count} tracked files',
    'rem.onDisk': 'on disk <b>{size}</b>',
    'rem.freeSpace': 'free space <b>{size}</b>',
    'rem.sameFileCount': 'same file count',
    'rem.fileDelta': '{delta} files',
    'rem.vsPrev': 'vs previous measurement',
    'rem.prevRecordTitle': 'Previous record: {date} · {fileText}',
    'rem.partial': 'PARTIAL record',
    'rem.title': '🗄 Last measurement record',
    'rem.when': '{when} · a new measurement updates this record',
    'fs.text': 'Home · <b>{total}</b> total, <b>{free}</b> free',

    'invCard.title': '📊 Inventory',
    'invCard.when': 'smart tracking · compared with previous snapshot',
    'inv.tracked.one': '{count} tracked file',
    'inv.tracked.other': '{count} tracked files',
    'inv.delta': 'delta',
    'inv.deletedOpenChip': 'deleted-but-open <b>{size}</b>',
    'inv.partialScan': 'PARTIAL scan',
    'inv.dirMeta': 'directory · disk usage',
    'inv.viewContents': 'View contents',
    'inv.bigFilesTitle': 'Large files',
    'inv.dOnDisk': 'On disk',
    'inv.dPrev': 'Vs previous',
    'inv.dContent': 'Contents',
    'inv.dContentText': '“View contents” opens this folder in the Folders tab (read-only).',
    'inv.moreDirs.one': '+{count} more directory — see all in the Folders tab',
    'inv.moreDirs.other': '+{count} more directories — see all in the Folders tab',
    'inv.trendLine': 'Total change since the first snapshot:',
    'inv.growSuffix': ' — most of the growth is under {path}.',
    'inv.historyTitle': 'Tracking history',
    'inv.historyNote.one': '{count} record · {from} → {to}',
    'inv.historyNote.other': '{count} records · {from} → {to}',
    'inv.dirsBlockTitle': 'Directories',
    'inv.dirsBlockNote.one': '{count} record · largest first · browse with “View contents”',
    'inv.dirsBlockNote.other': '{count} records · largest first · browse with “View contents”',
    'inv.noDirData': 'No directory data.',
    'inv.pickTitle': 'Select to add to plan',
    'inv.growMeta': 'growth since previous snapshot',
    'inv.dGrowth': 'Growth',
    'inv.dAction': 'Action',
    'inv.dActionText': 'Select and use “Add growers to plan” to add to a cleanup plan (deletion needs approval)',
    'inv.moreGrow.one': '+{count} more growing — all in the output log',
    'inv.moreGrow.other': '+{count} more growing — all in the output log',
    'inv.planGrowers': 'Add growers to plan',
    'inv.planGrowersSelected.one': 'Add {count} selected growing file to plan',
    'inv.planGrowersSelected.other': 'Add {count} selected growing files to plan',
    'inv.growTitle': '📈 Growing',
    'inv.growWhen': 'files grown since the previous snapshot',
    'inv.noGrowthChip': 'no growth',
    'inv.noGrowthEmpty': 'No notably growing files since the previous snapshot.',
    'inv.bigFileMeta': 'large file',
    'inv.dLabels': 'Labels',
    'inv.moreFiles.one': '+{count} more file — all in the output log',
    'inv.moreFiles.other': '+{count} more files — all in the output log',
    'inv.odMeta': 'deleted but held open by a process · PID {pid}',
    'inv.dProcess': 'Process',
    'inv.dNoteText': 'Space is reclaimed when the process exits or restarts. The script does not delete these files.',
    'inv.odTitle': 'Deleted but open',
    'inv.recordsNote.one': '{count} record',
    'inv.recordsNote.other': '{count} records',
    'inv.odGuide': 'These files look deleted from disk but processes still hold them open; the space is reclaimed when the process restarts or exits. The script does not delete them — close the process yourself.',
    'inv.filesCardTitle': '📄 Large files',
    'inv.filesCardWhen': 'largest tracked files · no deletion suggestion',
    'inv.odChip.one': '{count} deleted-but-open',
    'inv.odChip.other': '{count} deleted-but-open',
    'inv.noBigFiles': 'No large-file records.',
    'update.title': 'A new version is available',
    'update.body': 'Installed version {current}; latest is {latest}. Open the release page to update.',
    'update.open': 'Open release page',
    'update.dismiss': 'Not now',
    'insights.diskLow': '{path}: only {free} free space left',
    'report.title': 'Technical report',
    'report.note': 'Attach this report when filing an issue: version, system summary, health findings and the last operation journal. It contains no passwords or keys.',
    'report.button': 'Copy technical report',
    'report.copied': 'Technical report copied to clipboard',
    'report.saved': 'Technical report downloaded',
    'report.failed': 'Could not build the technical report',
  },
};
