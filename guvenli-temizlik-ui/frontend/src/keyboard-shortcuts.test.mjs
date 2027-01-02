// Klavye kısayolları (madde 9): "?" yardımı açar/odağı taşır, Esc kapatıp
// odağı geri verir, 1-4 ana sekmeleri değiştirir; yazı alanlarındaki
// tuşlar sayılmaz. Plan başlığı odağı yalnızca kullanıcı isteğiyle
// oluşan planda taşınır (açılış geri-yüklemesinde değil).

import test from "node:test";
import assert from "node:assert/strict";
import {registerBootLoader, loadJsdom, stubWails, bootMain} from "./test-harness.mjs";
import {createPlanView} from "./plan-view.mjs";

registerBootLoader();

const JSDOM = await loadJsdom();
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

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

function keydown(window, target, key) {
  target.dispatchEvent(new window.KeyboardEvent("keydown", {key, bubbles: true, cancelable: true}));
}

test("kısayollar: ? yardım açar, Esc kapatıp odağı geri verir, 1-4 sekme değiştirir", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html lang="tr"><head><title>t</title></head><body><div id="app"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const {window} = dom;
  stubWails(window, shapes);
  const doc = await bootMain(window, "?boot=5");

  const showBtn = doc.getElementById("btn-shortcuts-show");
  const modal = doc.getElementById("shortcuts-modal");
  assert.ok(showBtn?.textContent.trim(), "kısayol yardım düğmesi adsız");
  assert.ok(modal, "yardım penceresi yok");
  assert.equal(modal.hidden, true, "yardım başlangıçta gizli");

  // "?" yardımı açar ve odak kapatma düğmesine gider.
  showBtn.focus();
  keydown(window, showBtn, "?");
  assert.equal(modal.hidden, false, "? yardımı açmalı");
  assert.equal(doc.activeElement.id, "shortcuts-close", "odak kapat düğmesinde olmalı");

  // Açıkken rakamlar sekme değiştirmez (pencere odaklı).
  keydown(window, doc.activeElement, "2");
  assert.equal(doc.getElementById("panel-envanter").hidden, true);

  // Esc kapatır, odağı çağıran düğmeye geri verir.
  keydown(window, doc.activeElement, "Escape");
  assert.equal(modal.hidden, true, "Esc yardımı kapatmalı");
  assert.equal(doc.activeElement.id, "btn-shortcuts-show", "odak çağırana dönmeli");

  // 1-4 ana sekmeleri değiştirir (kalıcılığa da yazılır).
  keydown(window, doc.body, "2");
  assert.equal(doc.getElementById("panel-envanter").hidden, false, "2 envanteri açmalı");
  assert.equal(window.localStorage.getItem("gt-ui-tab"), "envanter");
  keydown(window, doc.body, "1");
  assert.equal(doc.getElementById("panel-temizlik").hidden, false, "1 temiziğe dönmeli");

  // Yazı alanındayken rakam sekme değiştirmez (dil seçimi odaklı).
  const select = doc.getElementById("locale-select");
  select.focus();
  keydown(window, select, "3");
  assert.equal(doc.getElementById("panel-tarama").hidden, true, "select içinde 3 sekme değiştirmemeli");

  // Düğme de yardımı açar; kapat düğmesi de kapatır.
  showBtn.click();
  assert.equal(modal.hidden, false);
  doc.getElementById("shortcuts-close").click();
  assert.equal(modal.hidden, true);
});

test("plan başlığı odağı yalnızca istenirse taşınır", {skip: skipDom}, async () => {
  const dom = new JSDOM(
    `<!doctype html><html><head><title>t</title></head><body><div id="host"></div></body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true},
  );
  const doc = dom.window.document;
  const showCard = (id, html) => {
    doc.getElementById(id)?.remove();
    const el = doc.createElement("div");
    el.id = id;
    // nosemgrep: javascript.browser.security.insecure-innerhtml -- test iskeleti, sabit html
    el.innerHTML = html;
    doc.getElementById("host").appendChild(el);
    return el;
  };
  const view = createPlanView({
    document: doc,
    showCard,
    syncApply: () => {},
    announcer: {announce: () => {}},
    onPlanRendered: () => {},
    stepLabel: (id) => id,
  });
  const plan = {
    fileCount: 1, totalBytes: 10, missing: 0, dirCount: 0,
    steps: [{id: "apt", count: 1, bytes: 10, paths: ["/x"], signals: [""], recs: [""]}],
  };

  view.renderPlan(plan);
  const heading = doc.getElementById("plan-heading");
  assert.ok(heading, "plan başlığı yok");
  assert.equal(heading.getAttribute("tabindex"), "-1");
  assert.notEqual(doc.activeElement, heading, "geri-yüklemede odak taşınmamalı");

  view.renderPlan(plan, {focusHeading: true});
  assert.equal(doc.activeElement.id, "plan-heading", "istenen planda odak başlığa taşınmalı");
});
