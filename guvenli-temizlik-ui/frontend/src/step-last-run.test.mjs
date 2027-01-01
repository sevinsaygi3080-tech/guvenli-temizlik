import test from "node:test";
import assert from "node:assert/strict";

import {lastRunChipHTML, skipRecheckHintHTML, SKIP_RECHECK_DAYS} from "./step-last-run.mjs";

function escapeHTML(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}
const STR = {
  'steps.lastRunOk': "Son koşum {when}: başarılı",
  'steps.lastRunError': "Son koşum {when}: hata",
  'steps.lastRunSkipped': "Son koşum {when}: atlandı",
  'steps.lastRunInterrupted': "Son koşum {when}: kesildi",
  'steps.skipStale': 'Kapatma kararı {days} gün önce alındı',
  'steps.skipNoRecord': 'gerekçe kayıtta yok',
  'steps.skipPotential': 'karardan sonra ölçülen potansiyel {bytes}', 
  'steps.lastRunUnmeasured': 'Son koşum {when}: kazanç ölçülemedi',
};
function t(key, params = {}) {
  return (STR[key] || key)
    .replace("{when}", params.when || "")
    .replace("{bytes}", params.bytes || "")
    .replace("{days}", String(params.days ?? ""));
}
const fmtBytes = (n) => `${n} B`;

function chip(step) {
  return lastRunChipHTML(step, t, escapeHTML);
}

test("bitti adımı çipli görünür (zaman + kazanç)", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "2026-12-24 10:00:00", lastDetail: "kazanç 1,2 MB"});
  assert.match(html, /Son koşum 2026-12-24 10:00:00: başarılı · kazanç 1,2 MB/);
  assert.match(html, /last-bitti/);
});

test("hata adımı hata sınıfıyla görünür", () => {
  const html = chip({id: "docker", lastStatus: "hata", lastWhen: "2026-12-23 09:00:00", lastDetail: "çıkış kodu 1"});
  assert.match(html, /Son koşum 2026-12-23 09:00:00: hata · çıkış kodu 1/);
  assert.match(html, /last-hata/);
});

test("atlandı kaydı görünür", () => {
  const html = chip({id: "journal", lastStatus: "atlandi", lastWhen: "2026-12-22 08:00:00", lastDetail: "0 B"});
  assert.match(html, /atlandı · 0 B/);
});

test("kesintide kalan adım kesildi olarak görünür", () => {
  const html = chip({id: "npm", lastStatus: "basladi", lastWhen: "2026-12-21 07:00:00", lastDetail: ""});
  assert.match(html, /kesildi/);
  assert.match(html, /last-basladi/);
});

test("hiç koşulmamış adımda çip yok", () => {
  assert.equal(chip({id: "pip"}), "");
  assert.equal(chip({id: "pip", lastStatus: ""}), "");
  assert.equal(chip({id: "pip", lastStatus: "bilinmeyen"}), "");
});

test("ayrıntı ve zaman HTML'den kaçar", () => {
  const html = chip({id: "apt", lastStatus: "hata", lastWhen: "<script>", lastDetail: "<b>x</b>"});
  assert.ok(!html.includes("<script>"));
  assert.ok(html.includes("&lt;script&gt;"));
});

test("eski kapatma kararı yeniden-inceleme ipucu gösterir", () => {
  const html = skipRecheckHintHTML({disabled: true, decisionAgeDays: 214}, t, escapeHTML);
  assert.match(html, /214 gün önce alındı/);
  assert.match(html, /step-recheck-hint/);
});

test("sınır: SKIP_RECHECK_DAYS dolunca ipucu, altında yok", () => {
  assert.notEqual(skipRecheckHintHTML({disabled: true, decisionAgeDays: SKIP_RECHECK_DAYS}, t, escapeHTML), "");
  assert.equal(skipRecheckHintHTML({disabled: true, decisionAgeDays: SKIP_RECHECK_DAYS - 1}, t, escapeHTML), "");
});

test("karar kaydı yoksa gerekçe yokluğu açıkça söylenir", () => {
  const html = skipRecheckHintHTML({disabled: true, decisionAgeDays: -1}, t, escapeHTML);
  assert.match(html, /gerekçe kayıtta yok/);
});

test("etkin adımda ve tanımsız yaşta ipucu yok", () => {
  assert.equal(skipRecheckHintHTML({disabled: false, decisionAgeDays: 500}, t, escapeHTML), "");
  assert.equal(skipRecheckHintHTML({disabled: true}, t, escapeHTML), "");
  assert.equal(skipRecheckHintHTML({}, t, escapeHTML), "");
});

test("koşul değişti tetikleyicisi potansiyeli gösterir", () => {
  const html = skipRecheckHintHTML(
    {disabled: true, decisionAgeDays: 3, conditionChanged: true, potentialBytes: 5000},
    t, escapeHTML, fmtBytes);
  assert.match(html, /karardan sonra ölçülen potansiyel 5000 B/);
});

test("kısmi potansiyel ≥ işaretiyle gösterilir", () => {
  const html = skipRecheckHintHTML(
    {disabled: true, decisionAgeDays: 3, conditionChanged: true, potentialBytes: 5000, potentialPartial: true},
    t, escapeHTML, fmtBytes);
  assert.match(html, /potansiyel ≥ 5000 B/);
});

test("tetikleyici varken yaş ipucundan önce gelir", () => {
  const html = skipRecheckHintHTML(
    {disabled: true, decisionAgeDays: 214, conditionChanged: true, potentialBytes: 5000},
    t, escapeHTML, fmtBytes);
  assert.match(html, /potansiyel/);
  assert.ok(!html.includes("214 gün"));
});

test("potansiyel sıfırken tetikleyici dalına girilmez", () => {
  assert.equal(skipRecheckHintHTML(
    {disabled: true, decisionAgeDays: 3, conditionChanged: true, potentialBytes: 0},
    t, escapeHTML, fmtBytes), "");
});

test("kazancı ölçülemeyen bitmiş koşum olumlu sayılmaz", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "2026-12-24 10:00:00", lastDetail: "kazanç ölçülemedi"});
  assert.match(html, /kazanç ölçülemedi/);
  assert.match(html, /last-bilinmiyor/);
  assert.ok(!html.includes("last-bitti"));
  // Ayrıntı aynı bilgiyi tekrarlamaz.
  assert.equal(html.split("ölçülemedi").length - 1, 1);
});
