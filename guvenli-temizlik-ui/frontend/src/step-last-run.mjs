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

// Kalıcı kapalı (ATLA) adımda yeniden-inceleme ipucu. Önce karşı örnek
// tetikleyicisi (karar sonrası ölçülen potansiyel, bölüm 15); sonra
// kapatma kararı uzun süre incelenmeden sürerse yaşı gösterilir; karar
// kaydı hiç yoksa (config'den elle eklenmiş ya da budanmış) gerekçenin
// bilinmediği açıkça
// söylenir — ikisi de "kapatma gerekçesiz" hükmü değildir, yalnızca
// yeniden bakma önerisidir.
export const SKIP_RECHECK_DAYS = 30;

export function skipRecheckHintHTML(step, t, escapeHTML, formatBytes) {
  if (!step?.disabled || step.decisionAgeDays === undefined) {
    return '';
  }
  // Karşı örnek tetikleyicisi (15): karar sonrası taramada ölçülen
  // potansiyel, karar öncesinde ölçülmüş değilse koşul değişmiş
  // sayılır; ipucu olguyu söyler, hüküm kurmaz. Kısmi ölçüm eksik sayar.
  if (step.conditionChanged && step.potentialBytes > 0) {
    const bytes = formatBytes ? formatBytes(step.potentialBytes) : String(step.potentialBytes);
    const shown = step.potentialPartial ? `≥ ${bytes}` : bytes;
    return `<span class="step-recheck-hint">${escapeHTML(t('steps.skipPotential', {bytes: shown}))}</span>`;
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
  // Betik, kazancı ölçülemeyen bitmiş koşumu da "bitti" yazar; ayrıntı
  // bunu söyler ("kazanç ölçülemedi"). Tamamlanma hükmü, ölçülemeyen
  // sonucu olumlu bir değere çevirmez: çip bilinmiyorluğu açıkça gösterir.
  const detail = (step.lastDetail || '').trim();
  const unmeasured = step.lastStatus === 'bitti' && detail.includes('ölçülemedi');
  const key = unmeasured ? 'steps.lastRunUnmeasured' : LAST_RUN_KEYS[step.lastStatus];
  if (!key) {
    return '';
  }
  const when = (step.lastWhen || '').trim();
  const parts = [t(key, {when})];
  if (detail && !unmeasured) {
    parts.push(detail);
  }
  const cls = unmeasured ? 'bilinmiyor' : step.lastStatus;
  return `<span class="step-last-run last-${escapeHTML(cls)}">${escapeHTML(parts.join(' · '))}</span>`;
}
