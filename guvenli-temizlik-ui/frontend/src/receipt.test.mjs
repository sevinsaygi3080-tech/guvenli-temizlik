import {test} from 'node:test';
import assert from 'node:assert/strict';
import {receiptLines} from './receipt.mjs';

test('yalnız Makbuz, Doğrulama ve plan yaşam döngüsü satırlarını alır', () => {
  const out = [
    '  Silindi: /-ev/a.bin',
    '  Doğrulama: 1/1 yol artık yok',
    '  Makbuz: önce 2 KB, sonra 0 B, kazanç 2 KB (2 bayt)',
    '  Doğrulama: yol hâlâ var (yeniden oluşturulmuş olabilir): /ev/b.bin',
    'Yapılandırma doğrulama: OK',
    'Plan yaşam döngüsü: durum=yarim koşu=2 satır=5 silinen=3 eski=1 atlanan=1 hatalı=0',
  ].join('\n');
  assert.deepEqual(receiptLines(out), [
    'Doğrulama: 1/1 yol artık yok',
    'Makbuz: önce 2 KB, sonra 0 B, kazanç 2 KB (2 bayt)',
    'Doğrulama: yol hâlâ var (yeniden oluşturulmuş olabilir): /ev/b.bin',
    'Plan yaşam döngüsü: durum=yarim koşu=2 satır=5 silinen=3 eski=1 atlanan=1 hatalı=0',
  ]);
});

test('konsolide blok varsa yalnızca ozet satirlari (+ yasam dongusu) doner', () => {
  const out = [
    '  Makbuz: önce 2 KB, sonra 0 B, kazanç 2 KB (2 bayt)',
    '=== Silme makbuzu ===',
    'Makbuz özeti: apt: başarılı; kazanç: 2 KB; önce 2 KB, sonra 0 B',
    'Makbuz özeti: Toplam kazanç 2 KB (2 bayt) | başarılı 1 | atlanan 0 | hatalı 0',
    '=== Silme makbuzu sonu ===',
    'Plan yaşam döngüsü: durum=uygulandi koşu=1 satır=2 silinen=1 eski=1 atlanan=0 hatalı=0',
  ].join('\n');
  assert.deepEqual(receiptLines(out), [
    'Makbuz özeti: apt: başarılı; kazanç: 2 KB; önce 2 KB, sonra 0 B',
    'Makbuz özeti: Toplam kazanç 2 KB (2 bayt) | başarılı 1 | atlanan 0 | hatalı 0',
    'Plan yaşam döngüsü: durum=uygulandi koşu=1 satır=2 silinen=1 eski=1 atlanan=0 hatalı=0',
  ]);
});

test('boş ya da makbuzsuz çıktıda boş dizi', () => {
  assert.deepEqual(receiptLines(''), []);
  assert.deepEqual(receiptLines(null), []);
  assert.deepEqual(receiptLines('hiçbir şey silinmedi\n'), []);
});
