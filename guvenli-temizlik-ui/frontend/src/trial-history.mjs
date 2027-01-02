import {bytesToBigInt, formatBytesBigInt} from './scan-format.mjs';

// Deneme geçmişi kartı (21.3 kalıcı yüzeyi): denemeler.tsv kayıtları
// yenisi üstte listelenir. Hüküm kayda yazıldığı hâliyle gösterilir —
// katsayı sonradan ayarlanmaz, tutmadı kaydı da durur. Ölçülemeyen
// bayt hücresi (-1) "ölçülemedi" olarak açıkça yazılır; tamamlama ya
// da satır varlığı olumlu hükme çevrilmez (M3/M4).

const VERDICT_KEYS = {
  tuttu: 'trial.verdictOk',
  'tutmadı': 'trial.verdictMiss',
  belirlenemiyor: 'trial.verdictUnknown',
};

// Tanınmayan hüküm bilinmiyorluğa indirgenir (Go tarafı da aynı
// indirgemeyi yapar; burada ikinci savunma katmanıdır).
export function trialVerdictKey(verdict) {
  return VERDICT_KEYS[verdict] || 'trial.verdictUnknown';
}

function verdictClass(verdict) {
  if (verdict === 'tuttu') return 'tuttu';
  if (verdict === 'tutmadı') return 'tutmadi';
  return 'belirlenemiyor';
}

function bytesCell(value, t, formatBytes) {
  // Baytlar Go'dan dizge gelir (madde 6); BigInt kesin karsilastirmayi korur.
  // Guvenli aralikta gecen bicimleyici (testler/formatBytes) aynen kullanilir.
  const big = bytesToBigInt(value);
  if (big === null || big < 0n) {
    return t('steps.gainUnmeasured');
  }
  if (!formatBytes) {
    return `${big} B`;
  }
  return big <= BigInt(Number.MAX_SAFE_INTEGER)
    ? formatBytes(Number(big))
    : formatBytesBigInt(big);
}

export function trialHistoryHTML(records, t, escapeHTML, formatBytes) {
  const list = Array.isArray(records) ? records : [];
  if (list.length === 0) {
    return `<div class="result-empty">${escapeHTML(t('trial.empty'))}</div>`;
  }
  const rows = list.map((r) => `
    <div class="trial-row trial-${escapeHTML(verdictClass(r?.verdict))}">
      <span class="trial-when">${escapeHTML(r?.when || '')}</span>
      <span>${escapeHTML(t('trial.expected'))}: ${escapeHTML(bytesCell(r?.expectedBytes, t, formatBytes))}</span>
      <span>${escapeHTML(t('trial.actual'))}: ${escapeHTML(bytesCell(r?.actualBytes, t, formatBytes))}</span>
      <span class="trial-verdict">${escapeHTML(t(trialVerdictKey(r?.verdict)))}</span>
    </div>`).join('');
  return `<div class="trial-list">${rows}</div>`;
}
