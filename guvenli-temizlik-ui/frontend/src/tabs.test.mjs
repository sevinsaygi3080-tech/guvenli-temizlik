import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TAB_NAMES, isTabName, nextTabName, tabForCard } from './tabs.mjs';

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

test('nextTabName ok tuşlarıyla sararak ilerler/geriler', () => {
  assert.equal(nextTabName('temizlik', 'ArrowRight'), 'envanter');
  assert.equal(nextTabName('envanter', 'ArrowRight'), 'tarama');
  assert.equal(nextTabName('tarama', 'ArrowRight'), 'temizlik');
  assert.equal(nextTabName('temizlik', 'ArrowLeft'), 'tarama');
  assert.equal(nextTabName('tarama', 'ArrowLeft'), 'envanter');
});

test('nextTabName Home/End ilk ve son sekmeye gider', () => {
  assert.equal(nextTabName('tarama', 'Home'), 'temizlik');
  assert.equal(nextTabName('temizlik', 'End'), 'tarama');
});

test('nextTabName geçersiz tuş/sekmede null döner', () => {
  assert.equal(nextTabName('temizlik', 'Enter'), null);
  assert.equal(nextTabName('temizlik', 'ArrowDown'), null);
  assert.equal(nextTabName('yok', 'ArrowRight'), null);
  assert.equal(nextTabName(undefined, 'ArrowRight'), null);
});

test('isTabName yalnızca bilinen sekmeleri kabul eder', () => {
  for (const n of TAB_NAMES) assert.equal(isTabName(n), true);
  assert.equal(isTabName('gunluk'), false);
  assert.equal(isTabName(''), false);
  assert.equal(isTabName(undefined), false);
});
