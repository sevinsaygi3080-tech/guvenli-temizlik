import test from "node:test";
import assert from "node:assert/strict";

import {isBusyError} from "./operation-status.mjs";

test("lock conflicts from the script and UI mutex are recognized as busy", () => {
  assert.equal(isBusyError("Başka bir guvenli-temizlik süreci çalışıyor (PID 42)"), true);
  assert.equal(isBusyError("betik hata ile bitti: başka bir betik işlemi sürüyor; bitince tekrar dene"), true);
});

test("unrelated failures are not mislabeled as busy", () => {
  assert.equal(isBusyError("izin reddedildi"), false);
  assert.equal(isBusyError(new Error("dosya bulunamadı")), false);
});
