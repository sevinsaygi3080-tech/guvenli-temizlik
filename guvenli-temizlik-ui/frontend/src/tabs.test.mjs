import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TAB_NAMES, isTabName, nextTabName, tabForCard } from './tabs.mjs';

test('sekme adları ve kart eşlemesi', () => {
  assert.deepEqual(TAB_NAMES, ['temizlik', 'envanter', 'tarama']);
  assert.equal(tabForCard('invCard'), 'envanter');
  assert.equal(tabForCard('scanCard'), 'tarama');
  assert.equal(tabForCard('planCard'), 'temizlik');
  assert.equal(tabForCard('yokBoyleKart'), 'temizlik');
  assert.equal(tabForCard(undefined), 'temizlik');
});

test('nextTabName ok/Home/End ile gezinir, geçersizde null döner', () => {
  assert.equal(nextTabName('temizlik', 'ArrowRight'), 'envanter');
  assert.equal(nextTabName('tarama', 'ArrowRight'), 'temizlik');
  assert.equal(nextTabName('temizlik', 'ArrowLeft'), 'tarama');
  assert.equal(nextTabName('tarama', 'Home'), 'temizlik');
  assert.equal(nextTabName('temizlik', 'End'), 'tarama');
  assert.equal(nextTabName('temizlik', 'Enter'), null);
  assert.equal(nextTabName('yok', 'ArrowRight'), null);
});

test('isTabName yalnızca bilinen sekmeleri kabul eder', () => {
  for (const n of TAB_NAMES) assert.equal(isTabName(n), true);
  assert.equal(isTabName('gunluk'), false);
  assert.equal(isTabName(undefined), false);
});
