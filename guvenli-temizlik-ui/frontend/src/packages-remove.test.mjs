import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createPackagesRemover} from './packages-remove.mjs';

function harness(selected, {failApt = false} = {}) {
  const calls = {removePackages: [], removeApps: [], planned: [], statuses: [], failures: [], busy: [], outputs: [], reloads: 0};
  const removeSelected = createPackagesRemover({
    checked: (kind) => selected[kind] || [],
    removePackages: async (names, simulation) => {
      calls.removePackages.push([names, simulation]);
      if (failApt) throw new Error('kilit meşgul');
      return 'apt kaldırıldı';
    },
    removeApps: async (kind, names) => {
      calls.removeApps.push([kind, names]);
      return `${kind} kaldırıldı`;
    },
    addImagesToPlan: async (paths) => { calls.planned.push(paths); },
    setBusy: (v) => calls.busy.push(v),
    setOutput: (text, label, append) => calls.outputs.push([text, label, append]),
    showStatus: (msg, kind) => calls.statuses.push([msg, kind]),
    showFailure: (err, msg, busyMsg) => calls.failures.push([String(err), msg, busyMsg]),
    reload: () => { calls.reloads++; },
  });
  return {calls, removeSelected};
}

test('yalnızca AppImage seçiliyse kaldırma plana gider, apt/snap/flatpak çağrılmaz', async () => {
  const paths = ['/home/x/Apps/Foo-1.0.AppImage'];
  const {calls, removeSelected} = harness({appimage: paths});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: true, reason: 'planned'});
  assert.deepEqual(calls.planned, [paths]);
  assert.deepEqual(calls.removePackages, []);
  assert.deepEqual(calls.removeApps, []);
  assert.equal(calls.reloads, 0);
  assert.deepEqual(calls.failures, []);
});

test('apt ve AppImage birlikte seçiliyse önce apt kaldırılır, sonra plan hazırlanır', async () => {
  const paths = ['/home/x/Apps/Foo-1.0.AppImage'];
  const {calls, removeSelected} = harness({apt: ['eski-paket'], appimage: paths});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: true, reason: 'planned'});
  assert.deepEqual(calls.removePackages, [[['eski-paket'], false]]);
  assert.deepEqual(calls.planned, [paths]);
  assert.equal(calls.reloads, 0);
  assert.deepEqual(calls.busy, [true, false]);
});

test('apt kaldırma başarısızsa AppImage plana eklenmez ve hata bildirilir', async () => {
  const {calls, removeSelected} = harness({apt: ['paket'], appimage: ['/home/x/Foo.AppImage']}, {failApt: true});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: false, reason: 'failed'});
  assert.deepEqual(calls.planned, []);
  assert.equal(calls.failures.length, 1);
  assert.match(calls.failures[0][1], /AppImage'lar plana eklenmedi/);
  assert.match(calls.failures[0][2], /kilit/);
});

test('yalnızca apt seçiliyse kaldırılır ve liste yenilenir', async () => {
  const {calls, removeSelected} = harness({apt: ['bir', 'iki']});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: true, reason: 'removed'});
  assert.deepEqual(calls.removePackages, [[['bir', 'iki'], false]]);
  assert.deepEqual(calls.planned, []);
  assert.equal(calls.reloads, 1);
  assert.deepEqual(calls.statuses.at(-1), ['Seçilen uygulamalar kaldırıldı.', 'success']);
});

test('snap ve flatpak birlikte kaldırılır', async () => {
  const {calls, removeSelected} = harness({snap: ['s1'], flatpak: ['f1', 'f2']});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: true, reason: 'removed'});
  assert.deepEqual(calls.removeApps, [['snap', ['s1']], ['flatpak', ['f1', 'f2']]]);
  assert.equal(calls.reloads, 1);
});

test('hiçbir şey seçili değilse hata verilir, hiçbir kaldırma çağrısı yapılmaz', async () => {
  const {calls, removeSelected} = harness({});
  const result = await removeSelected();
  assert.deepEqual(result, {ok: false, reason: 'empty'});
  assert.deepEqual(calls.statuses, [['Kaldırmak için en az bir paket/uygulama ya da AppImage seçin.', 'error']]);
  assert.deepEqual(calls.removePackages, []);
  assert.deepEqual(calls.removeApps, []);
  assert.deepEqual(calls.planned, []);
  assert.equal(calls.reloads, 0);
});
