// İlk açılış rehberliği (Madde 12): "görüldü" işareti localStorage'da
// tutulur (güncelleme kartının kapatma deseniyle aynı). Saf karar fonksiyonu
// DOM'suz test edilir; main.js kartı buna göre çizer/kapatır.

export const FIRST_RUN_KEY = 'gt-first-run-seen';

// İşaret '1' değilse kart gösterilir (okunamayan depolama da gösterim sayılır;
// kapatma tıklaması oturum boyunca yine de gizler).
export function shouldShowFirstRun(seenValue) {
  return seenValue !== '1';
}
