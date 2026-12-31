import {test} from 'node:test';
import assert from 'node:assert/strict';
import {filterLogLines, isErrorLine, lineMatches, highlightHTML, trLower} from './log-filter.mjs';

test('trLower Türkçe harfleri uzunluk koruyarak katlar', () => {
  assert.equal(trLower('UYARI'), 'uyarı');
  assert.equal(trLower('IŞIK'), 'ışık');
  assert.equal(trLower('İSTANBUL'), 'istanbul');
  assert.equal(trLower('HATA: 3'), 'hata: 3');
  assert.equal(trLower('UYARI').length, 'UYARI'.length);
  assert.equal(trLower('İ').length, 1);
});

test('isErrorLine anahtar sözcükleri yakalar', () => {
  assert.equal(isErrorLine('[UYARI] disk dolmak üzere'), true);
  assert.equal(isErrorLine('HATA: ölçüm başarısız'), true);
  assert.equal(isErrorLine('Sayım: bitti=2 hata=1'), true);
  assert.equal(isErrorLine('ölçülemedi: /var/crash'), true);
  assert.equal(isErrorLine('[FAIL] x'), true);
  assert.equal(isErrorLine('[OK] tamamlandı'), false);
  assert.equal(isErrorLine('Tahmini kazanç: 12 MB'), false);
});

test('satır eşleşmesi: sorgu ve yalnız hatalar VE ile birleşir', () => {
  const line = '[UYARI] disk dolmak üzere';
  assert.equal(lineMatches(line, {query: 'disk'}), true);
  assert.equal(lineMatches(line, {query: 'DİSK'}), true);
  assert.equal(lineMatches(line, {query: 'ağ'}), false);
  assert.equal(lineMatches(line, {errorsOnly: true}), true);
  assert.equal(lineMatches('[OK] disk temiz', {errorsOnly: true}), false);
  assert.equal(lineMatches(line, {query: 'disk', errorsOnly: true}), true);
  assert.equal(lineMatches(line, {query: 'yok', errorsOnly: true}), false);
  assert.equal(lineMatches(line, {}), true);
  assert.equal(lineMatches(line), true);
});

test('filterLogLines görünür satırları ve sayaçları döner', () => {
  const text = 'satır bir\nHATA: iki\nüç satır';
  assert.deepEqual(filterLogLines(text, {}), {lines: ['satır bir', 'HATA: iki', 'üç satır'], shown: 3, total: 3});
  assert.deepEqual(filterLogLines(text, {errorsOnly: true}), {lines: ['HATA: iki'], shown: 1, total: 3});
  assert.deepEqual(filterLogLines(text, {query: 'SATIR'}), {lines: ['satır bir', 'üç satır'], shown: 2, total: 3});
  assert.deepEqual(filterLogLines('', {}), {lines: [''], shown: 1, total: 1});
  assert.deepEqual(filterLogLines(null), {lines: [''], shown: 1, total: 1});
});

test('highlightHTML eşleşmeleri işaretler, etiketlere dokunmaz', () => {
  const html = '<span class="warn">[UYARI]</span> disk doldu';
  assert.equal(highlightHTML(html, 'uyarı'), '<span class="warn">[<mark>UYARI</mark>]</span> disk doldu');
  assert.equal(highlightHTML(html, 'warn'), '<span class="warn">[UYARI]</span> disk doldu');
  assert.equal(highlightHTML(html, ''), html);
  assert.equal(highlightHTML(html, 'yok'), html);
  assert.equal(highlightHTML(html, 'DİSK'), '<span class="warn">[UYARI]</span> <mark>disk</mark> doldu');
});

test('highlightHTML sorguyu kaçışlanmış biçimde arar (enjeksiyon yok)', () => {
  const out = highlightHTML('&lt;b&gt;x&lt;/b&gt;', '<b>');
  assert.equal(out, '<mark>&lt;b&gt;</mark>x&lt;/b&gt;');
});
