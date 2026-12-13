// Betik çıktısındaki silme makbuzu satırlarını toplar. Makbuz satırları
// "Makbuz: ..." (önce/sonra ölçümü) ve "Doğrulama: ..." (yol/paket yokluğu)
// önekleriyle yazılır; kart bunları tek özet olarak gösterir.

// Saf yardımcı: DOM işi main.js'de kalır, burası birim testle kilitlenir.
export function receiptLines(output) {
  return String(output ?? "")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.startsWith("Makbuz:") || line.startsWith("Doğrulama:"));
}
