import {test} from 'node:test';
import assert from 'node:assert/strict';
import {diskWarnings, LOW_DISK_FREE_BYTES, LOW_DISK_FREE_RATIO} from './insights.mjs';

const GB = 1024 ** 3;

test('oran eşiği altı uyarır', () => {
  const w = diskWarnings({disks: [{path: '/', totalBytes: 100 * GB, availableBytes: 4 * GB}]});
  assert.equal(w.length, 1);
  assert.equal(w[0].path, '/');
  assert.ok(w[0].freeRatio < LOW_DISK_FREE_RATIO);
});

test('mutlak eşik altı (küçük disk, oran yüksek olsa da) uyarır', () => {
  const w = diskWarnings({disks: [{path: '/boot', totalBytes: 8 * GB, availableBytes: LOW_DISK_FREE_BYTES - 1}]});
  assert.equal(w.length, 1);
});

test('sağlıklı disk uyarılmaz; eşikteki değerler sınırın üstü sayılır', () => {
  assert.deepEqual(diskWarnings({disks: [{path: '/', totalBytes: 100 * GB, availableBytes: 50 * GB}]}), []);
  assert.deepEqual(diskWarnings({disks: [{path: '/', totalBytes: 100 * GB, availableBytes: 5 * GB}]}), []);
  assert.deepEqual(diskWarnings({disks: [{path: '/', totalBytes: 20 * GB, availableBytes: LOW_DISK_FREE_BYTES}]}), []);
});

test('boş/eksik profilde çökmez', () => {
  assert.deepEqual(diskWarnings(null), []);
  assert.deepEqual(diskWarnings({}), []);
  assert.deepEqual(diskWarnings({disks: [{path: '/x', totalBytes: 0, availableBytes: 0}]}), []);
  assert.deepEqual(diskWarnings({disks: [null, {path: '/y', totalBytes: 10 * GB, availableBytes: 9 * GB}]}), []);
});
