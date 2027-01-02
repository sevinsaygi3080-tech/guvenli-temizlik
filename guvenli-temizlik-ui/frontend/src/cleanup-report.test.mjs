// Temizlik raporu kurucusu (madde 8): plan beklentisi + adım dökümü +
// hariç tutulan yollar + makbuz satırları tek metinde; eksik veri çökmemeli,
// boş bölümler uydurulmamalı.

import test from "node:test";
import assert from "node:assert/strict";

import {buildCleanupReport} from "./cleanup-report.mjs";
import {formatBytes} from "./scan-format.mjs";

const STR = {
  'cleanupReport.title': 'Temizlik raporu',
  'cleanupReport.generated': 'Oluşturma',
  'cleanupReport.version': 'Sürüm',
  'cleanupReport.secSummary': 'Özet',
  'cleanupReport.secSteps': 'Adımlar',
  'cleanupReport.secExcluded': 'Hariç tutulan yollar',
  'cleanupReport.secReceipt': 'Makbuzlar (betik çıktısı)',
  'cleanupReport.noReceipt': '(çıktıda makbuz satırı yok)',
  'cleanupReport.files': 'Dosya',
  'cleanupReport.expectedGain': 'Beklenen kazanç',
  'steps.gainUnmeasured': 'ölçülemedi',
};
function t(key, params = {}) {
  return (STR[key] || key).replace(/\{\w+\}/g, (m) => params[m.slice(1, -1)] ?? m);
}

const basePlan = {
  fileCount: 42,
  totalBytes: 2048,
  steps: [
    {id: "apt", count: 12, bytes: 1024},
    {id: "tmpfiles", count: 30, bytes: 1024},
  ],
};

test("rapor: özet, adımlar, hariç tutulanlar ve makbuz satırları", () => {
  const text = buildCleanupReport({
    plan: basePlan,
    output: "Makbuz özeti: 40 dosya silindi\nDoğrulama: tamam\nrastgele log satırı\n",
    excludedPaths: ["/home/u/korunan.txt"],
    version: "1.0.92",
    generatedAt: new Date("2026-12-24T10:00:00Z"),
    t, formatBytes,
  });
  assert.ok(text.startsWith("Temizlik raporu\n"));
  assert.match(text, /Oluşturma: 2026-12-24T10:00:00\.000Z/);
  assert.match(text, /Sürüm: 1\.0\.92/);
  assert.match(text, /Dosya: 42/);
  assert.match(text, /Beklenen kazanç: 2\.0 KB/);
  assert.match(text, /Adımlar: 2/);
  assert.match(text, /- apt: 12 · 1\.0 KB/);
  assert.match(text, /- tmpfiles: 30 · 1\.0 KB/);
  assert.match(text, /Hariç tutulan yollar ==\n- \/home\/u\/korunan\.txt/);
  assert.match(text, /Makbuz özeti: 40 dosya silindi/);
  // receiptLines sözleşmesi: özet varsa ayrı Doğrulama satırı tekrarlanmaz.
  assert.ok(!text.includes("Doğrulama: tamam"));
  assert.ok(!text.includes("rastgele log satırı"), "makbuz dışı log satırı rapora girmemeli");
  assert.ok(text.endsWith("\n"));
});

test("rapor: hariç tutulan yoksa bölüm yazılmaz; makbuz yoksa açıkça söylenir", () => {
  const text = buildCleanupReport({
    plan: basePlan, output: "sadece log", excludedPaths: [],
    version: "1", generatedAt: null, t, formatBytes,
  });
  assert.ok(!text.includes("Hariç tutulan yollar =="));
  assert.match(text, /\(çıktıda makbuz satırı yok\)/);
  assert.match(text, /Oluşturma: —/);
});

test("rapor: eksik plan alanları çökmeden varsayılan yazılır", () => {
  const text = buildCleanupReport({
    plan: null, output: undefined, excludedPaths: undefined,
    version: undefined, generatedAt: undefined, t, formatBytes,
  });
  assert.match(text, /Dosya: 0/);
  assert.match(text, /Beklenen kazanç: 0 B/);
  assert.match(text, /Sürüm: —/);
  assert.match(text, /\(çıktıda makbuz satırı yok\)/);
});

test("rapor: ölçülemeyen adım baytı uydurulmaz", () => {
  const text = buildCleanupReport({
    plan: {fileCount: 1, totalBytes: -1, steps: [{id: "dup", count: 5, bytes: -1}]},
    output: "", excludedPaths: [], version: "1", generatedAt: null, t, formatBytes,
  });
  assert.match(text, /- dup: 5 · ölçülemedi/);
});
