import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {
  MESSAGES, BACKEND_LABEL_TABLES, DEFAULT_LOCALE, LOCALE_STORAGE_KEY,
  normalizeLocale, detectInitialLocale, setLocale, getLocale, t, plural,
  translateSignalText, translateRecommendation, translateKnownMessage,
  stepLabel, categoryLabel, shortcutLabel, scheduledTaskLabel,
  spotLabel, spotHint, inventoryLabel,
} from './i18n.mjs';

function repoFile(rel) {
  return readFileSync(new URL(rel, import.meta.url), 'utf8');
}

test('normalizeLocale: en variants map to en, everything else to the Turkish default', () => {
  assert.equal(normalizeLocale('en'), 'en');
  assert.equal(normalizeLocale('en-US'), 'en');
  assert.equal(normalizeLocale('EN_gb'), 'en');
  assert.equal(normalizeLocale('tr'), 'tr');
  assert.equal(normalizeLocale('tr-TR'), 'tr');
  assert.equal(normalizeLocale('de'), DEFAULT_LOCALE);
  assert.equal(normalizeLocale(''), DEFAULT_LOCALE);
  assert.equal(normalizeLocale(null), DEFAULT_LOCALE);
  assert.equal(normalizeLocale(undefined), DEFAULT_LOCALE);
});

test('detectInitialLocale: URL wins over storage, storage over the Turkish default', () => {
  const storage = {getItem: (k) => (k === LOCALE_STORAGE_KEY ? 'en' : null)};
  assert.equal(detectInitialLocale(storage, '?lang=tr'), 'tr');
  assert.equal(detectInitialLocale(storage, '?lang=en-US'), 'en');
  assert.equal(detectInitialLocale(storage, ''), 'en');
  assert.equal(detectInitialLocale(storage, '?foo=1'), 'en');
  assert.equal(detectInitialLocale(null, ''), 'tr');
  assert.equal(detectInitialLocale({getItem: () => { throw new Error('blocked'); }}, ''), 'tr');
  assert.equal(detectInitialLocale({getItem: () => 'de'}, ''), 'tr');
});

test('dictionaries stay in parity: every key exists in both languages', () => {
  const base = (key) => key.replace(/\.(one|other)$/, '');
  const trBases = new Set(Object.keys(MESSAGES.tr).map(base));
  const enBases = new Set(Object.keys(MESSAGES.en).map(base));
  assert.deepEqual([...enBases].sort(), [...trBases].sort());
  for (const b of trBases) {
    for (const [name, dict] of [['tr', MESSAGES.tr], ['en', MESSAGES.en]]) {
      const hasBase = b in dict;
      const hasPair = `${b}.one` in dict && `${b}.other` in dict;
      assert.ok(hasBase || hasPair, `${name} dictionary lacks a usable form for ${b}`);
    }
  }
});

test('t interpolates parameters and falls back to Turkish, then to the key', () => {
  setLocale('tr');
  assert.equal(t('status.spotRunning', {step: 'apt'}), 'apt çalıştırılıyor...');
  setLocale('en');
  assert.equal(t('status.spotRunning', {step: 'apt'}), 'Running apt...');
  assert.equal(t('no.such.key'), 'no.such.key');
  setLocale('tr');
});

test('plural picks .one/.other in English and the invariant form in Turkish', () => {
  setLocale('en');
  assert.equal(plural('common.files', 1), '1 file');
  assert.equal(plural('common.files', 5), '5 files');
  assert.equal(plural('common.dirs', 1), '1 directory');
  setLocale('tr');
  assert.equal(plural('common.files', 1), '1 dosya');
  assert.equal(plural('common.files', 5), '5 dosya');
  assert.equal(getLocale(), 'tr');
});

test('plan signals translate token by token (backend vocabulary unchanged)', () => {
  setLocale('tr');
  const golden = 'önbellek · yaş 10g · erişim 3g · paket izi · yeniden indirilebilir olabilir';
  assert.equal(translateSignalText(golden), golden);
  setLocale('en');
  assert.equal(translateSignalText(golden),
    'cache · age 10d · accessed 3d · package trace · may be re-downloadable');
  assert.equal(translateSignalText('ev · yaş 0g · erişim 0g · 3 kopya · aynı klasör'),
    'home · age 0d · accessed 0d · 3 copies · same folder');
  assert.equal(translateSignalText('sistem · yaş 5g · başka sahip · yetki yok'),
    'system · age 5d · other owner · no write permission');
  assert.equal(translateSignalText('indirme · kullanıcı yükleme · yaş 0g · erişim 0g'),
    'downloads · user upload · age 0d · accessed 0d');
  assert.equal(translateSignalText('bilinmeyen · yaş 1g'), 'bilinmeyen · age 1d');
  assert.equal(translateSignalText(''), '');
  setLocale('tr');
});

test('plan recommendations translate by exact phrase', () => {
  setLocale('en');
  assert.equal(translateRecommendation('sistem yolu — temizleme önerilmez'),
    'system path — cleaning not recommended');
  assert.equal(translateRecommendation('yetki gerekli — silmeden önce incele'),
    'permission needed — inspect before deleting');
  assert.equal(translateRecommendation('aynı klasörde çokluk — kopya temizliği önerilir'),
    'multiple copies in the same folder — copy cleanup suggested');
  assert.equal(translateRecommendation('kullanıcı yüklemesi / yeniden indirilebilir — silinebilir'),
    'user upload / re-downloadable — can be deleted');
  assert.equal(translateRecommendation('sistemle etkileşimi olmayan — yer kaplayan silinebilir'),
    'unrelated to the system — space-consuming, can be deleted');
  assert.equal(translateRecommendation('proje dosyası — yedeklemeden silme'),
    'project file — do not delete without a backup');
  assert.equal(translateRecommendation('incele — öneri belirsiz'),
    'inspect — no clear recommendation');
  assert.equal(translateRecommendation('bilinmeyen öneri'), 'bilinmeyen öneri');
  setLocale('tr');
  assert.equal(translateRecommendation('incele — öneri belirsiz'), 'incele — öneri belirsiz');
});

test('backend label tables cover every Go step/category/shortcut/task ID', () => {
  const appGo = repoFile('../../app.go');
  const ids = [...appGo.matchAll(/\{ID: "([\w-]+)", Label:/g)].map((m) => m[1]);
  assert.ok(ids.length >= 12, `expected step/category IDs in app.go, got ${ids.length}`);
  for (const id of ids) {
    assert.ok(id in BACKEND_LABEL_TABLES.stepsEn || id in BACKEND_LABEL_TABLES.categoriesEn,
      `missing English label for backend ID ${id}`);
  }
  const browseGo = repoFile('../../app_inventory_browse.go');
  const shortcutIds = [...browseGo.matchAll(/\{"([\w-]+)", "[^"]+", \[\]string/g)].map((m) => m[1]);
  assert.ok(shortcutIds.length >= 8, `expected shortcut IDs, got ${shortcutIds.length}`);
  for (const id of shortcutIds) {
    assert.ok(id in BACKEND_LABEL_TABLES.shortcutsEn, `missing English shortcut label for ${id}`);
  }
  const profilGo = repoFile('../../app_profil.go');
  const taskIds = [...profilGo.matchAll(/\{"([\w-]+)", "[^"]+"\}/g)].map((m) => m[1]);
  assert.ok(taskIds.length >= 3, `expected scheduled task IDs, got ${taskIds.length}`);
  for (const id of taskIds) {
    assert.ok(id in BACKEND_LABEL_TABLES.scheduledTasksEn, `missing English task label for ${id}`);
  }
});

test('scan spot labels/hints cover the shell KESIF_SPOTS list', () => {
  const shell = repoFile('../../../guvenli-temizlik.sh');
  const block = shell.match(/KESIF_SPOTS=\(([\s\S]*?)\n\)/);
  assert.ok(block, 'KESIF_SPOTS block not found in guvenli-temizlik.sh');
  const entries = [...block[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  assert.ok(entries.length >= 10, `expected KESIF_SPOTS entries, got ${entries.length}`);
  for (const entry of entries) {
    const [, label, hint] = entry.split('|');
    assert.ok(label in BACKEND_LABEL_TABLES.spotLabelsEn, `missing English spot label: ${label}`);
    assert.ok(hint in BACKEND_LABEL_TABLES.spotHintsEn, `missing English spot hint: ${hint}`);
  }
  // The extra-directory spot is generated separately in the script.
  assert.ok(shell.includes('Listede olmayan büyük dizin'));
  assert.ok('Listede olmayan büyük dizin' in BACKEND_LABEL_TABLES.spotLabelsEn);
  assert.ok('listede yok; elle temizlenir — silmeden önce içeriğe bak' in BACKEND_LABEL_TABLES.spotHintsEn);
});

test('localized label helpers fall back to the backend label', () => {
  setLocale('en');
  assert.equal(stepLabel('apt', 'APT paket önbelleği'), 'APT package cache');
  assert.equal(stepLabel('bilinmeyen-adim', 'Yedek Etiket'), 'Yedek Etiket');
  assert.equal(categoryLabel('diger', 'Diğer'), 'Other');
  assert.equal(shortcutLabel('indirilenler', 'İndirilenler'), 'Downloads');
  assert.equal(scheduledTaskLabel('kesif', 'Zamanlanmış keşif'), 'Scheduled discovery');
  assert.equal(spotLabel('APT paket listeleri'), 'APT package lists');
  assert.equal(spotHint('elle boşalt'), 'Empty manually');
  assert.equal(inventoryLabel('korumali'), 'protected');
  assert.equal(inventoryLabel('eski-30g'), 'old-30d');
  assert.equal(inventoryLabel('cache'), 'cache');
  setLocale('tr');
  assert.equal(stepLabel('apt', 'APT paket önbelleği'), 'APT paket önbelleği');
  assert.equal(inventoryLabel('eski-30g'), 'eski-30g');
});

test('known backend messages translate by prefix, detail survives', () => {
  setLocale('en');
  assert.equal(translateKnownMessage('işlem iptal edildi'), 'operation cancelled');
  assert.equal(translateKnownMessage('Uygulanacak plan yok. Önce plan oluşturun.'),
    'No plan to apply. Create a plan first.');
  assert.equal(translateKnownMessage('bilinmeyen hata'), 'bilinmeyen hata');
  setLocale('tr');
  assert.equal(translateKnownMessage('işlem iptal edildi'), 'işlem iptal edildi');
});
