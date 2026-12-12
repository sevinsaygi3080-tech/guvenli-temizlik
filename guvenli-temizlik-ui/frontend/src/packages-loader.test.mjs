import test from "node:test";
import assert from "node:assert/strict";

import {createPackagesLoader} from "./packages-loader.mjs";

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return {promise, resolve, reject};
}

function flush() {
  return new Promise((resolve) => setImmediate(resolve));
}

function fixture(scanImpl = () => Promise.resolve({items: []})) {
  let busy = false;
  let loader;
  const calls = [];
  const events = [];
  const setBusy = (value) => {
    busy = value;
    events.push(`busy:${value}`);
    if (!value) loader?.idle();
  };
  loader = createPackagesLoader({
    isBusy: () => busy,
    setBusy,
    scan: () => { calls.push("scan"); return scanImpl(); },
    onStart: () => events.push("start"),
    onSuccess: (value) => events.push(`success:${value.items.length}`),
    onError: (err) => events.push(`error:${err.message}`),
  });
  return {
    loader, calls, events,
    setExternalBusy(value) { busy = value; if (!value) loader.idle(); },
    isBusy() { return busy; },
  };
}

test("opening package scan marks UI busy before invoking scan; completion restores idle", async () => {
  const pending = deferred();
  const f = fixture(() => pending.promise);
  assert.equal(f.loader.load(), true);
  assert.equal(f.isBusy(), true);
  assert.deepEqual(f.events, ["busy:true", "start"]);
  await flush();
  assert.deepEqual(f.calls, ["scan"]);

  pending.resolve({items: [1]});
  await flush();
  assert.equal(f.isBusy(), false);
  assert.deepEqual(f.events, ["busy:true", "start", "success:1", "busy:false"]);
});

test("a load requested during another busy operation queues and runs once at idle", async () => {
  const f = fixture();
  f.setExternalBusy(true);
  assert.equal(f.loader.load(), false);
  assert.equal(f.loader.queued, true);
  assert.deepEqual(f.calls, []);

  f.setExternalBusy(false);
  assert.equal(f.isBusy(), true);
  assert.equal(f.loader.queued, false);
  await flush();
  assert.deepEqual(f.calls, ["scan"]);
  await flush();
  assert.equal(f.isBusy(), false);
});

test("duplicate refresh requests during a running scan coalesce to one follow-up", async () => {
  const first = deferred();
  const second = deferred();
  let turn = 0;
  const f = fixture(() => (++turn === 1 ? first.promise : second.promise));

  f.loader.load();
  await flush();
  assert.deepEqual(f.calls, ["scan"]);
  assert.equal(f.loader.load(), false);
  assert.equal(f.loader.load(), false);
  assert.equal(f.loader.queued, true);

  first.resolve({items: [1]});
  await flush();
  await flush();
  assert.deepEqual(f.calls, ["scan", "scan"]);
  assert.equal(f.isBusy(), true);
  assert.equal(f.loader.queued, false);

  second.resolve({items: []});
  await flush();
  assert.equal(f.isBusy(), false);
  assert.equal(f.calls.length, 2);
});

test("scan failures are surfaced and release the busy state", async () => {
  const f = fixture(() => Promise.reject(new Error("kilit hatası")));
  f.loader.load();
  await flush();
  await flush();
  assert.equal(f.isBusy(), false);
  assert.deepEqual(f.events, ["busy:true", "start", "error:kilit hatası", "busy:false"]);
});
