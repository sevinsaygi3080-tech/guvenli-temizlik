// jsdom acilis testlerinin ortak kosumu (a11y-audit + first-run).
// Uretim kodu degildir; yalniz testler ice aktarir. Sorumluluklar:
// uzantisiz importlari cozen loader, istege bagli jsdom (yalniz paket
// yoksa atlanir, diger hatalar yukari firlatilir), pencere globalleri
// ve Wails taslagi.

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

let registered = false;

export function registerBootLoader() {
  if (registered) return;
  registered = true;
  register("data:text/javascript," + encodeURIComponent(LOADER));
}

export async function loadJsdom() {
  try {
    return (await import("jsdom")).JSDOM;
  } catch (e) {
    if (e?.code !== "ERR_MODULE_NOT_FOUND") throw e;
    return null;
  }
}

const GLOBAL_KEYS = ["HTMLElement", "Element", "Node", "CustomEvent", "Event", "MouseEvent", "KeyboardEvent", "getComputedStyle", "requestAnimationFrame", "cancelAnimationFrame", "MutationObserver"];

export function installWindowGlobals(window) {
  for (const key of GLOBAL_KEYS) {
    if (window[key] !== undefined) globalThis[key] = window[key];
  }
  globalThis.window = window;
  globalThis.document = window.document;
  globalThis.localStorage = window.localStorage;
  globalThis.CSS = window.CSS;
}

export function stubWails(window, shapes) {
  window.go = {main: {App: new Proxy({}, {
    get: (_t, prop) => () => Promise.resolve(shapes[prop] ?? []),
  })}};
}

// main.js'i (suffix ile ayni pencerede yeniden) calistirir; belgeyi dondurur.
export async function bootMain(window, suffix = "") {
  installWindowGlobals(window);
  await import(suffix ? `./main.js${suffix}` : "./main.js");
  return window.document;
}
