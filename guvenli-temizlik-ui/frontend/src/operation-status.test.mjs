import test from "node:test";
import assert from "node:assert/strict";

import {createBusyRetry, isBusyError} from "./operation-status.mjs";

test("lock conflicts from the script and UI mutex are recognized as busy", () => {
  assert.equal(isBusyError("Başka bir guvenli-temizlik süreci çalışıyor (PID 42)"), true);
  assert.equal(isBusyError("betik hata ile bitti: başka bir betik işlemi sürüyor; bitince tekrar dene"), true);
});

test("busy retry remembers and re-invokes the last action", () => {
  const retry = createBusyRetry();
  assert.equal(retry.pending, false);
  assert.equal(retry.retry(), false);

  let calls = 0;
  retry.remember(() => { calls += 1; });
  assert.equal(retry.pending, true);
  assert.equal(retry.retry(), true);
  assert.equal(calls, 1);

  retry.remember(() => { throw new Error('boom'); });
  assert.equal(retry.retry(), false);

  retry.remember('not-a-function');
  assert.equal(retry.pending, false);
  retry.remember(() => {});
  retry.clear();
  assert.equal(retry.pending, false);
});

test("unrelated failures are not mislabeled as busy", () => {
  assert.equal(isBusyError("izin reddedildi"), false);
  assert.equal(isBusyError(new Error("dosya bulunamadı")), false);
});
