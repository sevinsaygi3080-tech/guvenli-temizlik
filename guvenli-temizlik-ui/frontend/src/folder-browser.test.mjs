import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  breadcrumbParts, parentRelPath, filterBrowseEntries, sortBrowseEntries,
  mergeShortcuts, browseSummary, FALLBACK_SHORTCUTS,
} from './folder-browser.mjs';

test('breadcrumb kök ve alt kırılımları üretir', () => {
  assert.deepEqual(breadcrumbParts('.'), [{ label: 'Ev', path: '.' }]);
  assert.deepEqual(breadcrumbParts(''), [{ label: 'Ev', path: '.' }]);
  assert.deepEqual(breadcrumbParts(undefined), [{ label: 'Ev', path: '.' }]);
  assert.deepEqual(breadcrumbParts('Downloads'), [
    { label: 'Ev', path: '.' },
    { label: 'Downloads', path: 'Downloads' },
  ]);
  assert.deepEqual(breadcrumbParts('Downloads/kurulum'), [
    { label: 'Ev', path: '.' },
    { label: 'Downloads', path: 'Downloads' },
    { label: 'kurulum', path: 'Downloads/kurulum' },
  ]);
  assert.deepEqual(breadcrumbParts('./a/b/'), [
    { label: 'Ev', path: '.' },
    { label: 'a', path: 'a' },
    { label: 'b', path: 'a/b' },
  ]);
});

test('parentRelPath üst klasöre çıkarır', () => {
  assert.equal(parentRelPath('.'), null);
  assert.equal(parentRelPath(''), null);
  assert.equal(parentRelPath('Downloads'), '.');
  assert.equal(parentRelPath('Downloads/kurulum'), 'Downloads');
  assert.equal(parentRelPath('a/b/c'), 'a/b');
});

test('süzme büyük/küçük harf ve Türkçe İ duyarlıdır', () => {
  const entries = [
    { name: 'İndirilenler.iso', path: 'Downloads/İndirilenler.iso', isDir: false },
    { name: 'film.MKV', path: 'Videolar/film.MKV', isDir: false },
    { name: 'Belgeler', path: 'Belgeler', isDir: true },
  ];
  assert.equal(filterBrowseEntries(entries, '').length, 3);
  assert.equal(filterBrowseEntries(entries, '  ').length, 3);
  assert.deepEqual(
    filterBrowseEntries(entries, 'indirilenler').map((e) => e.name),
    ['İndirilenler.iso'],
  );
  assert.deepEqual(
    filterBrowseEntries(entries, 'FILM').map((e) => e.name),
    ['film.MKV'],
  );
  assert.equal(filterBrowseEntries(entries, 'belgeler').length, 1);
  assert.equal(filterBrowseEntries(entries, 'yok').length, 0);
});

test('sıralama önce klasörleri koyar, ad/boyut anahtarını uygular', () => {
  const entries = [
    { name: 'z.txt', isDir: false, sizeBytes: 5 },
    { name: 'klasor', isDir: true, sizeBytes: 1 },
    { name: 'a.txt', isDir: false, sizeBytes: 9 },
    { name: 'Abc', isDir: true, sizeBytes: 2 },
  ];
  const byName = sortBrowseEntries(entries, 'name');
  assert.deepEqual(byName.map((e) => e.name), ['Abc', 'klasor', 'a.txt', 'z.txt']);
  const bySize = sortBrowseEntries(entries, 'size');
  assert.deepEqual(bySize.map((e) => e.name), ['Abc', 'klasor', 'a.txt', 'z.txt']);
  assert.ok(bySize[0].isDir && bySize[1].isDir);
  assert.equal(bySize[2].sizeBytes, 9);
  assert.equal(bySize[3].sizeBytes, 5);
});

test('mergeShortcuts tekleştirir ve yedeği tamamlar', () => {
  const primary = [
    { id: 'indirilenler', label: 'İndirilenler', path: 'veri/indir' },
    { id: 'indirilenler', label: 'Tekrar', path: 'baska' },
    { id: 'bos', label: 'Boş', path: '' },
  ];
  const merged = mergeShortcuts(primary, FALLBACK_SHORTCUTS);
  assert.equal(merged[0].path, 'veri/indir');
  assert.equal(merged.filter((s) => s.id === 'indirilenler').length, 1);
  assert.equal(merged.filter((s) => s.id === 'bos').length, 0);
  assert.ok(merged.some((s) => s.id === 'belgeler'));
  assert.equal(mergeShortcuts(null, null).length, FALLBACK_SHORTCUTS.length);
  assert.deepEqual(mergeShortcuts([], []), []);
});

test('browseSummary dosya/klasör sayar ve uyarıları sayısını verir', () => {
  const info = {
    truncated: true,
    warnings: ['x: hata'],
    entries: [
      { name: 'a', isDir: true },
      { name: 'b', isDir: false },
      { name: 'c', isDir: false },
    ],
  };
  assert.deepEqual(browseSummary(info), {
    dirs: 1, files: 2, truncated: true, warnings: 1,
  });
  assert.deepEqual(browseSummary(null), {
    dirs: 0, files: 0, truncated: false, warnings: 0,
  });
});
