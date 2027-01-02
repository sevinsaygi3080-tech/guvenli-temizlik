import test from "node:test";
import assert from "node:assert/strict";

import {areaSummaryHTML, stepAreaChipHTML} from "./decision-area.mjs";

function escapeHTML(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}
const STR = {
  'area.loadError': 'Karar alanı okunamadı.',
  'area.summary': 'Seçilebilir {selectable}/{total} · kabulle kapalı {closed} · maddi uygulanamaz {material} · kayıtsız {unknown}',
  'area.noEvents': 'Daralma olayı kayıtlarda yok.',
  'area.eventLine': '{when} · {step} · {channel} · {code}',
  'area.stateClosed': 'kapalı',
  'area.stateUnavailable': 'uygulanamadı',
  'area.stateUnknown': 'kayıt yok',
  'area.channelAcceptance': 'kabul',
  'area.channelMaterial': 'maddi',
  'area.channelInfo': 'bilgisel',
};
function t(key, params = {}) {
  return (STR[key] || key).replace(/\{(\w+)\}/g, (_, k) => params[k] ?? "");
}

test("açık adımda çip yok; kapalı/uygulanamadı/bilinmiyor çip basar", () => {
  assert.equal(stepAreaChipHTML({state: "acik", channel: ""}, t, escapeHTML), "");
  assert.equal(stepAreaChipHTML(undefined, t, escapeHTML), "");
  assert.match(stepAreaChipHTML({state: "kapali", channel: "kabul", lastCode: "G3"}, t, escapeHTML), /kapalı · kabul · G3/);
  assert.match(stepAreaChipHTML({state: "uygulanamadi", channel: "maddi", lastCode: "G8"}, t, escapeHTML), /uygulanamadı · maddi · G8/);
  assert.match(stepAreaChipHTML({state: "bilinmiyor", channel: "bilgisel", lastCode: ""}, t, escapeHTML), /kayıt yok · bilgisel/);
});

test("özet sayıları ve olay dökümü gösterilir", () => {
  const html = areaSummaryHTML({
    total: 15, selectable: 14, closedAcceptance: 1, unavailableMaterial: 2, unknown: 11,
    steps: [], events: [
      {when: "2026-01-03 10:00:00", stepId: "crash", channel: "maddi", code: "G1"},
      {when: "2026-01-01 10:00:00", stepId: "pip", channel: "kabul", code: "G3"},
    ],
  }, t, escapeHTML);
  assert.match(html, /Seçilebilir 14\/15 · kabulle kapalı 1 · maddi uygulanamaz 2 · kayıtsız 11/);
  assert.match(html, /2026-01-03 10:00:00 · crash · maddi · G1/);
  assert.match(html, /pip · kabul · G3/);
});

test("olay yoksa boşluk söylenir; bilgi yoksa yüklenme hatası", () => {
  const empty = areaSummaryHTML({total: 15, selectable: 15, steps: [], events: []}, t, escapeHTML);
  assert.match(empty, /Daralma olayı kayıtlarda yok/);
  assert.match(areaSummaryHTML(null, t, escapeHTML), /Karar alanı okunamadı/);
});

test("olay alanları kaçışlanır", () => {
  const html = areaSummaryHTML({
    total: 1, selectable: 1, steps: [],
    events: [{when: "<b>", stepId: "<i>", channel: "maddi", code: "G1"}],
  }, t, escapeHTML);
  assert.ok(!html.includes("<b>") && !html.includes("<i>"));
  assert.match(html, /&lt;b&gt;/);
});
