// İlk açılış rehberliği (Madde 12): işaret yoksa kart gösterilir,
// "Anladım" işareti yazar ve gizler; işaretli ikinci açılışta kart çıkmaz.
// Karar fonksiyonu DOM'suz, kart davranışı jsdom açılışıyla kilitlenir.

import test from "node:test";
import assert from "node:assert/strict";
import {register} from "node:module";
import {FIRST_RUN_KEY, shouldShowFirstRun} from "./first-run.mjs";

const LOADER = `
export async function resolve(spec, ctx, next) {
  try { return await next(spec, ctx); }
  catch (e) {
    if (spec.startsWith(".") && !/[.][a-z]+$/i.test(spec)) return next(spec + ".js", ctx);
    throw e;
  }
}
export async function load(url, ctx, next) {
  if (/[.](css|png|jpe?g|svg|woff2?|ttf|ico)$/i.test(url)) return {format: "module", source: "export default {};", shortCircuit: true};
  return next(url, ctx);
}
`;
register("data:text/javascript," + encodeURIComponent(LOADER));

let JSDOM = null;
try {
  ({JSDOM} = await import("jsdom"));
} catch (e) {
  if (e?.code !== "ERR_MODULE_NOT_FOUND") throw e;
}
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
  for (const key of ["HTMLElement", "Element", "Node", "CustomEvent", "Event", "MouseEvent", "KeyboardEvent", "getComputedStyle", "requestAnimationFrame", "cancelAnimationFrame", "MutationObserver"]) {
    if (window[key] !== undefined) globalThis[key] = window[key];
  }
  globalThis.window = window;
  globalThis.document = window.document;
  globalThis.localStorage = window.localStorage;
  globalThis.CSS = window.CSS;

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
  window.go = {main: {App: new Proxy({}, {
    get: (_t, prop) => () => Promise.resolve(shapes[prop] ?? []),
  })}};

  const doc = window.document;
  await import("./main.js");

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
  await import("./main.js?boot=2");
  const card2 = doc.getElementById("first-run-card");
  assert.ok(card2, "ikinci açılışta kart yer tutucusu yok");
  assert.equal(card2.hidden, true, "işaretliyken kart gösterilmemeli");
  assert.equal(card2.innerHTML, "", "işaretliyken kart içeriği çizilmemeli");
});
