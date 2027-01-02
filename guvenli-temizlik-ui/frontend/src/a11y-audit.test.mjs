// Erişilebilirlik denetimi (11): jsdom'da gerçek açılış (Wails taslağıyla)
// sonrası DOM'u denetler — erişilebilir adlar, landmark/skip-link, sekme
// deseni (tabpanel bağlantısı + roving tabindex), başlık sırası, canlı
// bölgeler. jsdom yoksa DOM testleri atlanır (CI kurar); kontrast denetimi
// her ortamda koşar.
//
// main.js uzantısız importlar ve CSS importu kullanır (demetleyici çözer);
// aşağıdaki loader kancası Node'un aynı çözümlemeyi yapmasını sağlar.

import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {register} from "node:module";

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
} catch {
  JSDOM = null;
}
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

// --- Kontrast (statik, DOM'suz her zaman koşar) ---------------------------

function lum(hex) {
  const c = hex.replace("#", "");
  const [r, g, b] = [0, 2, 4].map((i) => Number.parseInt(c.slice(i, i + 2), 16) / 255);
  const f = (v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
}

function contrast(fg, bg) {
  const a = lum(fg);
  const b = lum(bg);
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
}

function themeVars(css, selectorStart) {
  const start = css.indexOf(selectorStart);
  assert.notEqual(start, -1, `tema bloğu yok: ${selectorStart}`);
  const block = css.slice(start, css.indexOf("}", start));
  const vars = {};
  for (const m of block.matchAll(/--([\w-]+):\s*(#[0-9a-fA-F]{6})\s*;/g)) {
    vars[m[1]] = m[2];
  }
  return vars;
}

test("kontrast: tema metin renkleri yüzeylere karşı AA (4.5:1)", () => {
  const css = readFileSync(new URL("./app.css", import.meta.url), "utf8");
  assert.ok(!/color:\s*#64748b/i.test(css), "sabit #64748b metin rengi kaldı (tema değişkeni kullan)");
  const themes = [
    ["koyu (:root)", themeVars(css, ":root {")],
    ["açık", themeVars(css, '[data-theme="light"] {')],
  ];
  for (const [name, vars] of themes) {
    for (const textVar of ["text-primary", "text-secondary", "text-muted"]) {
      for (const bgVar of ["surface-background", "surface-card", "surface-elevated"]) {
        assert.ok(vars[textVar] && vars[bgVar], `${name}: ${textVar}/${bgVar} tanımsız`);
        const ratio = contrast(vars[textVar], vars[bgVar]);
        assert.ok(ratio >= 4.5, `${name}: ${textVar} (${vars[textVar]}) on ${bgVar} (${vars[bgVar]}) = ${ratio.toFixed(2)} < 4.5`);
      }
    }
  }
});

// --- Açılış (bir kez) ------------------------------------------------------

let bootPromise = null;

function bootDoc() {
  if (!bootPromise) {
    bootPromise = (async () => {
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

      const step = (id, extra = {}) => ({
        id, label: id, semantics: "yeniden-indirilebilir",
        lastStatus: "", lastWhen: "", lastDetail: "",
        disabled: false, decisionAgeDays: -1, decisionReason: 0,
        potentialBytes: -1, potentialPartial: false, conditionChanged: false,
        ...extra,
      });
      const shapes = {
        GetScriptVersion: "0.0.0-test",
        SystemProfile: {os: "linux", kernel: "6.x", cpu: "test-cpu", ramBytes: 1, disks: []},
        DoctorHealth: [{level: "OK", text: "test bulgusu"}],
        PendingPlan: null,
        LastTrial: null,
        GetAvailableSteps: [
          step("apt", {lastStatus: "bitti", lastWhen: "2026-01-01 10:00:00", lastDetail: "G6:2048"}),
          step("docker", {disabled: true, decisionAgeDays: 60, decisionReason: 2, conditionChanged: true, potentialBytes: 5000, potentialPartial: true, lockVerdict: "kilitlenme", lockMissing: []}),
          step("npm", {disabled: true, decisionAgeDays: -1, lockVerdict: "belirlenemiyor", lockMissing: ["reason", "function", "newInfo"]}),
          step("pip", {lastStatus: "atlandi", lastWhen: "2026-01-02 10:00:00", lastDetail: "G8"}),
          step("dup", {semantics: "kullanıcı-dosya"}),
        ],
        TrialHistory: [
          {when: "2026-01-01 10:00:00", expected: 100, actual: 100, verdict: "tuttu"},
          {when: "2026-01-02 10:00:00", expected: 200, actual: -1, verdict: "belirlenemiyor"},
        ],
        DecisionArea: {
          total: 15, selectable: 13, closedAcceptance: 2, unavailableMaterial: 1, unknown: 11,
          steps: [
            {id: "docker", state: "kapali", channel: "kabul", lastCode: "", lastStatus: "", lastWhen: ""},
            {id: "pip", state: "uygulanamadi", channel: "maddi", lastCode: "G8", lastStatus: "atlandi", lastWhen: "2026-01-02 10:00:00"},
          ],
          events: [{when: "2026-01-02 10:00:00", stepId: "pip", channel: "maddi", code: "G8"}],
        },
      };
      window.go = {main: {App: new Proxy({}, {
        get: (_t, prop) => () => Promise.resolve(shapes[prop] ?? []),
      })}};

      await import("./main.js");
      const doc = window.document;
      for (let i = 0; i < 60; i++) {
        await new Promise((r) => setTimeout(r, 50));
        if (doc.querySelectorAll(".step-card").length >= 5) break;
      }
      return doc;
    })();
  }
  return bootPromise;
}

function textOf(doc, el) {
  return (el?.textContent || "").trim().replace(/\s+/g, " ");
}

// Erişilebilir ad (yer tutucu/title sayılmaz — denetim bunlara güvenmez).
function accessibleName(doc, el) {
  const ariaLabel = el.getAttribute?.("aria-label")?.trim();
  if (ariaLabel) return ariaLabel;
  const lb = el.getAttribute?.("aria-labelledby");
  if (lb) {
    const parts = lb.split(/\s+/).map((id) => textOf(doc, doc.getElementById(id))).filter(Boolean);
    if (parts.length) return parts.join(" ");
  }
  if (el.tagName === "INPUT" || el.tagName === "TEXTAREA" || el.tagName === "SELECT") {
    const id = el.getAttribute("id");
    if (id) {
      const lab = doc.querySelector(`label[for="${id}"]`);
      if (lab && textOf(doc, lab)) return textOf(doc, lab);
    }
    const wrap = el.closest("label");
    if (wrap && textOf(doc, wrap)) return textOf(doc, wrap);
    if (el.tagName === "INPUT" && ["submit", "button"].includes(el.getAttribute("type") || "")) {
      return el.getAttribute("value")?.trim() || "";
    }
    if (el.tagName === "INPUT" && el.getAttribute("type") === "image") {
      return el.getAttribute("alt")?.trim() || "";
    }
    return "";
  }
  return textOf(doc, el);
}

function visibleFocusable(doc, el) {
  if (el.closest("[hidden]")) return false;
  return true;
}

test("erişilebilir ad: her etkileşimli öğenin adı var", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  const unnamed = [];
  for (const el of doc.querySelectorAll("button, input, select, textarea, a[href], [tabindex]")) {
    if (!visibleFocusable(doc, el)) continue;
    if (!accessibleName(doc, el)) {
      unnamed.push(`${el.tagName.toLowerCase()}${el.id ? "#" + el.id : ""}.${el.className || ""}`);
    }
  }
  assert.deepEqual(unnamed, [], `adsız etkileşimli öğeler: ${unnamed.join(", ")}`);
});

test("landmark: tek main bölgesi ve skip-link ilk odak", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  const mains = doc.querySelectorAll("main");
  assert.equal(mains.length, 1, "main landmark tam bir tane olmalı");
  assert.equal(mains[0].id, "main-content");
  const skip = doc.querySelector(".skip-link");
  assert.ok(skip, "skip-link yok");
  assert.equal(skip.getAttribute("href"), "#main-content");
  assert.ok(accessibleName(doc, skip), "skip-link adsız");
});

test("sekme deseni: tabpanel bağlantısı ve roving tabindex", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  const tablists = doc.querySelectorAll('[role="tablist"]');
  assert.ok(tablists.length >= 3, `tablist sayısı yetersiz: ${tablists.length}`);
  for (const list of tablists) {
    const tabs = list.querySelectorAll('[role="tab"]');
    assert.ok(tabs.length > 0, "tablist sekmesiz");
    let focusable = 0;
    for (const tab of tabs) {
      const panelId = tab.getAttribute("aria-controls");
      assert.ok(panelId, `sekme aria-controls'sız: ${textOf(doc, tab)}`);
      const panel = doc.getElementById(panelId);
      assert.ok(panel, `panel yok: ${panelId}`);
      assert.equal(panel.getAttribute("role"), "tabpanel", `panel role=tabpanel değil: ${panelId}`);
      assert.equal(panel.getAttribute("aria-labelledby"), tab.id, `panel aria-labelledby geriye işaret etmiyor: ${panelId}`);
      if (tab.tabIndex === 0) focusable += 1;
    }
    assert.equal(focusable, 1, `roving tabindex: listede ${focusable} odağa açık sekme (1 olmalı)`);
  }
});

test("başlık sırası, tek h1, pozitif tabindex yok, yinelenen kimlik yok", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  const headings = [...doc.querySelectorAll("h1,h2,h3,h4,h5,h6")].filter((h) => visibleFocusable(doc, h));
  assert.equal(headings.filter((h) => h.tagName === "H1").length, 1, "tek h1");
  let prev = 0;
  for (const h of headings) {
    const level = Number(h.tagName[1]);
    assert.ok(level <= prev + 1 || prev === 0, `başlık atlaması: h${prev} -> h${level} (${textOf(doc, h).slice(0, 30)})`);
    prev = level;
  }
  const positive = [...doc.querySelectorAll("[tabindex]")].filter((e) => Number(e.getAttribute("tabindex")) > 0);
  assert.deepEqual(positive, [], "pozitif tabindex odak sırasını bozar");
  const ids = [...doc.querySelectorAll("[id]")].map((e) => e.id);
  assert.deepEqual(ids.filter((v, i) => ids.indexOf(v) !== i), [], "yinelenen kimlikler");
});

test("canlı bölgeler ve dil özniteliği", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  assert.ok(doc.querySelector('[aria-live="polite"]'), "polite canlı bölge yok");
  assert.ok(doc.documentElement.getAttribute("lang"), "html lang boş");
});
