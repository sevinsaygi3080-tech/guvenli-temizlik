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
import {registerBootLoader, loadJsdom, stubWails, bootMain} from "./test-harness.mjs";

registerBootLoader();

const JSDOM = await loadJsdom();
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

// --- Kontrast (statik, DOM'suz her zaman koşar) ---------------------------

function lum(hex) {
  let c = hex.replace("#", "").toLowerCase();
  if (c.length === 3) c = c.split("").map((ch) => ch + ch).join("");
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

test("kontrast: tema metin değişkenleri AA; sabit metin renkleri yasak", () => {
  const css = readFileSync(new URL("./app.css", import.meta.url), "utf8");
  const surfaces = ["surface-background", "surface-elevated"];
  const themes = [
    ["koyu (:root)", themeVars(css, ":root {")],
    ["açık", themeVars(css, '[data-theme="light"] {')],
  ];
  for (const [name, vars] of themes) {
    const textVars = Object.keys(vars).filter((k) => k.startsWith("text-"));
    assert.ok(textVars.length >= 3, `${name}: metin değişkeni yok`);
    for (const tv of textVars) {
      for (const sv of surfaces) {
        assert.ok(vars[tv] && vars[sv], `${name}: ${tv}/${sv} tanımsız`);
        const ratio = contrast(vars[tv], vars[sv]);
        assert.ok(ratio >= 4.5, `${name}: ${tv} (${vars[tv]}) on ${sv} (${vars[sv]}) = ${ratio.toFixed(2)} < 4.5`);
      }
    }
  }
  // Sabit renk taraması: kuralın kendi hex zeminiyle çiftlenen renkler AA
  // olmalı; zeminsiz sabit renk tema değişkeniyle yazılmalıdır. İstisnalar
  // (koyu ada bileşenleri) gerekçeli izin listesinde ve kendi zeminine karşı
  // ölçülür — yeni sabit renk listeye girmeden CI'dan geçemez.
  const allowlist = [
    {color: "#ffffff", bg: "#2563eb", sel: ".skip-link", why: "skip-link odak durumu marka rengi üzerinde beyaz metin"},
    {color: "#ffffff", bg: "#2563eb", sel: ".step-cb", why: "işaretli kutu onay işareti (:checked zemini marka rengi)"},
  ];
  const norm = (hex) => {
    let c = hex.toLowerCase();
    if (c.length === 4) c = "#" + c.slice(1).split("").map((ch) => ch + ch).join("");
    return c;
  };
  const clean = css.replace(/\/\*[\s\S]*?\*\//g, "");
  // Çıplak değişken değeri (var(...) unutulmuş) geçersiz CSS'tir; tarama bunu da kilitler.
  assert.ok(!/:\s*--[\w-]+;/.test(clean), "var(...) sarmalanmamış değişken değeri var");
  const usedAllow = new Set();
  const offenders = [];
  for (const m of clean.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const cm = m[2].match(/(?<![\w-])color:\s*(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3})\b/);
    if (!cm) continue;
    const selector = m[1].trim().replace(/\s+/g, " ");
    const color = norm(cm[1]);
    const bm = m[2].match(/background(?:-color)?:\s*(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3})\b/);
    if (bm) {
      const bg = norm(bm[1]);
      const ratio = contrast(color, bg);
      assert.ok(ratio >= 4.5, `sabit çift kontrastı düşük: ${selector} ${color} on ${bg} = ${ratio.toFixed(2)}`);
      continue;
    }
    const hit = allowlist.findIndex((a) => a.color === color && selector.includes(a.sel));
    if (hit >= 0) {
      usedAllow.add(hit);
      const ratio = contrast(color, allowlist[hit].bg);
      assert.ok(ratio >= 4.5, `izinli çift kontrastı düşük: ${selector} ${color} on ${allowlist[hit].bg} = ${ratio.toFixed(2)}`);
      continue;
    }
    offenders.push(`${selector} -> ${color}`);
  }
  assert.deepEqual(offenders, [], "sabit metin rengi tema değişkeni kullanmalı (veya gerekçeli izin):\n" + offenders.join("\n"));
  allowlist.forEach((a, i) => assert.ok(usedAllow.has(i), `izin listesi girdisi kullanılmıyor: ${a.why}`));
});

// Madde 5: koyu ada yuzeyler de tema degiskeninde; acik temada her yuzey
// metniyle AA ciftini korur, koyu sabitler token bloklari disinda yasak.
test("yüzey değişkenleri: metin çiftleri AA; koyu yüzey sabitleri yasak", () => {
  const css = readFileSync(new URL("./app.css", import.meta.url), "utf8");
  const themes = [
    ["koyu (:root)", themeVars(css, ":root {")],
    ["açık", themeVars(css, '[data-theme="light"] {')],
  ];
  const pairs = [
    ["text-primary", "surface-card"],
    ["text-primary", "surface-step"],
    ["text-primary", "surface-step-on"],
    ["text-primary", "surface-sunken"],
    ["text-primary", "surface-tab-on"],
    ["text-primary", "surface-main-tab-on"],
    ["text-primary", "surface-btn"],
    ["text-primary", "surface-btn-hover"],
    ["text-primary", "surface-hover"],
    ["text-secondary", "surface-sunken"],
    ["text-warn", "tint-warn-bg"],
    ["text-info", "tint-info-bg"],
    ["text-purple", "tint-purple-bg"],
  ];
  for (const [name, vars] of themes) {
    for (const [tv, sv] of pairs) {
      assert.ok(vars[tv] && vars[sv], `${name}: ${tv}/${sv} tanımsız`);
      const ratio = contrast(vars[tv], vars[sv]);
      assert.ok(ratio >= 4.5, `${name}: ${tv} (${vars[tv]}) on ${sv} (${vars[sv]}) = ${ratio.toFixed(2)} < 4.5`);
    }
  }
  const clean = css.replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/:root\s*\{[^}]*\}/, "")
    .replace(/\[data-theme="light"\]\s*\{[^}]*\}/, "");
  const banned = ["#101a2c", "#111c2e", "#16233a", "#1b2c49", "#183153", "#16283f", "#24344d", "#2d4160", "#273549", "#24354f", "#334155", "#2b3f5c", "#3b5a86", "#35507a", "#2b4a73"];
  const lower = clean.toLowerCase();
  for (const hex of banned) {
    assert.ok(!lower.includes(hex), `koyu yüzey sabiti token dışında kullanılmış: ${hex}`);
  }
});

// Taze-göz: başvurulan her token iki temada da tanımlı olmalı. Tanımsız
// var(--x) yedek renge (ya da yedeksizse bozuk bildirime) düşer; eski
// --muted/--warn/--danger/--subtle hayaletleri bu kilidin nedeniydi.
test("token başvuruları: tanımsız değişken yok (hayalet token kilidi)", () => {
  const css = readFileSync(new URL("./app.css", import.meta.url), "utf8");
  const clean = css.replace(/\/\*[\s\S]*?\*\//g, "");
  const defined = new Set([
    ...Object.keys(themeVars(css, ":root {")),
    ...Object.keys(themeVars(css, '[data-theme="light"] {')),
  ]);
  const referenced = new Set([...clean.matchAll(/var\(--([\w-]+)/g)].map((m) => m[1]));
  const phantom = [...referenced].filter((name) => !defined.has(name));
  assert.deepEqual(phantom, [], "tanımsız CSS değişkeni başvurusu:\n" + phantom.join("\n"));
  assert.ok(referenced.size >= 20, "token başvurusu bulunamadı (tarama bozuk?)");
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
      stubWails(window, shapes);

      const doc = await bootMain(window);
      for (let i = 0; i < 60; i++) {
        await new Promise((r) => setTimeout(r, 50));
        if (doc.querySelectorAll(".step-card").length >= 5) break;
      }
      // Kartlar render edilmediyse denetim eksik DOM'da sessizce gecmesin.
      assert.equal(doc.querySelectorAll(".step-card").length, 5, "adim kartlari render edilmedi (5 bekleniyor)");
      // Uretilen hap sekmeler (subTabsHtml) de denetim kapsamina girsin:
      // gercek plan/ince kartlari cogu adimda tek bolum urettigi icin
      // ornek bir cok-bolum iskeleti enjekte edilir.
      const {subTabsHtml} = await import("./tabs.mjs");
      const {escapeHTML} = await import("./scan-format.mjs");
      doc.getElementById("panel-temizlik")?.insertAdjacentHTML(
        "beforeend",
        subTabsHtml(
          [{label: "Bolum A", html: "<p>a</p>"}, {label: "Bolum B", html: "<p>b</p>"}],
          escapeHTML,
        ),
      );
      return doc;
    })();
  }
  return bootPromise;
}

// Erişilebilir ağaçtan gizli (aria-hidden / hidden) alt ağaçların metni
// ada sayılmaz; yalnızca görünür metin toplanır.
function visibleText(el) {
  if (!el) return "";
  let out = "";
  for (const node of el.childNodes || []) {
    if (node.nodeType === 3) {
      out += node.textContent || "";
    } else if (node.nodeType === 1) {
      if (node.getAttribute?.("aria-hidden") === "true") continue;
      if (node.hidden) continue;
      out += visibleText(node);
    }
  }
  return out;
}

function textOf(_doc, el) {
  return visibleText(el).trim().replace(/\s+/g, " ");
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
  assert.ok(doc.querySelector(".subtabs-host"), "üretilen hap sekme hostu yok (bootDoc enjekte etmeli)");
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

test("üretilen hap sekmeler: ok tuşu etkinleştirir ve odağı taşır", {skip: skipDom}, async () => {
  const doc = await bootDoc();
  const host = doc.querySelector(".subtabs-host");
  assert.ok(host, "üretilen hap sekme hostu yok");
  const [a, b] = host.querySelectorAll(".subtab");
  const panels = host.querySelectorAll(".subpanel");
  a.focus();
  a.dispatchEvent(new doc.defaultView.KeyboardEvent("keydown", {key: "ArrowRight", bubbles: true}));
  assert.equal(b.getAttribute("aria-selected"), "true");
  assert.equal(a.getAttribute("aria-selected"), "false");
  assert.equal(b.tabIndex, 0);
  assert.equal(a.tabIndex, -1);
  assert.equal(doc.activeElement, b);
  assert.equal(panels[0].hidden, true);
  assert.equal(panels[1].hidden, false);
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
  // Assertive (hata) yolu da gerçekten koşulur: bölge yoksa duyuru yapılır.
  if (!doc.getElementById("sr-assertive")) {
    const {createAnnouncer} = await import("./announce.mjs");
    createAnnouncer(doc).announce("denetim hatası", true);
    for (let i = 0; i < 20 && !doc.getElementById("sr-assertive"); i++) {
      await new Promise((r) => setTimeout(r, 25));
    }
  }
  const region = doc.getElementById("sr-assertive");
  assert.ok(region, "assertive canlı bölge yok");
  assert.equal(region.getAttribute("aria-live"), "assertive");
});
