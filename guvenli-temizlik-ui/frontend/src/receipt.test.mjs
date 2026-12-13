import {test} from 'node:test';
import assert from 'node:assert/strict';
import {receiptLines} from './receipt.mjs';

test('yalnız Makbuz ve Doğrulama satırlarını alır', () => {
  const out = [
    '  Silindi: /-ev/a.bin',
    '  Doğrulama: 1/1 yol artık yok',
    '  Makbuz: önce 2 KB, sonra 0 B, kazanç 2 KB (2 bayt)',
    '  Doğrulama: yol hâlâ var (yeniden oluşturulmuş olabilir): /ev/b.bin',
    'Yapılandırma doğrulama: OK',
  ].join('\n');
  assert.deepEqual(receiptLines(out), [
    'Doğrulama: 1/1 yol artık yok',
    'Makbuz: önce 2 KB, sonra 0 B, kazanç 2 KB (2 bayt)',
    'Doğrulama: yol hâlâ var (yeniden oluşturulmuş olabilir): /ev/b.bin',
  ]);
});

test('boş ya da makbuzsuz çıktıda boş dizi', () => {
  assert.deepEqual(receiptLines(''), []);
  assert.deepEqual(receiptLines(null), []);
  assert.deepEqual(receiptLines('hiçbir şey silinmedi\n'), []);
});
