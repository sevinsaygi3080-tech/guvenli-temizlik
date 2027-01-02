import test from "node:test";
import assert from "node:assert/strict";

import {decisionReasonHTML, lastRunChipHTML, skipRecheckHintHTML, lockVerdictHTML, SKIP_RECHECK_DAYS} from "./step-last-run.mjs";
import {escapeHTML} from "./scan-format.mjs";

const STR = {
  'steps.lastRunOk': "Son koşum {when}: başarılı",
  'steps.lastRunError': "Son koşum {when}: hata",
  'steps.lastRunSkipped': "Son koşum {when}: atlandı",
  'steps.lastRunInterrupted': "Son koşum {when}: kesildi",
  'steps.skipStale': 'Kapatma kararı {days} gün önce alındı',
  'steps.skipNoRecord': 'gerekçe kayıtta yok',
  'steps.skipPotential': 'karardan sonra ölçülen potansiyel {bytes}',
  'steps.lockVerdictLock': 'Kilitlenme hükmü: kilitlenme (üç koşul birlikte kayıtta)',
  'steps.lockVerdictUnknown': 'Kilitlenme hükmü: belirlenemiyor',
  'steps.lockMissingLabel': 'eksik koşullar',
  'steps.lockMissingReason': 'kabul içeriğinde tutarsızlık',
  'steps.lockMissingFunction': 'karşılaştırmayı kapatan işlevin karar kaydı',
  'steps.lockMissingNewInfo': 'yeni bilgi karşısında gerekçesiz süreklilik',
  'steps.detailG1': 'ölçülen 0 B',
  'steps.detailG2': 'eşik altı: {bytes}',
  'steps.detailG3': 'kullanıcı atladı',
  'steps.detailG4': 'çıkış kodu {code}; kazanç {gain}',
  'steps.detailG5': 'ölçüm arttı; kazanç {gain}',
  'steps.detailG6': 'kazanç {gain}',
  'steps.detailG7': 'araç yok',
  'steps.detailG8': 'yol yok',
  'steps.detailG9': 'kaynak yok',
  'steps.gainUnmeasured': 'ölçülemedi',
  'steps.reasonNeeded': 'Sistem için gerekli',
  'steps.reasonLater': 'Sonra bakarım',
  'steps.reasonRisky': 'Riskli buluyorum',
  'steps.decisionReason': 'Gerekçe: {reason}', 
  'steps.lastRunUnmeasured': 'Son koşum {when}: kazanç ölçülemedi',
};
function t(key, params = {}) {
  return (STR[key] || key).replace(/\{(\w+)\}/g, (_, k) => params[k] ?? "");
}
const fmtBytes = (n) => `${n} B`;

function chip(step) {
  return lastRunChipHTML(step, t, escapeHTML, fmtBytes);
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

test("kodlu G6 ayrıntısı etiketle gösterilir, ham kod görünmez", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "2026-12-24 10:00:00", lastDetail: "G6:5000"});
  assert.match(html, /kazanç 5000 B/);
  assert.ok(!html.includes("G6:5000"));
});

test("18 basamağı aşan bayt yükü ham kalır (taşma koruması)", () => {
  const big19 = "G6:" + "9".repeat(19);
  const html19 = chip({id: "apt", lastStatus: "bitti", lastWhen: "w", lastDetail: big19});
  assert.ok(html19.includes(big19), "19 basamaklı yük ham gösterilmeli");
  const big4000 = "G6:" + "9".repeat(4000);
  const html4000 = chip({id: "apt", lastStatus: "bitti", lastWhen: "w", lastDetail: big4000});
  assert.ok(html4000.includes(big4000));
  const ok18 = "G6:" + "9".repeat(18);
  assert.ok(!chip({id: "apt", lastStatus: "bitti", lastWhen: "w", lastDetail: ok18}).includes(ok18),
    "18 basamaklı yük biçimlenmeli");
});

test("G6:- ölçülemeyen sayılır (M3), ayrıntı tekrarlanmaz", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "2026-12-24 10:00:00", lastDetail: "G6:-"});
  assert.match(html, /kazanç ölçülemedi/);
  assert.match(html, /last-bilinmiyor/);
  assert.ok(!html.includes("G6"));
});

test("G2 eşik-altı baytı biçimler, G1/G3 etiketlenir", () => {
  assert.match(chip({id: "apt", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G2:300"}), /eşik altı: 300 B/);
  assert.match(chip({id: "apt", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G1"}), /ölçülen 0 B/);
  assert.match(chip({id: "apt", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G3"}), /kullanıcı atladı/);
});

test("G4 hata kodu+kazancı, G5 büyüme kazancını gösterir", () => {
  assert.match(chip({id: "docker", lastStatus: "hata", lastWhen: "w", lastDetail: "G4:1:-"}), /çıkış kodu 1; kazanç ölçülemedi/);
  assert.match(chip({id: "docker", lastStatus: "hata", lastWhen: "w", lastDetail: "G5:0"}), /ölçüm arttı; kazanç 0 B/);
});

test("pencere kodları (G7/G8/G9) etiketle gösterilir, ham kod görünmez", () => {
  assert.match(chip({id: "npm", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G7"}), /araç yok/);
  assert.match(chip({id: "pip", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G8"}), /yol yok/);
  assert.match(chip({id: "docker", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G9"}), /kaynak yok/);
  assert.ok(!chip({id: "npm", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G7"}).includes("G7"));
});

test("tanınmayan kod ham gösterilir, ölçülemeyen sayılmaz", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "w", lastDetail: "G0"});
  assert.match(html, /G0/);
  assert.ok(!html.includes("last-bilinmiyor"));
});

test("eksik/fazla yüklü kod yorumlanmaz, ham gösterilir", () => {
  assert.match(chip({id: "docker", lastStatus: "hata", lastWhen: "w", lastDetail: "G4:1"}), /G4:1/);
  assert.match(chip({id: "apt", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G1:5"}), /G1:5/);
  assert.match(chip({id: "npm", lastStatus: "atlandi", lastWhen: "w", lastDetail: "G7:5"}), /G7:5/);
  const bare = chip({id: "apt", lastStatus: "bitti", lastWhen: "w", lastDetail: "G6"});
  assert.match(bare, /G6/);
  assert.ok(!bare.includes("last-bilinmiyor"));
});

test("kayıtlı gerekçe kartta görünür; gerekçesizde satır yok", () => {
  assert.match(decisionReasonHTML({decisionReason: 1}, t, escapeHTML), /Gerekçe: Sistem için gerekli/);
  assert.match(decisionReasonHTML({decisionReason: 2}, t, escapeHTML), /Sonra bakarım/);
  assert.match(decisionReasonHTML({decisionReason: 3}, t, escapeHTML), /Riskli buluyorum/);
  assert.equal(decisionReasonHTML({decisionReason: 0}, t, escapeHTML), "");
  assert.equal(decisionReasonHTML({}, t, escapeHTML), "");
  assert.equal(decisionReasonHTML({decisionReason: 9}, t, escapeHTML), "");
});

test("kazancı ölçülemeyen bitmiş koşum olumlu sayılmaz", () => {
  const html = chip({id: "apt", lastStatus: "bitti", lastWhen: "2026-12-24 10:00:00", lastDetail: "kazanç ölçülemedi"});
  assert.match(html, /kazanç ölçülemedi/);
  assert.match(html, /last-bilinmiyor/);
  assert.ok(!html.includes("last-bitti"));
  // Ayrıntı aynı bilgiyi tekrarlamaz.
  assert.equal(html.split("ölçülemedi").length - 1, 1);
});

test("kilitlenme hükmü üç koşul birlikteyse kurulur", () => {
  const html = lockVerdictHTML(
    {disabled: true, lockVerdict: "kilitlenme", lockMissing: []}, t, escapeHTML);
  assert.match(html, /Kilitlenme hükmü: kilitlenme/);
  assert.match(html, /lock-established/);
});

test("hüküm kurulamıyorsa eksik koşullar tek tek adlandırılır", () => {
  const html = lockVerdictHTML(
    {disabled: true, lockVerdict: "belirlenemiyor", lockMissing: ["reason", "newInfo"]}, t, escapeHTML);
  assert.match(html, /belirlenemiyor/);
  assert.match(html, /kabul içeriğinde tutarsızlık/);
  assert.match(html, /yeni bilgi karşısında gerekçesiz süreklilik/);
  assert.ok(!html.includes("kapatan işlevin karar kaydı"));
});

test("bilinmeyen eksik kod hükme sızmaz", () => {
  const html = lockVerdictHTML(
    {disabled: true, lockVerdict: "belirlenemiyor", lockMissing: ["bozuk"]}, t, escapeHTML);
  assert.match(html, /belirlenemiyor/);
  assert.ok(!html.includes("bozuk"));
  assert.ok(!html.includes("eksik koşullar"));
});

test("açık adımda ve hüküm yokken kilitlenme satırı basılmaz", () => {
  assert.equal(lockVerdictHTML({disabled: false, lockVerdict: "kilitlenme"}, t, escapeHTML), "");
  assert.equal(lockVerdictHTML({disabled: true}, t, escapeHTML), "");
  assert.equal(lockVerdictHTML({}, t, escapeHTML), "");
});
