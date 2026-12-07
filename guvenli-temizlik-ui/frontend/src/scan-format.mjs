// Boyut ve ölçüm etiketi biçimlendirmesi. Tarama paneli bunları kullanır;
// DOM'suz birim testi (scan-format.test.mjs) aynı fonksiyonları sınar.

export function formatBytes(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return "0 B";
  }
  const units = ["B", "KB", "MB", "GB", "TB"];
  let value = bytes;
  let unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  return `${value.toFixed(unit === 0 ? 0 : 1)} ${units[unit]}`;
}

// Ölçülemeyen konum boyut yerine "ölçülemedi" gösterir; betik bu satırları
// status=denied (izin/okunamama), status=error (yetki dışı ölçüm hatası) ya da
// status=missing olarak işaretler. Ayrım raporda öneriyi belirler, etiketi değil.
export function spotSizeText(spot) {
  if (!spot || spot.status !== "ok") {
    return "ölçülemedi";
  }
  return formatBytes(spot.bytes);
}
