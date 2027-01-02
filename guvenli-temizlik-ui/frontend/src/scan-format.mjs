// Boyut ve ölçüm etiketi biçimlendirmesi. Tarama paneli bunları kullanır;
// DOM'suz birim testi (scan-format.test.mjs) aynı fonksiyonları sınar.
import {t} from './i18n.mjs';

// Bayt degerini BigInt'e cevirir (madde 6): Go sozlesmesi baytlari dizge
// tasir; JS sayisi 2^53 ustunde yuvarlanir. Dizge tam sayi ya da guvenli
// tamsayi sayisi kabul edilir; guvensiz sayi / bozuk dizge null doner
// (cagiran "olculemedi" sayar — yuvarlanmis sayiyi kesin sanmaz).
export function bytesToBigInt(value) {
  if (typeof value === "bigint") return value;
  if (typeof value === "number") {
    return Number.isSafeInteger(value) ? BigInt(value) : null;
  }
  if (typeof value === "string") {
    const trimmed = value.trim();
    return /^-?\d+$/.test(trimmed) ? BigInt(trimmed) : null;
  }
  return null;
}

// BigInt bayti insan-okur bicime cevirir. Guvenli aralikta formatBytes ile
// birebir ayni cikti; buyuk degerlerde onda bir basamagi tam tamsayi
// bolmesiyle uretilir (kesinlik ondalik basamakta degil, karsilastirmada).
export function formatBytesBigInt(bytes) {
  if (typeof bytes !== "bigint" || bytes <= 0n) {
    return "0 B";
  }
  if (bytes <= BigInt(Number.MAX_SAFE_INTEGER)) {
    return formatBytes(Number(bytes));
  }
  const units = ["B", "KB", "MB", "GB", "TB"];
  let scaled = bytes * 10n;
  let unit = 0;
  while (scaled >= 10240n && unit < units.length - 1) {
    scaled /= 1024n;
    unit += 1;
  }
  if (unit === 0) {
    return `${scaled / 10n} B`;
  }
  return `${scaled / 10n}.${scaled % 10n} ${units[unit]}`;
}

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
// status=missing olarak işaretler. status=partial kısmi okumadır: boyut
// gösterilir ama "(kısmi)" etiketiyle eksik olabileceği belirtilir.
export function spotSizeText(spot) {
  if (spot?.status === "partial") {
    return t('common.partialSize', {size: formatBytes(spot.bytes)});
  }
  if (spot?.status !== "ok") {
    return t('common.unmeasured');
  }
  return formatBytes(spot.bytes);
}

// İşaretli farkı okunaklı biçime çevirir: büyüme kırmızı "▲ +x", küçülme
// yeşil "▼ -x"; fark bilinmiyorsa (null/undefined) ya da sıfırsa "—".
export function signedDelta(deltaBytes) {
  if (!Number.isFinite(deltaBytes) || deltaBytes === 0) {
    return { text: "—", kind: "flat" };
  }
  if (deltaBytes > 0) {
    return { text: `▲ +${formatBytes(deltaBytes)}`, kind: "up" };
  }
  return { text: `▼ -${formatBytes(-deltaBytes)}`, kind: "down" };
}

// Eğilim özeti: serinin ilk ve son değeri arasındaki farkı döndürür.
// En az iki nokta ve sıfırdan farklı değişim gerekir; yoksa null.
export function trendDelta(values) {
  const nums = (Array.isArray(values) ? values : []).filter((v) => Number.isFinite(v));
  if (nums.length < 2) return null;
  const first = nums[0];
  const last = nums[nums.length - 1];
  if (last === first) return null;
  return { first, last, delta: last - first, points: nums.length };
}

export function escapeHTML(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  }[c]));
}

// Çubuk genişliği yüzdesi: değere göre ölçekler, 0–100 aralığında tutar;
// görünürlük için pozitif en küçük değer %3 çizilir.
export function barPercent(value, max) {
  if (!Number.isFinite(value) || !Number.isFinite(max) || max <= 0 || value <= 0) {
    return 0;
  }
  const pct = Math.min(100, (value / max) * 100);
  return pct > 0 && pct < 3 ? 3 : Math.round(pct);
}

// Büyüme modeli tahmini (Go tarafında eğitilir): günlük değişim ve +30 gün
// öngörüsü tek solukta. Tahmin yoksa boş döner (çağıran göstermez).
export function growthForecastText(spot, t) {
  if (spot?.forecast30dBytes === undefined && spot?.growthPerDayBytes === undefined) return '';
  const params = {
    perDay: signedDelta(spot.growthPerDayBytes).text,
    size: formatBytes(spot.forecast30dBytes),
  };
  // Kuşak varsa nokta tahmin tek başına sunulmaz: aralık da yazılır.
  // (Kısmi sıralama: kesin sıralama iddiası yerine belirsizlik görünür.)
  // Kuşak varlığı üst sınır alanının gönderilmesiyle gösterilir; alt
  // sınır geniş kuşakta 0'a kenetlenir ve anlamlı bir değerdir.
  if (spot.forecastHi30dBytes !== undefined) {
    return t('scan.growthForecastBand', {
      ...params,
      lo: formatBytes(spot.forecastLo30dBytes ?? 0),
      hi: formatBytes(spot.forecastHi30dBytes),
    });
  }
  return t('scan.growthForecast', params);
}

// Envanter dosya etiketini rozet sınıfına eşler: eski amber, korumali mor,
// sparse mavi-gri, cache/cop nötr gri; bilinmeyen etiket nötr kalır.
export function labelClass(label) {
  const text = String(label ?? "");
  if (text.startsWith("eski")) return "lbl old";
  if (text.startsWith("korumali")) return "lbl protected";
  if (text.startsWith("sparse")) return "lbl sparse";
  if (text.startsWith("cache") || text.startsWith("cop")) return "lbl cache";
  return "lbl";
}

// SVG kıvılcım çizgisi noktaları: artan değerler yukarı gider, uçlar pad
// kadar içeride kalır, düz seride çizgi ortada yatay durur. Yetersiz ya da
// geçersiz girdide boş dizgi döner (çağıran blok göstermez).
export function sparklinePoints(values, width, height) {
  const nums = (Array.isArray(values) ? values : []).filter((v) => Number.isFinite(v));
  if (nums.length < 2 || !(width > 0) || !(height > 0)) return "";
  const min = Math.min(...nums);
  const max = Math.max(...nums);
  const range = max - min;
  const pad = Math.min(2, height / 4);
  return nums.map((v, i) => {
    const x = (i * width) / (nums.length - 1);
    const frac = range === 0 ? 0.5 : (v - min) / range;
    const y = pad + (1 - frac) * (height - 2 * pad);
    return `${x.toFixed(1)},${y.toFixed(1)}`;
  }).join(" ");
}

// Büyüyen kaynaklar: önceki taramaya göre yalnızca iki tarama da ölçülmüş ve
// aynı ölçüm tamlığındaysa (ok↔ok, partial↔partial) kıyaslanır; kısmi toplam
// tam toplamın yanında sahte artış göstermesin. Büyükten küçüğe sıralı döner.
export function growingSpots(spots, prevSpots) {
  const measured = (s) => s?.status === "ok" || s?.status === "partial";
  const prevByPath = new Map((prevSpots || []).map((s) => [s.path, s]));
  const out = [];
  for (const spot of spots || []) {
    const prev = prevByPath.get(spot.path);
    if (!measured(spot) || !measured(prev) || spot.status !== prev.status) continue;
    const delta = (spot.bytes || 0) - (prev.bytes || 0);
    if (delta > 0) out.push({ spot, delta });
  }
  return out.sort((a, b) => b.delta - a.delta);
}
