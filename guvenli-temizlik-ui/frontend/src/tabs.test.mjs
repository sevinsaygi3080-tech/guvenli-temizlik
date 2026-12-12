import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TAB_NAMES, isTabName, tabForCard } from './tabs.mjs';

test('sekme adları panel kimlikleriyle aynı sırada', () => {
  assert.deepEqual(TAB_NAMES, ['temizlik', 'envanter', 'tarama']);
});

test('envanter kartı envanter sekmesine düşer', () => {
  assert.equal(tabForCard('invCard'), 'envanter');
});

test('tarama kartı tarama sekmesine düşer', () => {
  assert.equal(tabForCard('scanCard'), 'tarama');
});

test('plan kartı temizlik sekmesine düşer', () => {
  assert.equal(tabForCard('planCard'), 'temizlik');
});

test('bilinmeyen kart kimliği temizlik sekmesine düşer', () => {
  assert.equal(tabForCard('yokBoyleKart'), 'temizlik');
  assert.equal(tabForCard(''), 'temizlik');
  assert.equal(tabForCard(undefined), 'temizlik');
});

test('isTabName yalnızca bilinen sekmeleri kabul eder', () => {
  for (const n of TAB_NAMES) assert.equal(isTabName(n), true);
  assert.equal(isTabName('gunluk'), false);
  assert.equal(isTabName(''), false);
  assert.equal(isTabName(undefined), false);
});
