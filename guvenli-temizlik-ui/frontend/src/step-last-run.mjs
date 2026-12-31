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
