import test from 'node:test';
import assert from 'node:assert/strict';

import {createBootFailureReporter} from './boot-failures.mjs';

const fakeT = (key) => ({'profile.title': 'Profil', 'trash.title': 'Çöp'}[key] ?? key);
const fakePlural = (key, count) => `${key}:${count}`;

function setup(overrides = {}) {
  const statuses = [];
  const logs = [];
  const reporter = createBootFailureReporter({
    showStatus: (text, kind) => statuses.push([text, kind]),
    writeLog: (text, label, open) => logs.push([text, label, open]),
    t: fakeT,
    plural: fakePlural,
    translateMessage: (s) => s,
    ...overrides,
  });
  return {reporter, statuses, logs};
}

test('hatasız açılışta rapor sessizdir ve sonraki notları toplamaz', () => {
  const {reporter, statuses, logs} = setup();
  assert.equal(reporter.report(), null);
  assert.deepEqual(statuses, []);
  assert.deepEqual(logs, []);
  reporter.note('profile.title', new Error('geç'));
  assert.equal(reporter.report(), null);
  assert.deepEqual(statuses, []);
});

test('tek hata tek durum satırı ve tek günlük girdisi olur', () => {
  const {reporter, statuses, logs} = setup();
  reporter.note('profile.title', new Error('boom'));
  const summary = reporter.report();
  assert.equal(summary.count, 1);
  assert.equal(summary.statusText, 'boot.failed:1');
  assert.deepEqual(statuses, [['boot.failed:1', 'error']]);
  assert.deepEqual(logs, [['[HATA] Profil: boom', 'açılış', false]]);
});

test('birden çok hata tek özette toplanır; ikinci rapor boştur', () => {
  const {reporter, statuses, logs} = setup();
  reporter.note('profile.title', new Error('boom'));
  reporter.note('trash.title', 'kapalı');
  reporter.note('trash.title', null);
  const summary = reporter.report();
  assert.equal(summary.count, 3);
  assert.deepEqual(statuses, [['boot.failed:3', 'error']]);
  assert.deepEqual(logs, [['[HATA] Profil: boom\n[HATA] Çöp: kapalı\n[HATA] Çöp', 'açılış', false]]);
  assert.equal(reporter.report(), null);
  assert.equal(statuses.length, 1);
  assert.equal(logs.length, 1);
});

test('hata metinleri enjekte edilen çeviriden geçer', () => {
  const {reporter, logs} = setup({translateMessage: (s) => s.replace('hata', 'HATA')});
  reporter.note('profile.title', 'bilinen hata geldi');
  reporter.report();
  assert.deepEqual(logs, [['[HATA] Profil: bilinen HATA geldi', 'açılış', false]]);
});
