// Arayüz durumu kalıcılığı (madde 4): son sekme + işaretli adımlar
// depodan geri yüklenir; bozuk/bilinmeyen değerler varsayılana düşer.
// Anahtarlar kalıcı sözleşmedir (testte sözel kilitli).

import test from "node:test";
import assert from "node:assert/strict";
import {registerBootLoader, loadJsdom, stubWails, bootMain} from "./test-harness.mjs";
import {UI_STEPS_KEY, UI_TAB_KEY, parseStoredSteps, parseStoredTab, serializeSteps} from "./ui-state.mjs";

registerBootLoader();

const JSDOM = await loadJsdom();
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

test("ui-state anahtarlari kalici sozlesme olarak kilitli", () => {
  assert.equal(UI_TAB_KEY, "gt-ui-tab");
  assert.equal(UI_STEPS_KEY, "gt-ui-steps");
});

test("parseStoredTab: yalnizca gecerli ana sekmeler", () => {
  assert.equal(parseStoredTab("temizlik"), "temizlik");
  assert.equal(parseStoredTab("tarama"), "tarama");
  assert.equal(parseStoredTab("sistem"), "sistem");
  for (const bad of ["yok-boyle", "", null, undefined, "TARAMA", " ozet", 3]) {
    assert.equal(parseStoredTab(bad), null, String(bad));
  }
});

test("parseStoredSteps: suzme, tekillesme, bozuk degerde null", () => {
  const known = ["apt", "tmpfiles", "journal"];
  assert.deepEqual(parseStoredSteps('["apt"]', known), ["apt"]);
  assert.deepEqual(parseStoredSteps('["apt","bilinmeyen","tmpfiles","apt",3,null]', known), ["apt", "tmpfiles"]);
  assert.deepEqual(parseStoredSteps("[]", known), [], "bos dizi gecerli secimdir");
  // Kayit yok / bozuk: null = varsayilan davranis (tum etkinler isaretli).
  assert.equal(parseStoredSteps(null, known), null);
  assert.equal(parseStoredSteps("", known), null);
  assert.equal(parseStoredSteps("bozuk-json", known), null);
  assert.equal(parseStoredSteps('{"apt":true}', known), null);
  assert.equal(parseStoredSteps('["apt"]', null), null, "bilinen kumesi yoksa kayit varsayilana duser");
  assert.equal(parseStoredSteps('["kaldirilmis-adim"]', known), null, "tum adimlar bilinmiyorsa varsayilan");
});

test("serializeSteps parseStoredSteps ile gidis-donus yapar", () => {
  const ids = ["apt", "journal"];
  assert.deepEqual(parseStoredSteps(serializeSteps(ids), ids), ids);
  assert.equal(serializeSteps(null), "[]");
  assert.equal(serializeSteps("apt"), "[]");
});

const shapes = {
  GetScriptVersion: "0.0.0-test",
  SystemProfile: {os: "linux", kernel: "6.x", cpu: "test-cpu", ramBytes: 1, disks: []},
  DoctorHealth: [],
  PendingPlan: null,
  LastTrial: null,
  GetAvailableSteps: [
    {id: "apt", label: "apt", semantics: "yeniden-indirilebilir", lastStatus: "", lastWhen: "", lastDetail: "", disabled: false, decisionAgeDays: -1, decisionReason: 0, potentialBytes: -1, potentialPartial: false, conditionChanged: false},
    {id: "tmpfiles", label: "tmpfiles", semantics: "yeniden-indirilebilir", lastStatus: "", lastWhen: "", lastDetail: "", disabled: false, decisionAgeDays: -1, decisionReason: 0, potentialBytes: -1, potentialPartial: false, conditionChanged: false},
  ],
  TrialHistory: [],
  DecisionArea: {total: 2, selectable: 2, closedAcceptance: 0, unavailableMaterial: 0, unknown: 2, steps: [], events: []},
};

function checkedByID(doc) {
  const out = {};
  doc.querySelectorAll(".step-cb").forEach((cb) => { out[cb.value] = cb.checked; });
  return out;
}

test("acilis: kayitli sekme ve adim secimi geri yuklenir, degisiklik kalici yazilir", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html lang="tr"><head><title>t</title></head><body><div id="app"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const {window} = dom;
  stubWails(window, shapes);
  const ls = window.localStorage;
  ls.setItem("gt-ui-tab", "tarama");
  ls.setItem("gt-ui-steps", '["apt"]');

  let doc = await bootMain(window);
  assert.equal(doc.getElementById("panel-tarama").hidden, false, "kayitli sekme (tarama) acilmali");
  assert.equal(doc.getElementById("tab-tarama").getAttribute("aria-selected"), "true");
  assert.equal(doc.getElementById("panel-temizlik").hidden, true);
  assert.deepEqual(checkedByID(doc), {apt: true, tmpfiles: false}, "kayitli secim: yalniz apt");

  // Seçim değişikliği depoya yazılır; sekme tıklaması da öyle.
  const aptCb = doc.querySelector('.step-cb[value="apt"]');
  aptCb.click();
  assert.equal(aptCb.checked, false);
  assert.equal(ls.getItem("gt-ui-steps"), "[]", "secim depoya yazilmali");
  doc.querySelector('.tab[data-tab="sistem"]').click();
  assert.equal(ls.getItem("gt-ui-tab"), "sistem", "sekme depoya yazilmali");

  // İkinci açılış: yazılan durum geri yüklenir.
  doc = await bootMain(window, "?boot=2");
  assert.equal(doc.getElementById("panel-sistem").hidden, false, "sistem sekmesi geri yuklenmeli");
  assert.deepEqual(checkedByID(doc), {apt: false, tmpfiles: false}, "bos secim korunmali");
});

test("acilis: bozuk sekme degeri varsayilan temizlik sekmesine duser; kayit yoksa tum etkinler isaretli", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html lang="tr"><head><title>t</title></head><body><div id="app"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const {window} = dom;
  stubWails(window, shapes);
  window.localStorage.setItem("gt-ui-tab", "yok-boyle");
  // gt-ui-steps anahtari yok: varsayilan davranis.
  const doc = await bootMain(window, "?boot=4");
  assert.equal(doc.getElementById("panel-temizlik").hidden, false, "bozuk sekme temizlige dusmeli");
  assert.deepEqual(checkedByID(doc), {apt: true, tmpfiles: true}, "kayitsiz secim: tum etkinler");
});
