import test from 'node:test';
import assert from 'node:assert/strict';

import {createBootFailureCollector, createBootFailureReporter, errorText, summarizeBootFailures} from './boot-failures.mjs';

test('errorText: Error objects, plain strings and empty values', () => {
  assert.equal(errorText(new Error('boom')), 'boom');
  assert.equal(errorText('plain'), 'plain');
  assert.equal(errorText(null), '');
  assert.equal(errorText(undefined), '');
  assert.equal(errorText(42), '42');
});

test('collector notes failures in order and drains them', () => {
  const collector = createBootFailureCollector();
  assert.equal(collector.size, 0);
  collector.note('profile.title', new Error('profil yok'));
  collector.note('trash.title', 'çöp yok');
  assert.equal(collector.size, 2);
  assert.deepEqual(collector.drain(), [
    {nameKey: 'profile.title', message: 'profil yok'},
    {nameKey: 'trash.title', message: 'çöp yok'},
  ]);
  assert.equal(collector.size, 0);
  assert.deepEqual(collector.drain(), []);
});

const fakeT = (key) => ({'profile.title': 'Profil', 'trash.title': 'Çöp'}[key] ?? key);
const fakePlural = (key, count) => `${key}:${count}`;

test('summarizeBootFailures is null without failures', () => {
  assert.equal(summarizeBootFailures([], {t: fakeT, plural: fakePlural}), null);
  assert.equal(summarizeBootFailures(null, {t: fakeT, plural: fakePlural}), null);
});

test('summarizeBootFailures builds one status line and one log line per failure', () => {
  const collector = createBootFailureCollector();
  collector.note('profile.title', new Error('boom'));
  collector.note('trash.title', null);
  const summary = summarizeBootFailures(collector.drain(), {t: fakeT, plural: fakePlural});
  assert.equal(summary.count, 2);
  assert.equal(summary.statusText, 'boot.failed:2');
  assert.equal(summary.logText, '[HATA] Profil: boom\n[HATA] Çöp');
});

test('summarizeBootFailures passes messages through the injected translator', () => {
  const summary = summarizeBootFailures(
    [{nameKey: 'profile.title', message: 'bilinen hata'}],
    {t: fakeT, plural: fakePlural, translateMessage: (s) => s.toUpperCase()},
  );
  assert.equal(summary.logText, '[HATA] Profil: BILINEN HATA');
});

test('reporter shows one status + one closed log entry, then seals', () => {
  const statuses = [];
  const logs = [];
  const reporter = createBootFailureReporter({
    collector: createBootFailureCollector(),
    showStatus: (text, kind) => statuses.push([text, kind]),
    writeLog: (text, label, open) => logs.push([text, label, open]),
    t: fakeT,
    plural: fakePlural,
  });

  // Nothing noted: report is a no-op and seals the reporter.
  assert.equal(reporter.report(), null);
  assert.deepEqual(statuses, []);
  assert.deepEqual(logs, []);
  reporter.note('profile.title', new Error('geç'));
  assert.equal(reporter.pending, 0);
});

test('reporter aggregates all boot failures into a single report', () => {
  const statuses = [];
  const logs = [];
  const reporter = createBootFailureReporter({
    collector: createBootFailureCollector(),
    showStatus: (text, kind) => statuses.push([text, kind]),
    writeLog: (text, label, open) => logs.push([text, label, open]),
    t: fakeT,
    plural: fakePlural,
  });
  reporter.note('profile.title', new Error('boom'));
  reporter.note('trash.title', 'kapalı');
  assert.equal(reporter.pending, 2);

  const summary = reporter.report();
  assert.equal(summary.count, 2);
  assert.deepEqual(statuses, [['boot.failed:2', 'error']]);
  assert.deepEqual(logs, [['[HATA] Profil: boom\n[HATA] Çöp: kapalı', 'açılış', false]]);

  // Second report finds nothing left.
  assert.equal(reporter.report(), null);
  assert.equal(statuses.length, 1);
});
