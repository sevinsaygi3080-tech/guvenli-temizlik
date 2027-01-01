import test from "node:test";
import assert from "node:assert/strict";

import { barPercent, escapeHTML, formatBytes, growingSpots, growthForecastText, labelClass, signedDelta, sparklinePoints, spotSizeText, trendDelta } from "./scan-format.mjs";

test("formatBytes sınırlar ve birim eşikleri", () => {
  assert.equal(formatBytes(0), "0 B");
  assert.equal(formatBytes(-1024), "0 B");
  assert.equal(formatBytes(Number.NaN), "0 B");
  assert.equal(formatBytes(Number.POSITIVE_INFINITY), "0 B");
  assert.equal(formatBytes(1023), "1023 B");
  assert.equal(formatBytes(1024), "1.0 KB");
  assert.equal(formatBytes(1536), "1.5 KB");
  assert.equal(formatBytes(1024 * 1024), "1.0 MB");
  // 1 MiB'ın hemen altı KB olarak kalır; bilinen davranış.
  assert.equal(formatBytes(1024 * 1024 - 1), "1024.0 KB");
  assert.match(formatBytes(5e15), / TB$/);
  assert.equal(formatBytes("2048"), "0 B");
  assert.equal(formatBytes(undefined), "0 B");
});

test("spotSizeText ölçüm durumuna göre boyut ya da 'ölçülemedi' döner", () => {
  assert.equal(spotSizeText({ bytes: 0, status: "ok" }), "0 B");
  assert.equal(spotSizeText({ bytes: 1234567, status: "ok" }), "1.2 MB");
  assert.equal(spotSizeText({ bytes: undefined, status: "ok" }), "0 B");
  assert.equal(spotSizeText({ bytes: 4096, status: "partial" }), "4.0 KB (kısmi)");
  assert.equal(spotSizeText({ bytes: 4096, status: "denied" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096, status: "missing" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096, status: "error" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 1024, status: "OK" }), "ölçülemedi"); // büyük/küçük harf duyarlı
  assert.equal(spotSizeText({ bytes: 4096 }), "ölçülemedi");
  assert.equal(spotSizeText(null), "ölçülemedi");
});

test("signedDelta büyüme/küçülme/düz durumu sınıflandırır", () => {
  assert.deepEqual(signedDelta(1200000000), { text: "▲ +1.1 GB", kind: "up" });
  assert.deepEqual(signedDelta(-524288), { text: "▼ -512.0 KB", kind: "down" });
  assert.deepEqual(signedDelta(0), { text: "—", kind: "flat" });
  assert.deepEqual(signedDelta(null), { text: "—", kind: "flat" });
  assert.deepEqual(signedDelta(Number.NaN), { text: "—", kind: "flat" });
});

test("barPercent ölçekler ve sınırlar içinde tutar", () => {
  assert.equal(barPercent(500, 1000), 50);
  assert.equal(barPercent(1000, 1000), 100);
  assert.equal(barPercent(1500, 1000), 100);
  assert.equal(barPercent(1, 1000), 3);
  assert.equal(barPercent(0, 1000), 0);
  assert.equal(barPercent(-5, 1000), 0);
  assert.equal(barPercent(10, 0), 0);
  assert.equal(barPercent(Number.NaN, 100), 0);
});

test("labelClass etiketleri rozet sınıflarına eşler", () => {
  assert.equal(labelClass("eski-400g"), "lbl old");
  assert.equal(labelClass("korumali"), "lbl protected");
  assert.equal(labelClass("sparse"), "lbl sparse");
  assert.equal(labelClass("cache"), "lbl cache");
  assert.equal(labelClass("cop"), "lbl cache");
  assert.equal(labelClass("bilinmeyen"), "lbl");
  assert.equal(labelClass(null), "lbl");
});

test("sparklinePoints yetersiz/geçersiz girdide boş döner", () => {
  assert.equal(sparklinePoints([], 100, 32), "");
  assert.equal(sparklinePoints([5], 100, 32), "");
  assert.equal(sparklinePoints([1, 2], 0, 32), "");
});

test("sparklinePoints uçları içeride tutar ve düz seride ortalar", () => {
  assert.equal(sparklinePoints([0, 10], 100, 32), "0.0,30.0 100.0,2.0");
  assert.equal(sparklinePoints([7, 7, 7], 100, 32), "0.0,16.0 50.0,16.0 100.0,16.0");
});

test("trendDelta ilk-son farkı verir, yetersiz/değişimsizde null", () => {
  assert.deepEqual(trendDelta([100, 120, 150]), { first: 100, last: 150, delta: 50, points: 3 });
  assert.deepEqual(trendDelta([150, 100]), { first: 150, last: 100, delta: -50, points: 2 });
  assert.equal(trendDelta([100]), null);
  assert.equal(trendDelta([100, 100]), null);
  assert.equal(trendDelta(null), null);
});

test("escapeHTML özel karakterleri kaçırır", () => {
  assert.equal(escapeHTML(`<a href="x">'&'`), "&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;");
  assert.equal(escapeHTML(42), "42");
});

test("büyüyenler yalnızca aynı durumda ölçülen ve artanları alır", () => {
  const prev = [
    { path: "/var/log", bytes: 100, status: "ok" },
    { path: "/var/tmp", bytes: 50, status: "partial" },
    { path: "/var/lib/docker", bytes: 900, status: "ok" },
    { path: "/eski", bytes: 10, status: "ok" },
  ];
  const spots = [
    { path: "/var/log", bytes: 300, status: "ok", label: "Günlük" },
    { path: "/var/tmp", bytes: 80, status: "partial", label: "Geçici" },
    { path: "/var/lib/docker", bytes: 10, status: "ok", label: "Docker" },
    { path: "/eski", bytes: 0, status: "denied", label: "Yetkisiz" },
    { path: "/yeni", bytes: 500, status: "ok", label: "Önceki yok" },
  ];
  const got = growingSpots(spots, prev);
  assert.deepEqual(got.map((g) => [g.spot.path, g.delta]), [["/var/log", 200], ["/var/tmp", 30]]);
});

test("büyüyenler durum değişince ya da önceki tarama yoksa kıyaslamaz", () => {
  assert.deepEqual(growingSpots([{ path: "/a", bytes: 10, status: "ok" }], []), []);
  assert.deepEqual(growingSpots([{ path: "/a", bytes: 10, status: "ok" }], [{ path: "/a", bytes: 1, status: "partial" }]), []);
  assert.deepEqual(growingSpots([{ path: "/a", bytes: 10, status: "denied" }], [{ path: "/a", bytes: 1, status: "denied" }]), []);
  assert.deepEqual(growingSpots(null, null), []);
});

test("trendDelta sonlu olmayan değerleri eler, dizi olmayan girdide null döner", () => {
  assert.deepEqual(trendDelta([1, Number.NaN, 3]), { first: 1, last: 3, delta: 2, points: 2 });
  assert.equal(trendDelta("dizi-değil"), null);
});

test("sparklinePoints yükseklik sıfırsa boş döner, NaN noktaları eler", () => {
  assert.equal(sparklinePoints([1, 2], 100, 0), "");
  assert.equal(sparklinePoints([0, Number.NaN, 10], 100, 32), "0.0,30.0 100.0,2.0");
});

test("formatBytes TB üst sınırında değeri katlamayı sürdürür", () => {
  assert.equal(formatBytes(1024 ** 5), "1024.0 TB");
});

test("growthForecastText yalnız tahmin varken metin üretir", () => {
  const fakeT = (key, params) => `${params.perDay}|${params.size}`;
  assert.equal(growthForecastText({}, fakeT), "");
  assert.equal(growthForecastText(null, fakeT), "");
  assert.equal(growthForecastText({forecast30dBytes: 0, growthPerDayBytes: 1024}, fakeT), "▲ +1.0 KB|0 B");
  assert.equal(growthForecastText({growthPerDayBytes: -512}, fakeT), "▼ -512 B|0 B");
  assert.equal(growthForecastText({forecast30dBytes: 2048, growthPerDayBytes: 1024}, fakeT), "▲ +1.0 KB|2.0 KB");
  assert.equal(growthForecastText({forecast30dBytes: 512, growthPerDayBytes: -512}, fakeT), "▼ -512 B|512 B");
  assert.equal(growthForecastText({forecast30dBytes: 512}, fakeT), "—|512 B");
});

test("growthForecastText kuşak varken aralık anahtarını kullanır", () => {
  const bandT = (key, params) => `${key}|${params.lo}..${params.hi}`;
  assert.equal(
    growthForecastText({forecast30dBytes: 2048, growthPerDayBytes: 1024, forecastLo30dBytes: 1024, forecastHi30dBytes: 4096}, bandT),
    "scan.growthForecastBand|1.0 KB..4.0 KB"
  );
  // Üst sınır yoksa kuşak da yok: eski anahtar.
  const plainT = (key, params) => `${key}|${params.size}`;
  assert.equal(
    growthForecastText({forecast30dBytes: 2048, growthPerDayBytes: 1024}, plainT),
    "scan.growthForecast|2.0 KB"
  );
  // Geniş kuşakta alt sınır 0'a kenetlenir; kuşak yine de gösterilir.
  assert.equal(
    growthForecastText({forecast30dBytes: 2048, growthPerDayBytes: 1024, forecastLo30dBytes: 0, forecastHi30dBytes: 4096}, bandT),
    "scan.growthForecastBand|0 B..4.0 KB"
  );
});
