import test from "node:test";
import assert from "node:assert/strict";

import {trialHistoryHTML, trialVerdictKey} from "./trial-history.mjs";
import {bytesToBigInt, escapeHTML, formatBytes, formatBytesBigInt} from "./scan-format.mjs";

const STR = {
  'trial.empty': 'Henüz deneme kaydı yok',
  'trial.expected': 'Beklenen',
  'trial.actual': 'Gerçekleşen',
  'trial.verdictOk': 'tuttu',
  'trial.verdictMiss': 'tutmadı',
  'trial.verdictUnknown': 'belirlenemiyor',
  'steps.gainUnmeasured': 'ölçülemedi',
};
function t(key, params = {}) {
  return (STR[key] || key).replace(/\{\w+\}/g, (m) => params[m.slice(1, -1)] ?? m);
}
const fmtBytes = (n) => `${n} B`;

function render(records) {
  return trialHistoryHTML(records, t, escapeHTML, fmtBytes);
}

test("kayıtlar beklenen/gerçekleşen/hüküm ile listelenir", () => {
  const html = render([
    {when: "2026-12-24 10:00:00", expectedBytes: 6000, actualBytes: 6000, verdict: "tuttu"},
    {when: "2026-12-23 10:00:00", expectedBytes: 6000, actualBytes: 3000, verdict: "tutmadı"},
  ]);
  assert.match(html, /2026-12-24 10:00:00/);
  assert.match(html, /Beklenen: 6000 B/);
  assert.match(html, /Gerçekleşen: 3000 B/);
  assert.match(html, /tuttu/);
  assert.match(html, /tutmadı/);
  assert.match(html, /trial-tuttu/);
  assert.match(html, /trial-tutmadi/);
});

test("ölçülemeyen hücre (-1) açıkça yazılır, hüküm olumlu sayılmaz", () => {
  const html = render([
    {when: "2026-12-24 10:00:00", expectedBytes: -1, actualBytes: -1, verdict: "belirlenemiyor"},
  ]);
  assert.match(html, /Beklenen: ölçülemedi/);
  assert.match(html, /Gerçekleşen: ölçülemedi/);
  assert.match(html, /belirlenemiyor/);
  assert.match(html, /trial-belirlenemiyor/);
});

test("tanınmayan hüküm belirlenemiyorluğa indirgenir", () => {
  assert.equal(trialVerdictKey("belki"), 'trial.verdictUnknown');
  assert.equal(trialVerdictKey(undefined), 'trial.verdictUnknown');
  const html = render([{when: "w", expectedBytes: 1, actualBytes: 1, verdict: "belki"}]);
  assert.match(html, /belirlenemiyor/);
  assert.ok(!html.includes("belki"));
});

test("kayıt yoksa boş durumu söylenir (uydurma satır yok)", () => {
  assert.match(render([]), /Henüz deneme kaydı yok/);
  assert.match(render(null), /Henüz deneme kaydı yok/);
  assert.match(render(undefined), /Henüz deneme kaydı yok/);
});

test("zaman damgası kaçışlanır", () => {
  const html = render([{when: "<script>x</script>", expectedBytes: 1, actualBytes: 1, verdict: "tuttu"}]);
  assert.ok(!html.includes("<script>"));
  assert.match(html, /&lt;script&gt;/);
});

test("bayt dizgeleri de kabul edilir (Go sözleşmesi, madde 6)", () => {
  const html = render([
    {when: "2026-12-24 10:00:00", expectedBytes: "6000", actualBytes: "3000", verdict: "tutmadı"},
    {when: "2026-12-23 10:00:00", expectedBytes: "-1", actualBytes: "-1", verdict: "belirlenemiyor"},
  ]);
  assert.match(html, /Beklenen: 6000 B/);
  assert.match(html, /Gerçekleşen: 3000 B/);
  assert.match(html, /Beklenen: ölçülemedi/);
  assert.match(html, /Gerçekleşen: ölçülemedi/);
});

test("2^53 üstü baytlar yuvarlanmaz: kesin ayrıştırma ve biçim", () => {
  // JS sayısı 9007199254740993'ü 9007199254740992'ye yuvarlardı; dizge+BigInt korunur.
  assert.equal(bytesToBigInt("9007199254740993"), 9007199254740993n);
  assert.equal(bytesToBigInt("9007199254740992"), 9007199254740992n);
  assert.notEqual(bytesToBigInt("9007199254740993"), bytesToBigInt("9007199254740992"));
  assert.equal(bytesToBigInt(Number.MAX_SAFE_INTEGER), 9007199254740991n);
  assert.equal(bytesToBigInt(9007199254740992), null, "güvensiz sayı kesin sanılmaz");
  assert.equal(bytesToBigInt("12.5"), null);
  assert.equal(bytesToBigInt(" 42 "), 42n);
  assert.equal(bytesToBigInt(undefined), null);
  assert.equal(formatBytesBigInt(9007199254740993n), "8192.0 TB");
  assert.equal(formatBytesBigInt(1536n), "1.5 KB");
  assert.equal(formatBytesBigInt(6000n), formatBytes(6000), "güvenli aralıkta eski biçimle birebir");
  assert.equal(formatBytesBigInt(0n), "0 B");

  const html = trialHistoryHTML(
    [{when: "w", expectedBytes: "9007199254740993", actualBytes: "9007199254740992", verdict: "tutmadı"}],
    t, escapeHTML, formatBytes,
  );
  assert.match(html, /8192\.0 TB/);
  assert.match(html, /tutmadı/);
});
