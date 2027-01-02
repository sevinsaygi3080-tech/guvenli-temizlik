// Temizlik raporu dışa aktarımı (madde 8): tamamlanan bir uygulamanın
// düz metin kaydı — plan beklentisi, adım dökümü, hariç tutulan yollar ve
// betiğin makbuz satırları. Makbuz satırları betik çıktısıdır ve yerelleş-
// tirilmez (teknik rapordaki gibi; gerçekleşen de orada yazar, buradan
// sayı ayrıştırılmaz). Saf kurucu: DOM işi main.js'de kalır.
import {receiptLines} from './receipt.mjs';

function stepBytesText(bytes, t, formatBytes) {
  if (!Number.isFinite(bytes) || bytes < 0) {
    return t('steps.gainUnmeasured');
  }
  return formatBytes(bytes);
}

export function buildCleanupReport({plan, output, excludedPaths, version, generatedAt, t, formatBytes} = {}) {
  const steps = Array.isArray(plan?.steps) ? plan.steps : [];
  const lines = [
    t('cleanupReport.title'),
    `${t('cleanupReport.generated')}: ${generatedAt ? new Date(generatedAt).toISOString() : '—'}`,
    `${t('cleanupReport.version')}: ${version || '—'}`,
    '',
    `== ${t('cleanupReport.secSummary')} ==`,
    `${t('cleanupReport.files')}: ${plan?.fileCount ?? 0}`,
    `${t('cleanupReport.expectedGain')}: ${formatBytes(plan?.totalBytes || 0)}`,
    `${t('cleanupReport.secSteps')}: ${steps.length}`,
  ];
  lines.push('', `== ${t('cleanupReport.secSteps')} ==`);
  if (steps.length === 0) {
    lines.push('(—)');
  } else {
    for (const s of steps) {
      lines.push(`- ${s?.id ?? '?'}: ${s?.count ?? 0} · ${stepBytesText(s?.bytes, t, formatBytes)}`);
    }
  }
  const excluded = Array.isArray(excludedPaths) ? excludedPaths.filter(Boolean) : [];
  if (excluded.length > 0) {
    lines.push('', `== ${t('cleanupReport.secExcluded')} ==`);
    for (const p of excluded) lines.push(`- ${p}`);
  }
  lines.push('', `== ${t('cleanupReport.secReceipt')} ==`);
  const receipts = receiptLines(output);
  if (receipts.length === 0) {
    lines.push(t('cleanupReport.noReceipt'));
  } else {
    lines.push(...receipts);
  }
  return lines.join('\n') + '\n';
}
