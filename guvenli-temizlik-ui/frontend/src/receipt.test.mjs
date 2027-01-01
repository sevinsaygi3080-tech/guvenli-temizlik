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

test('cop kutusu bosaltma makbuzu blokla birlikte yakalanir', () => {
  const out = [
    '  Doğrulama: 2/2 yol artık yok',
    'Boşaltma makbuzu: 2 oturum, 1234 bayt kalıcı silindi.',
    '=== Silme makbuzu ===',
    'Makbuz özeti: çöp kutusu boşaltma: 2/2 oturum kalıcı silindi, 1 KB geri kazanıldı, doğrulanan 2/2',
    '=== Silme makbuzu sonu ===',
  ].join('\n');
  assert.deepEqual(receiptLines(out), [
    'Makbuz özeti: çöp kutusu boşaltma: 2/2 oturum kalıcı silindi, 1 KB geri kazanıldı, doğrulanan 2/2',
    'Boşaltma makbuzu: 2 oturum, 1234 bayt kalıcı silindi.',
  ]);
});

test('blok yokken Bosaltma makbuzu satiri da yakalanir', () => {
  assert.deepEqual(receiptLines('Boşaltma makbuzu: 1 oturum, 0 bayt kalıcı silindi.'), [
    'Boşaltma makbuzu: 1 oturum, 0 bayt kalıcı silindi.',
  ]);
});

test('deneme satırı makbuz kartına girer', () => {
  const out = [
    'Makbuz özeti: Toplam kazanç 6 KB (6000 bayt) | başarılı 2 | atlanan 0 | hatalı 0',
    'deneme: beklenen 6 KB (6000 bayt) · gerçekleşen 6 KB (6000 bayt) · tuttu',
  ].join('\n');
  assert.deepEqual(receiptLines(out), [
    'Makbuz özeti: Toplam kazanç 6 KB (6000 bayt) | başarılı 2 | atlanan 0 | hatalı 0',
    'deneme: beklenen 6 KB (6000 bayt) · gerçekleşen 6 KB (6000 bayt) · tuttu',
  ]);
});

test('boş ya da makbuzsuz çıktıda boş dizi', () => {
  assert.deepEqual(receiptLines(''), []);
  assert.deepEqual(receiptLines(null), []);
  assert.deepEqual(receiptLines('hiçbir şey silinmedi\n'), []);
});
