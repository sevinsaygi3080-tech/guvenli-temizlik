import test from "node:test";
import assert from "node:assert/strict";

import {lastRunChipHTML} from "./step-last-run.mjs";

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
};
function t(key, {when}) {
  return STR[key].replace("{when}", when || "");
}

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
