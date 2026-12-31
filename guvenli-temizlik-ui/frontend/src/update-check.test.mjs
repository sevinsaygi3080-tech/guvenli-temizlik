import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  compareVersions, parseVersion, isNewerVersion, shouldCheckNow, updateCardVisible,
  UPDATE_CHECK_INTERVAL_MS,
} from './update-check.mjs';

test('parseVersion v önekini ve boşlukları kabul eder', () => {
  assert.deepEqual(parseVersion('1.0.80'), [1, 0, 80]);
  assert.deepEqual(parseVersion(' v1.2.3 '), [1, 2, 3]);
  assert.equal(parseVersion('1.0'), null);
  assert.equal(parseVersion(''), null);
  assert.equal(parseVersion(null), null);
  assert.equal(parseVersion('son-surum'), null);
});

test('compareVersions sıralaması', () => {
  assert.equal(compareVersions('1.0.81', '1.0.80'), 1);
  assert.equal(compareVersions('1.0.80', '1.0.81'), -1);
  assert.equal(compareVersions('1.0.80', '1.0.80'), 0);
  assert.equal(compareVersions('1.1.0', '1.0.99'), 1);
  assert.equal(compareVersions('2.0.0', '1.99.99'), 1);
  assert.equal(compareVersions('v1.0.81', '1.0.80'), 1);
});

test('bozuk sürüm karşılaştırması alarm üretmez', () => {
  assert.equal(compareVersions('bozuk', '1.0.0'), 0);
  assert.equal(isNewerVersion('bozuk', '1.0.0'), false);
  assert.equal(isNewerVersion('', '1.0.0'), false);
  assert.equal(isNewerVersion('1.0.81', ''), false);
});

test('shouldCheckNow önbellek yaşına bakar', () => {
  const now = 1_700_000_000_000;
  assert.equal(shouldCheckNow(null, now), true);
  assert.equal(shouldCheckNow({}, now), true);
  assert.equal(shouldCheckNow({at: now - 1000}, now), false);
  assert.equal(shouldCheckNow({at: now - UPDATE_CHECK_INTERVAL_MS - 1}, now), true);
  assert.equal(shouldCheckNow({at: now - UPDATE_CHECK_INTERVAL_MS}, now), true);
});

test('updateCardVisible kapatma ve sürüm kurallarına uyar', () => {
  assert.equal(updateCardVisible({current: '1.0.80', latest: '1.0.81', dismissed: null}), true);
  assert.equal(updateCardVisible({current: '1.0.81', latest: '1.0.81', dismissed: null}), false);
  assert.equal(updateCardVisible({current: '1.0.82', latest: '1.0.81', dismissed: null}), false);
  assert.equal(updateCardVisible({current: '1.0.80', latest: '1.0.81', dismissed: '1.0.81'}), false);
  assert.equal(updateCardVisible({current: '1.0.80', latest: '1.0.81', dismissed: '1.0.80'}), true);
  assert.equal(updateCardVisible({current: '', latest: '1.0.81', dismissed: null}), false);
  assert.equal(updateCardVisible({}), false);
  assert.equal(updateCardVisible(), false);
});
