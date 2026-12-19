import test from "node:test";
import assert from "node:assert/strict";

import { barPercent, escapeHTML, formatBytes, growingSpots, labelClass, signedDelta, sparklinePoints, spotSizeText, trendDelta } from "./scan-format.mjs";

test("ölçülemeyen konum 'ölçülemedi' yazar", () => {
  const denied = {
    path: "/var/lib/docker",
    label: "Docker imajları",
    hint: "docker system prune",
    step: "",
    bytes: 0,
    status: "denied",
  };
  assert.equal(spotSizeText(denied), "ölçülemedi");
});

test("bilinmeyen ya da eksik durum boyut uydurmaz", () => {
  assert.equal(spotSizeText({ bytes: 4096, status: "partial" }), "4.0 KB (kısmi)");
  assert.equal(spotSizeText({ bytes: 4096, status: "missing" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096, status: "error" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096 }), "ölçülemedi");
  assert.equal(spotSizeText(null), "ölçülemedi");
});

test("formatBytes sınırları: sıfır, negatif, NaN, birim eşikleri", () => {
  assert.equal(formatBytes(0), "0 B");
  assert.equal(formatBytes(-1024), "0 B");
  assert.equal(formatBytes(Number.NaN), "0 B");
  assert.equal(formatBytes(Number.POSITIVE_INFINITY), "0 B");
  assert.equal(formatBytes(1023), "1023 B");
  assert.equal(formatBytes(1024), "1.0 KB");
  assert.match(formatBytes(5e15), / TB$/);
});

test("formatBytes ek sınırlar: MB eşiği altı, dizge ve eksik girdiler", () => {
  assert.equal(formatBytes(1024 * 1024), "1.0 MB");
  assert.equal(formatBytes(1536), "1.5 KB");
  // 1 MiB'ın hemen altı KB olarak kalır ve "1024.0 KB" yazar; bilinen davranış.
  assert.equal(formatBytes(1024 * 1024 - 1), "1024.0 KB");
  assert.equal(formatBytes("2048"), "0 B");
  assert.equal(formatBytes(undefined), "0 B");
  assert.equal(formatBytes(null), "0 B");
});

test("spotSizeText durum karşılaştırması büyük/küçük harfe duyarlıdır", () => {
  assert.equal(spotSizeText({ bytes: 1024, status: "OK" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: undefined, status: "ok" }), "0 B");
});

test("signedDelta büyüme/küçülme/bilinmeyen farkı sınıflandırır", () => {
  assert.deepEqual(signedDelta(1200000000), { text: "▲ +1.1 GB", kind: "up" });
  assert.deepEqual(signedDelta(-524288), { text: "▼ -512.0 KB", kind: "down" });
  assert.deepEqual(signedDelta(0), { text: "—", kind: "flat" });
  assert.deepEqual(signedDelta(null), { text: "—", kind: "flat" });
  assert.deepEqual(signedDelta(undefined), { text: "—", kind: "flat" });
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
  assert.equal(barPercent(10, undefined), 0);
});

test("labelClass etiketleri rozet sınıflarına eşler", () => {
  assert.equal(labelClass("eski-400g"), "lbl old");
  assert.equal(labelClass("korumali"), "lbl protected");
  assert.equal(labelClass("sparse"), "lbl sparse");
  assert.equal(labelClass("cache"), "lbl cache");
  assert.equal(labelClass("cop"), "lbl cache");
  assert.equal(labelClass("bilinmeyen"), "lbl");
  assert.equal(labelClass(""), "lbl");
  assert.equal(labelClass(null), "lbl");
  assert.equal(labelClass(undefined), "lbl");
});

test("ölçülen konum boyutunu biçimlendirir", () => {
  assert.equal(spotSizeText({ bytes: 0, status: "ok" }), "0 B");
  assert.equal(spotSizeText({ bytes: 1234567, status: "ok" }), "1.2 MB");
  assert.equal(formatBytes(39672173052), "36.9 GB");
});

test("kıvılcım çizgisi yetersiz girdide boş döner", () => {
  assert.equal(sparklinePoints([], 100, 32), "");
  assert.equal(sparklinePoints([5], 100, 32), "");
  assert.equal(sparklinePoints("x", 100, 32), "");
  assert.equal(sparklinePoints([1, 2], 0, 32), "");
  assert.equal(sparklinePoints([1, 2], 100, 0), "");
});

test("kıvılcım çizgisi uçları içeride tutar", () => {
  assert.equal(sparklinePoints([0, 10], 100, 32), "0.0,30.0 100.0,2.0");
});

test("düz seride kıvılcım çizgisi ortada yatay durur", () => {
  assert.equal(sparklinePoints([7, 7, 7], 100, 32), "0.0,16.0 50.0,16.0 100.0,16.0");
});

test("eğilim: ilk-son farkı ve nokta sayısı", () => {
  assert.deepEqual(trendDelta([100, 120, 150]), { first: 100, last: 150, delta: 50, points: 3 });
  assert.deepEqual(trendDelta([150, 100]), { first: 150, last: 100, delta: -50, points: 2 });
});

test("eğilim: yetersiz ya da değişimsiz seride null", () => {
  assert.equal(trendDelta([100]), null);
  assert.equal(trendDelta([100, 100]), null);
  assert.equal(trendDelta(null), null);
  assert.equal(trendDelta("x"), null);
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
