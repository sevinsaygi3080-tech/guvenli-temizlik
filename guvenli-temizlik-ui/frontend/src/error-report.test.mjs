import {test} from 'node:test';
import assert from 'node:assert/strict';
import {buildErrorReport} from './error-report.mjs';
import {formatBytes} from './scan-format.mjs';

const at = new Date('2026-01-01T10:00:00Z');

test('tam veriyle bölümleri kurar', () => {
  const text = buildErrorReport({
    version: '1.0.80',
    profile: {
      os: 'Ubuntu 24.04',
      kernel: '6.8.0',
      cpu: 'Test CPU',
      cores: 8,
      ramTotalBytes: 16 * 1024 ** 3,
      ramAvailableBytes: 8 * 1024 ** 3,
      disks: [{path: '/', totalBytes: 100 * 1024 ** 3, usedBytes: 40 * 1024 ** 3, availableBytes: 60 * 1024 ** 3}],
    },
    findings: [
      {level: 'OK', text: 'Python bulundu'},
      {level: 'UYARI', text: 'eski önbellek'},
    ],
    journalText: 'Sayım: bitti=2 atlandi=0 hata=0 bekliyor=0 kesintide=0 toplam=2',
    generatedAt: at,
  });
  assert.match(text, /^Güvenli Temizlik — teknik rapor\n/);
  assert.match(text, /Oluşturma: 2026-01-01T10:00:00\.000Z/);
  assert.match(text, /Sürüm \(betik\): 1\.0\.80/);
  assert.match(text, /OS: Ubuntu 24\.04/);
  assert.match(text, /Kernel: 6\.8\.0/);
  assert.match(text, /CPU: Test CPU \(8 çekirdek\)/);
  assert.match(text, new RegExp(`RAM: ${formatBytes(16 * 1024 ** 3)} \\(boşta ${formatBytes(8 * 1024 ** 3)}\\)`));
  assert.match(text, /Disk \/: .* kullanıldı, .* boş/);
  assert.match(text, /\[OK\] Python bulundu/);
  assert.match(text, /\[UYARI\] eski önbellek/);
  assert.match(text, /Sayım: bitti=2/);
  assert.ok(text.endsWith('\n'));
  assert.ok(!text.endsWith('\n\n'));
});

test('eksik veride yer tutucularla çökmez', () => {
  const text = buildErrorReport({generatedAt: at});
  assert.match(text, /Sürüm \(betik\): —/);
  assert.match(text, /\(sistem bilgisi alınamadı\)/);
  assert.match(text, /\(bulgu yok ya da sağlık denetimi koşulamadı\)/);
  assert.match(text, /\(günlük kaydı yok\)/);
  assert.equal(buildErrorReport(), buildErrorReport({}));
});

test('uzun günlüğün sonunu koruyup başını kırpar', () => {
  const journal = 'x'.repeat(9000) + 'SON-SATIR';
  const text = buildErrorReport({journalText: journal, generatedAt: at});
  assert.ok(text.includes('…\n'));
  assert.ok(text.includes('SON-SATIR'));
  assert.ok(!text.includes('x'.repeat(9000)));
});

test('çekirdeksiz profil satırları atlanır, diskler listelenir', () => {
  const text = buildErrorReport({
    profile: {disks: [{path: '/home', totalBytes: 1024, usedBytes: 512, availableBytes: 512}]},
    generatedAt: at,
  });
  assert.ok(!text.includes('Kernel:'));
  assert.match(text, /Disk \/home:/);
});
