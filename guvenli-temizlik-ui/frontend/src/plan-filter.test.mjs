import assert from 'node:assert/strict';
import {test} from 'node:test';
import {
  filterEntries,
  normalizeQuery,
  pathMatches,
  shortRecommendation,
} from './plan-filter.mjs';

const ENTRIES = [
  {stepId: 'big', path: '/home/x/Videolar/film.mkv'},
  {stepId: 'big', path: '/home/x/Projeler/video.mp4'},
  {stepId: 'dup', path: '/home/x/yedek/kopya.iso'},
];

test('empty or whitespace query matches everything', () => {
  assert.deepEqual(filterEntries(ENTRIES, ''), ENTRIES.map((e, index) => ({...e, index})));
  assert.equal(filterEntries(ENTRIES, '   ').length, 3);
  assert.equal(filterEntries(ENTRIES, null).length, 3);
  assert.equal(pathMatches('/a/b', ''), true);
});

test('substring match is case-insensitive', () => {
  assert.deepEqual(filterEntries(ENTRIES, 'MP4').map((e) => e.path),
    ['/home/x/Projeler/video.mp4']);
  assert.equal(filterEntries(ENTRIES, 'VIDEO').length, 2); // Videolar + video.mp4
  assert.equal(pathMatches('/home/x/FILM.MKV', 'film'), true);
});

test('Turkish dotted capital I handling', () => {
  assert.equal(pathMatches('/home/x/İndirilenler/a.bin', 'indirilenler'), true);
  assert.equal(pathMatches('/home/x/INDIR/a.bin', 'indir'), true);
});

test('original indexes are preserved for signal alignment', () => {
  const out = filterEntries(ENTRIES, 'kopya');
  assert.equal(out.length, 1);
  assert.equal(out[0].index, 2);
  assert.equal(out[0].stepId, 'dup');
});

test('no match yields an empty array; query is trimmed', () => {
  assert.deepEqual(filterEntries(ENTRIES, '  yok-boyle  '), []);
  assert.equal(normalizeQuery('  Film '), 'film');
});

test('matches same-folder, user-upload and system-unrelated signals', () => {
  const entries = [
    {
      stepId: 'dup',
      path: '/home/u/a.bin',
      signals: 'ev · aynı klasör · 2 kopya',
      rec: 'aynı klasörde çokluk — kopya temizliği önerilir',
    },
    {
      stepId: 'big',
      path: '/home/u/Downloads/x.iso',
      signals: 'indirme · kullanıcı yükleme',
      rec: 'kullanıcı yüklemesi / yeniden indirilebilir — silinebilir',
    },
    {
      stepId: 'big',
      path: '/home/u/tmp/y.bin',
      signals: 'sistemle-ilgisiz · sistemle ilgisi olmayan',
      rec: 'sistemle etkileşimi olmayan — yer kaplayan silinebilir',
    },
    {stepId: 'big', path: '/var/log/z.log', signals: 'sistem'},
  ];
  const sf = filterEntries(entries, 'aynı klasör');
  assert.deepEqual(sf.map((e) => e.path), ['/home/u/a.bin']);
  const up = filterEntries(entries, 'kullanıcı yükleme');
  assert.deepEqual(up.map((e) => e.path), ['/home/u/Downloads/x.iso']);
  const un = filterEntries(entries, 'sistemle ilgisi olmayan');
  assert.deepEqual(un.map((e) => e.path), ['/home/u/tmp/y.bin']);
  const rec = filterEntries(entries, 'yer kaplayan');
  assert.deepEqual(rec.map((e) => e.path), ['/home/u/tmp/y.bin']);
  // Hizalanmış dizin indeksleri korunur
  assert.equal(sf[0].index, 0);
  assert.equal(up[0].index, 1);
});

test('shortRecommendation mirrors shell candidate_recommendation', () => {
  assert.match(
    shortRecommendation('indirme · kullanıcı yükleme · yeniden indirilebilir olabilir'),
    /silinebilir/
  );
  assert.match(shortRecommendation('ev · aynı klasör · 2 kopya'), /aynı klasör/);
  assert.match(shortRecommendation('sistem'), /önerilmez/);
  assert.match(
    shortRecommendation('sistemle-ilgisiz · sistemle ilgisi olmayan'),
    /yer kaplayan/
  );
  assert.match(shortRecommendation('proje · proje dosyası'), /proje/);
  assert.equal(shortRecommendation(''), '');
});
