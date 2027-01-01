import test from "node:test";
import assert from "node:assert/strict";

import {createInventoryView} from "./inventory-view.mjs";

// Klasör izleri: hariç dizinler (geri alma geçmişi / elle işaret) envanter
// satırlarında rozet + işaret düğmesi olarak görünür; büyüyen satırının
// plan seçim kutusu kilitlenir; liste bloğu kaynaktan beslenir.

function fakeEl() {
  return {innerHTML: "", textContent: "", style: {}};
}

function makeView() {
  const els = {
    invResultsEl: fakeEl(),
    invGrowEl: fakeEl(),
    invFilesEl: fakeEl(),
    invRememberedEl: fakeEl(),
    fsTextEl: fakeEl(),
    fsFillEl: fakeEl(),
  };
  const view = createInventoryView({
    document: {querySelector: () => null},
    ...els,
    refreshResultsEmpty: () => {},
    updateTabBadges: () => {},
  });
  return {view, els};
}

const INV = {
  trackedFiles: 10,
  totalDiskBytes: 1000,
  complete: true,
  filesystem: null,
  dirs: [
    {path: "/home/u/korunan", diskBytes: 600, count: 3, deltaDiskBytes: 0},
    {path: "/home/u/acik", diskBytes: 400, count: 2, deltaDiskBytes: 0},
  ],
  growing: [{path: "/home/u/korunan/buyuk.bin", deltaDiskBytes: 50}],
  topFiles: [{path: "/home/u/korunan/buyuk.bin", diskBytes: 100, labels: []}],
  openDeleted: [],
  history: [],
  changes: null,
};

test("hariç klasör rozeti, işaret düğmesi ve liste bloğu çizilir", () => {
  const {view, els} = makeView();
  view.setFolderExclusions([
    {path: "/home/u/korunan", source: "geri-alma", when: "2026-01-01 10:00:00"},
  ]);
  view.renderInventory(INV);
  const html = els.invResultsEl.innerHTML;
  assert.match(html, /excluded-badge/);
  assert.match(html, /hariç tutuldu/);
  assert.match(html, /data-path="\/home\/u\/korunan" data-excluded="true"[^>]*>Hariçliği kaldır</);
  assert.match(html, /Silme önerilerinden hariç klasörler/);
  assert.match(html, /geri alma geçmişi koruyor/);
  // İşaretlenmemiş dizinde düğme "Hariç tut" etiketiyle gelir.
  assert.match(html, /data-path="\/home\/u\/acik" data-excluded="false"[^>]*>Hariç tut</);
  // Hariç dizindeki büyüyen dosyada plan seçim kutusu kilitlidir.
  assert.match(els.invGrowEl.innerHTML, /inv-grow-check[^>]*disabled/);
  // Büyük dosya satırı da rozeti taşır.
  assert.match(els.invFilesEl.innerHTML, /excluded-badge/);
});

test("boş envanterde ve envanter yokken hariç listesi görünür", () => {
  const {view, els} = makeView();
  // Envanter hiç çizilmeden: işaretler yine de listelenmeli/kaldırılabilmeli.
  view.setFolderExclusions([
    {path: "/home/u/korunan", source: "kullanici", when: "2026-01-01 10:00:00"},
  ]);
  assert.match(els.invResultsEl.innerHTML, /Silme önerilerinden hariç klasörler/);
  view.setFolderExclusions([]);
  assert.doesNotMatch(els.invResultsEl.innerHTML, /excluded-row/);
  // Boş envanter çizimi de listeyi gizlememeli.
  view.setFolderExclusions([
    {path: "/home/u/korunan", source: "geri-alma", when: "2026-01-01 10:00:00"},
  ]);
  view.renderInventory({...INV, dirs: [], growing: [], topFiles: [], openDeleted: []});
  assert.match(els.invResultsEl.innerHTML, /Silme önerilerinden hariç klasörler/);
});

test("hariç işareti kalkınca rozet ve liste kaybolur", () => {
  const {view, els} = makeView();
  view.setFolderExclusions([
    {path: "/home/u/korunan", source: "kullanici", when: "2026-01-01 10:00:00"},
  ]);
  view.renderInventory(INV);
  assert.match(els.invResultsEl.innerHTML, /elle işaretlendi/);
  view.setFolderExclusions([]);
  assert.doesNotMatch(els.invResultsEl.innerHTML, /excluded-badge/);
  assert.doesNotMatch(els.invResultsEl.innerHTML, /Silme önerilerinden hariç klasörler/);
});
