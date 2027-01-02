import test from "node:test";
import assert from "node:assert/strict";
import {registerBootLoader, loadJsdom} from "./test-harness.mjs";

import {mountConfirmModal} from "./modal.mjs";

registerBootLoader();

const JSDOM = await loadJsdom();
const skipDom = JSDOM ? false : "jsdom yok (CI kurar)";

// Ana şablondaki #modal yapısının aynası (main.js içindeki HTML ile aynı
// kimlikler ve düğme başlıkları).
const MODAL_HTML = `
  <div class="modal" id="modal" hidden>
    <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="modal-title">
      <h2 id="modal-title">Temizliği uygula?</h2>
      <p>Plandaki dosyalar kalıcı olarak silinecek. Bu işlem geri alınamaz.</p>
      <ul class="modal-list" id="modal-list"><li>plan satırı</li></ul>
      <p class="modal-warning">Her yol silinmeden hemen önce yeniden doğrulanır.</p>
      <div class="modal-actions">
        <button id="btn-cancel-apply" class="btn secondary">Vazgeç</button>
        <button id="btn-confirm-apply" class="btn danger ready">Onayla ve uygula</button>
      </div>
    </div>
  </div>`;

function setup() {
  const dom = new JSDOM(`<!doctype html><html><body>${MODAL_HTML}</body></html>`,
    {url: "http://localhost/", pretendToBeVisual: true});
  const doc = dom.window.document;
  return {
    doc,
    modal: mountConfirmModal(doc),
    modalEl: doc.getElementById("modal"),
    titleEl: doc.getElementById("modal-title"),
    listEl: doc.getElementById("modal-list"),
    confirmBtn: doc.getElementById("btn-confirm-apply"),
    cancelBtn: doc.getElementById("btn-cancel-apply"),
  };
}

const OPTS = {
  title: "Temizlik adımını çalıştır?",
  description: "adım gerçekten çalıştırılsın mı?",
  warning: "Önce dry-run gösterildi.",
  lines: ["Konum: /x", "Ölçülen: 1 B"],
  confirmText: "Çalıştır",
};

test("onay düğmesi true çözer, modalı kapatır ve önceki durumu geri yükler", {skip: skipDom}, async () => {
  const {modal, modalEl, titleEl, listEl, confirmBtn, cancelBtn} = setup();
  const planConfirm = () => "plan";
  const planCancel = () => "vazgeç";
  confirmBtn.onclick = planConfirm;
  cancelBtn.onclick = planCancel;
  const p = modal.confirm(OPTS);
  assert.equal(modalEl.hidden, false);
  assert.equal(titleEl.textContent, OPTS.title);
  assert.equal(confirmBtn.textContent, "Çalıştır");
  assert.equal(listEl.innerHTML, "<li>Konum: /x</li><li>Ölçülen: 1 B</li>");
  confirmBtn.click();
  assert.equal(await p, true);
  assert.equal(modalEl.hidden, true);
  // Geri yükleme: plan modalının metinleri ve işleyicileri aynen döner.
  assert.equal(titleEl.textContent, "Temizliği uygula?");
  assert.equal(listEl.innerHTML, "<li>plan satırı</li>");
  assert.equal(confirmBtn.textContent, "Onayla ve uygula");
  assert.equal(confirmBtn.onclick, planConfirm);
  assert.equal(cancelBtn.onclick, planCancel);
});

test("vazgeç düğmesi false çözer", {skip: skipDom}, async () => {
  const {modal, modalEl, cancelBtn} = setup();
  const p = modal.confirm(OPTS);
  cancelBtn.click();
  assert.equal(await p, false);
  assert.equal(modalEl.hidden, true);
});

test("Escape bekleyen onayı false ile çözer; bekleyen yoksa false döner", {skip: skipDom}, async () => {
  const {modal, modalEl} = setup();
  assert.equal(modal.handleEscape(), false);
  const p = modal.confirm(OPTS);
  assert.equal(modal.handleEscape(), true);
  assert.equal(await p, false);
  assert.equal(modalEl.hidden, true);
  assert.equal(modal.handleEscape(), false);
});

test("satırlar HTML olarak değil metin olarak basılır", {skip: skipDom}, async () => {
  const {modal, listEl, cancelBtn} = setup();
  const p = modal.confirm({...OPTS, lines: ["<b>kalın</b>"]});
  assert.equal(listEl.querySelector("b"), null);
  assert.match(listEl.innerHTML, /&lt;b&gt;kalın&lt;\/b&gt;/);
  cancelBtn.click();
  assert.equal(await p, false);
});

test("onay düğmesi odaklanır", {skip: skipDom}, async () => {
  const {doc, modal, confirmBtn, cancelBtn} = setup();
  const p = modal.confirm(OPTS);
  assert.equal(doc.activeElement, confirmBtn);
  cancelBtn.click();
  assert.equal(await p, false);
});

const CHOOSE_OPTS = {
  title: "Kapatma gerekçesi",
  description: "apt kapatılacak",
  options: [
    {value: 1, label: "Sistem için gerekli"},
    {value: 2, label: "Sonra bakarım"},
    {value: 0, label: "Gerekçe belirtmeden kapat"},
  ],
};

test("choose seçenek değerini çözer ve durumu geri yükler", {skip: skipDom}, async () => {
  const {modal, modalEl, titleEl, listEl, confirmBtn} = setup();
  const planConfirm = () => "plan";
  confirmBtn.onclick = planConfirm;
  const p = modal.choose(CHOOSE_OPTS);
  assert.equal(modalEl.hidden, false);
  assert.equal(titleEl.textContent, "Kapatma gerekçesi");
  assert.equal(confirmBtn.hidden, true);
  const btns = listEl.querySelectorAll(".reason-opt");
  assert.equal(btns.length, 3);
  btns[1].click();
  assert.equal(await p, 2);
  assert.equal(modalEl.hidden, true);
  // Geri yükleme: onay düğmesi görünür, işleyicisi plan modalınınki.
  assert.equal(titleEl.textContent, "Temizliği uygula?");
  assert.equal(listEl.innerHTML, "<li>plan satırı</li>");
  assert.equal(confirmBtn.hidden, false);
  assert.equal(confirmBtn.onclick, planConfirm);
});

test("choose vazgeçte ve Escape ile null çözer", {skip: skipDom}, async () => {
  {
    const {modal, modalEl, cancelBtn} = setup();
    const p = modal.choose(CHOOSE_OPTS);
    cancelBtn.click();
    assert.equal(await p, null);
    assert.equal(modalEl.hidden, true);
  }
  {
    const {modal, modalEl} = setup();
    const p = modal.choose(CHOOSE_OPTS);
    assert.equal(modal.handleEscape(), true);
    assert.equal(await p, null);
    assert.equal(modalEl.hidden, true);
  }
});
