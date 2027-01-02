// İlk açılış rehberliği (Madde 12): işaret yoksa kart gösterilir,
// "Anladım" işareti yazar ve gizler; işaretli ikinci açılışta kart çıkmaz.
// Karar fonksiyonu DOM'suz, kart davranışı jsdom açılışıyla kilitlenir.

import test from "node:test";
import assert from "node:assert/strict";
import {registerBootLoader, loadJsdom, stubWails, bootMain} from "./test-harness.mjs";
import {FIRST_RUN_KEY, shouldShowFirstRun} from "./first-run.mjs";

registerBootLoader();

const JSDOM = await loadJsdom();
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

test("shouldShowFirstRun: yalnız '1' işareti gizler", () => {
  // Anahtar kalıcı sözleşmedir: değişirse mevcut kullanıcılar kartı yeniden görür.
  assert.equal(FIRST_RUN_KEY, "gt-first-run-seen");
  assert.equal(shouldShowFirstRun("1"), false);
  assert.equal(shouldShowFirstRun(null), true);
  assert.equal(shouldShowFirstRun(""), true);
  assert.equal(shouldShowFirstRun("0"), true);
  assert.equal(shouldShowFirstRun(undefined), true);
});

test("ilk açılış kartı: görünür, kapatılır, ikinci açılışta çıkmaz", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html lang="tr"><head><title>t</title></head><body><div id="app"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const {window} = dom;

  const shapes = {
    GetScriptVersion: "0.0.0-test",
    SystemProfile: {os: "linux", kernel: "6.x", cpu: "test-cpu", ramBytes: 1, disks: []},
    DoctorHealth: [],
    PendingPlan: null,
    LastTrial: null,
    GetAvailableSteps: [{
      id: "apt", label: "apt", semantics: "yeniden-indirilebilir",
      lastStatus: "", lastWhen: "", lastDetail: "",
      disabled: false, decisionAgeDays: -1, decisionReason: 0,
      potentialBytes: -1, potentialPartial: false, conditionChanged: false,
    }],
    TrialHistory: [],
    DecisionArea: {total: 1, selectable: 1, closedAcceptance: 0, unavailableMaterial: 0, unknown: 1, steps: [], events: []},
  };
  stubWails(window, shapes);

  const doc = await bootMain(window);

  // İlk açılış: temizlik panelinin ilk öğesi olarak görünür kart.
  const card = doc.getElementById("first-run-card");
  assert.ok(card, "ilk açılış kartı yer tutucusu yok");
  assert.equal(card.hidden, false, "işaret yokken kart görünmeli");
  assert.ok(card.closest("#panel-temizlik"), "kart temizlik panelinde olmalı");
  assert.ok(card.querySelector("h2")?.textContent.trim(), "kart başlığı boş");
  assert.equal(card.querySelectorAll(".first-run-steps li").length, 3, "üç adım listelenmeli");
  const dismiss = doc.getElementById("first-run-dismiss");
  assert.ok(dismiss?.textContent.trim(), "kapatma düğmesi adsız");

  // Baska pencerede kapatma isareti yazilirsa storage olayi bu pencereyi de gizler.
  const storageEvent = typeof window.StorageEvent === "function"
    ? new window.StorageEvent("storage", {key: "gt-first-run-seen", newValue: "1"})
    : Object.assign(new window.Event("storage"), {key: "gt-first-run-seen", newValue: "1"});
  window.dispatchEvent(storageEvent);
  assert.equal(card.hidden, true, "storage olayıyla kart gizlenmeli");

  // Kapatma: işareti yazar, kartı gizler.
  dismiss.click();
  assert.equal(card.hidden, true, "kapatınca kart gizlenmeli");
  assert.equal(window.localStorage.getItem("gt-first-run-seen"), "1", "görüldü işareti yazılmalı");

  // İkinci açılış (aynı pencere/depolama, modül yeniden koşulur): kart çıkmaz.
  await bootMain(window, "?boot=2");
  const card2 = doc.getElementById("first-run-card");
  assert.ok(card2, "ikinci açılışta kart yer tutucusu yok");
  assert.equal(card2.hidden, true, "işaretliyken kart gösterilmemeli");
  assert.equal(card2.innerHTML, "", "işaretliyken kart içeriği çizilmemeli");
});

test("Başlarken kartı yeniden gösterilebilir (üstbar düğmesi işareti kaldırır)", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html lang="tr"><head><title>t</title></head><body><div id="app"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const {window} = dom;
  const shapes = {
    GetScriptVersion: "0.0.0-test",
    SystemProfile: {os: "linux", kernel: "6.x", cpu: "test-cpu", ramBytes: 1, disks: []},
    DoctorHealth: [],
    PendingPlan: null,
    LastTrial: null,
    GetAvailableSteps: [{
      id: "apt", label: "apt", semantics: "yeniden-indirilebilir",
      lastStatus: "", lastWhen: "", lastDetail: "",
      disabled: false, decisionAgeDays: -1, decisionReason: 0,
      potentialBytes: -1, potentialPartial: false, conditionChanged: false,
    }],
    TrialHistory: [],
    DecisionArea: {total: 1, selectable: 1, closedAcceptance: 0, unavailableMaterial: 0, unknown: 1, steps: [], events: []},
  };
  stubWails(window, shapes);
  // Kart daha önce kapatılmış: işaret '1'. Sekme de baska yerde kayitli:
  // dugme tiklamasi Temizlik sekmesini gercekten acmali (varsayilanla
  // gecerdigne dair sahte guven olmasin).
  window.localStorage.setItem("gt-first-run-seen", "1");
  window.localStorage.setItem("gt-ui-tab", "tarama");

  const doc = await bootMain(window, "?boot=3");
  const card = doc.getElementById("first-run-card");
  assert.equal(card.hidden, true, "işaretliyken kart gizli başlamalı");

  const showBtn = doc.getElementById("btn-first-run-show");
  const expectedLabel = {tr: "Başlarken kartını göster", en: "Show getting-started card", de: "Einführungskarte anzeigen"}[doc.documentElement.lang];
  assert.equal(showBtn?.textContent.trim(), expectedLabel, "düğme metni etkin dilde olmalı");
  showBtn.click();
  assert.equal(window.localStorage.getItem("gt-first-run-seen"), null, "işaret kaldırılmalı");
  assert.equal(card.hidden, false, "kart yeniden görünmeli");
  assert.equal(doc.getElementById("panel-temizlik").hidden, false, "temizlik sekmesi açılmalı");
  assert.ok(doc.getElementById("first-run-dismiss"), "kapatma düğmesi çizilmeli");

  // Yeniden kapatma işareti geri yazar.
  doc.getElementById("first-run-dismiss").click();
  assert.equal(card.hidden, true);
  assert.equal(window.localStorage.getItem("gt-first-run-seen"), "1");
});
