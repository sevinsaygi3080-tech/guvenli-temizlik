import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  TAB_NAMES, INV_SUBTABS, TARAMA_SUBTABS, SUBTAB_LABELS,
  isTabName, isSubtab, nextTabName, nextSubtab, tabForCard,
  tabLabel, subtabLabel, subTabsHtml,
} from './tabs.mjs';

test('sekme adları ve kart eşlemesi', () => {
  assert.deepEqual(TAB_NAMES, ['temizlik', 'envanter', 'tarama', 'sistem']);
  assert.equal(tabForCard('invCard'), 'envanter');
  assert.equal(tabForCard('invGrowCard'), 'envanter');
  assert.equal(tabForCard('invFilesCard'), 'envanter');
  assert.equal(tabForCard('scanCard'), 'tarama');
  assert.equal(tabForCard('planCard'), 'temizlik');
  assert.equal(tabForCard('yokBoyleKart'), 'temizlik');
  assert.equal(tabForCard(undefined), 'temizlik');
});

test('nextTabName ok/Home/End ile gezinir, geçersizde null döner', () => {
  assert.equal(nextTabName('temizlik', 'ArrowRight'), 'envanter');
  assert.equal(nextTabName('tarama', 'ArrowRight'), 'sistem');
  assert.equal(nextTabName('sistem', 'ArrowRight'), 'temizlik');
  assert.equal(nextTabName('tarama', 'ArrowLeft'), 'envanter');
  assert.equal(nextTabName('temizlik', 'ArrowLeft'), 'sistem');
  assert.equal(nextTabName('tarama', 'Home'), 'temizlik');
  assert.equal(nextTabName('temizlik', 'End'), 'sistem');
  assert.equal(nextTabName('temizlik', 'Enter'), null);
  assert.equal(nextTabName('yok', 'ArrowRight'), null);
});

test('isTabName yalnızca bilinen sekmeleri kabul eder', () => {
  for (const n of TAB_NAMES) assert.equal(isTabName(n), true);
  assert.equal(isTabName('gunluk'), false);
  assert.equal(isTabName(undefined), false);
});

test('alt sekme listeleri HTML ile aynı sırayı taşır', () => {
  assert.deepEqual(INV_SUBTABS, ['ozet', 'buyuyen', 'dosyalar', 'klasorler']);
  assert.deepEqual(TARAMA_SUBTABS, ['kesif', 'uygulamalar']);
  for (const n of INV_SUBTABS) assert.equal(isSubtab(INV_SUBTABS, n), true);
  assert.equal(isSubtab(INV_SUBTABS, 'kesif'), false);
  assert.equal(isSubtab(null, 'ozet'), false);
});

test('nextSubtab klasörler sekmesine de ulaşır', () => {
  assert.equal(nextSubtab(INV_SUBTABS, 'dosyalar', 'ArrowRight'), 'klasorler');
  assert.equal(nextSubtab(INV_SUBTABS, 'klasorler', 'ArrowRight'), 'ozet');
  assert.equal(nextSubtab(INV_SUBTABS, 'ozet', 'ArrowLeft'), 'klasorler');
  assert.equal(nextSubtab(INV_SUBTABS, 'buyuyen', 'End'), 'klasorler');
  assert.equal(nextSubtab(TARAMA_SUBTABS, 'uygulamalar', 'ArrowRight'), 'kesif');
  assert.equal(nextSubtab(TARAMA_SUBTABS, 'kesif', 'End'), 'uygulamalar');
  assert.equal(nextSubtab(TARAMA_SUBTABS, 'ayarlar', 'ArrowRight'), null);
  assert.equal(nextSubtab(INV_SUBTABS, 'yok', 'ArrowRight'), null);
  assert.equal(nextSubtab([], 'ozet', 'ArrowRight'), null);
  assert.equal(nextSubtab(null, 'ozet', 'ArrowRight'), null);
});

test('tabLabel / subtabLabel rozeti yalnızca sıfırdan büyük sayıda', () => {
  assert.equal(tabLabel('Envanter', 0), 'Envanter');
  assert.equal(tabLabel('Envanter', 3), 'Envanter (3)');
  assert.equal(tabLabel('Envanter', undefined), 'Envanter');
  assert.equal(subtabLabel('klasorler', 0), 'Klasörler');
  assert.equal(subtabLabel('klasorler', 12), 'Klasörler (12)');
  assert.equal(subtabLabel('bilinmeyen', 2), 'bilinmeyen (2)');
  assert.equal(SUBTAB_LABELS.ozet, 'Özet');
});

test('subTabsHtml sekme desenini kurar (tablist/tab/tabpanel, roving)', () => {
  const esc = (v) => String(v);
  const html = subTabsHtml([{label: 'A', html: '<p>a</p>'}, {label: 'B', html: '<p>b</p>'}], esc);
  assert.ok(html.includes('role="tablist"'));
  assert.equal((html.match(/role="tab"/g) || []).length, 2);
  assert.equal((html.match(/role="tabpanel"/g) || []).length, 2);
  assert.ok(html.includes('aria-selected="true"'), 'ilk hap seçili');
  assert.ok(html.includes('aria-selected="false"'), 'ikinci hap seçili değil');
  assert.ok(html.includes('tabindex="0"'), 'seçili hap odakta');
  assert.ok(html.includes('tabindex="-1"'), 'seçilisiz hap roving dışında');
  // Karşılıklı bağlantı: tab -> panel -> tab
  const tabId = html.match(/id="(gen-subtab-\d+-tab-0)"/)[1];
  const panelId = html.match(/id="(gen-subtab-\d+-panel-0)"/)[1];
  assert.ok(html.includes(`aria-controls="${panelId}"`));
  assert.ok(html.includes(`aria-labelledby="${tabId}"`));
  // İkinci çağrı tekil önek üretir (yinelenen kimlik yok)
  const html2 = subTabsHtml([{label: 'C', html: ''}], esc);
  assert.ok(!html2.includes(tabId));
});
