// Arayüz durumu kalıcılığı (madde 4): son sekme ve işaretli temizlik
// adımları localStorage'da tutulur; açılışta geri yüklenir. Saf ayrıştırma
// fonksiyonları DOM'suz test edilir (ui-state.test.mjs); main.js okur/yazar.
import {isTabName} from './tabs.mjs';

export const UI_TAB_KEY = 'gt-ui-tab';
export const UI_STEPS_KEY = 'gt-ui-steps';

// Saklanan sekme adı geçerli bir ana sekme ise aynen döner; değilse null
// (çağıran varsayılan sekmeyi açar).
export function parseStoredTab(value) {
  return isTabName(value) ? value : null;
}

// Saklanan adım listesini (JSON dizisi) bilinen adımlara göre süzer:
// bilinmeyen/tekrar eden adımlar düşer. Anahtar yoksa ya da değer bozuksa
// null döner — çağıran "kayıtlı seçim yok" sayıp varsayılan davranışı
// (etkin adımların tamamı işaretli) uygular. Boş dizi geçerli seçimdir.
export function parseStoredSteps(value, knownIds) {
  if (typeof value !== 'string' || value === '') return null;
  let parsed;
  try {
    parsed = JSON.parse(value);
  } catch {
    return null;
  }
  if (!Array.isArray(parsed)) return null;
  const known = new Set(Array.isArray(knownIds) ? knownIds : []);
  const seen = new Set();
  const result = [];
  for (const id of parsed) {
    if (typeof id === 'string' && known.has(id) && !seen.has(id)) {
      seen.add(id);
      result.push(id);
    }
  }
  // Kayit bos degildi ama bilinen adim kalmadiysa (adim kaldirildi/yeniden
  // adlandirildi) bos secim degil "kayit yok" say: varsayilan uygulanir.
  // Bilinerek bosaltilmis secim ([]) yukarida ayirt edilir.
  if (result.length === 0 && parsed.length > 0) return null;
  return result;
}

export function serializeSteps(ids) {
  return JSON.stringify(Array.isArray(ids) ? ids.filter((id) => typeof id === 'string') : []);
}
