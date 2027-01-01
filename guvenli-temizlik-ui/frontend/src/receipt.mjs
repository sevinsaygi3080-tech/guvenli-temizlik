// Betik çıktısındaki silme makbuzu satırlarını toplar. Koşu sonunda basılan
// konsolid blok ("Makbuz özeti:" satırları) varsa kart onu gösterir (adım
// adım Makbuz/Doğrulama satırlarıyla çift göstermemek için); yaşam döngüsü
// satırı planda ayrıca değerlidir, özetle birlikte eklenir. Blok yoksa eski
// davranış: "Makbuz: ...", "Doğrulama: ..." satırları.

// Saf yardımcı: DOM işi main.js'de kalır, burası birim testle kilitlenir.
export function receiptLines(output) {
  const lines = String(output ?? "")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
  const ozet = lines.filter((line) => line.startsWith("Makbuz özeti:"));
  if (ozet.length > 0) {
    // deneme: satırı da özetle birlikte gelir (21.3 deneme kaydı).
    return [...ozet, ...lines.filter((line) => line.startsWith("Plan yaşam döngüsü:") || line.startsWith("Boşaltma makbuzu:") || line.startsWith("deneme:"))];
  }
  return lines.filter((line) => line.startsWith("Makbuz:") || line.startsWith("Doğrulama:") || line.startsWith("Plan yaşam döngüsü:") || line.startsWith("Boşaltma makbuzu:") || line.startsWith("deneme:"));
}
