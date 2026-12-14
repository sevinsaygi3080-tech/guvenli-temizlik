import assert from 'node:assert/strict';
import {test} from 'node:test';
import {filterEntries, normalizeQuery, pathMatches} from './plan-filter.mjs';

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
