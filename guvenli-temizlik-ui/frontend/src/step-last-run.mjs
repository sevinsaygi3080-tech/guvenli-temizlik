// Adım kartı "son koşum" çipi: betik, düzenli adımların son koşumunu
// adım günlüğüne yazar (islem-gunlugu-adimlar.tsv); Go bunu StepInfo'nun
// lastStatus/lastWhen/lastDetail alanlarıyla geçirir. Çip, durum bilinmiyorsa
// (hiç koşulmadıysa) boş döner — karta sahte bilgi basılmaz.

const LAST_RUN_KEYS = {
  bitti: 'steps.lastRunOk',
  hata: 'steps.lastRunError',
  atlandi: 'steps.lastRunSkipped',
  basladi: 'steps.lastRunInterrupted',
};

// Kalıcı kapalı (ATLA) adımda yeniden-inceleme ipucu. Kapatma kararı
// uzun süre incelenmeden sürerse yaşı gösterilir; karar kaydı hiç yoksa
// (config'den elle eklenmiş ya da budanmış) gerekçenin bilinmediği açıkça
// söylenir — ikisi de "kapatma gerekçesiz" hükmü değildir, yalnızca
// yeniden bakma önerisidir.
export const SKIP_RECHECK_DAYS = 90;

export function skipRecheckHintHTML(step, t, escapeHTML) {
  if (!step?.disabled || step.decisionAgeDays === undefined) {
    return '';
  }
  if (step.decisionAgeDays < 0) {
    return `<span class="step-recheck-hint">${escapeHTML(t('steps.skipNoRecord'))}</span>`;
  }
  if (step.decisionAgeDays >= SKIP_RECHECK_DAYS) {
    return `<span class="step-recheck-hint">${escapeHTML(t('steps.skipStale', {days: step.decisionAgeDays}))}</span>`;
  }
  return '';
}

export function lastRunChipHTML(step, t, escapeHTML) {
  const key = LAST_RUN_KEYS[step.lastStatus];
  if (!key) {
    return '';
  }
  const when = (step.lastWhen || '').trim();
  const detail = (step.lastDetail || '').trim();
  const parts = [t(key, {when})];
  if (detail) {
    parts.push(detail);
  }
  return `<span class="step-last-run last-${escapeHTML(step.lastStatus)}">${escapeHTML(parts.join(' · '))}</span>`;
}
