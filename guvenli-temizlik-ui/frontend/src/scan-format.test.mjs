import test from "node:test";
import assert from "node:assert/strict";

import { formatBytes, spotSizeText } from "./scan-format.mjs";

test("ölçülemeyen konum 'ölçülemedi' yazar", () => {
  const denied = {
    path: "/var/lib/docker",
    label: "Docker imajları",
    hint: "docker system prune",
    step: "",
    bytes: 0,
    status: "denied",
  };
  assert.equal(spotSizeText(denied), "ölçülemedi");
});

test("bilinmeyen ya da eksik durum boyut uydurmaz", () => {
  assert.equal(spotSizeText({ bytes: 4096, status: "missing" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096, status: "error" }), "ölçülemedi");
  assert.equal(spotSizeText({ bytes: 4096 }), "ölçülemedi");
  assert.equal(spotSizeText(null), "ölçülemedi");
});

test("ölçülen konum boyutunu biçimlendirir", () => {
  assert.equal(spotSizeText({ bytes: 0, status: "ok" }), "0 B");
  assert.equal(spotSizeText({ bytes: 1234567, status: "ok" }), "1.2 MB");
  assert.equal(formatBytes(39672173052), "36.9 GB");
});
