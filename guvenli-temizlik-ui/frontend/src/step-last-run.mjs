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

// Kilitlenme hükmü (14.4): yalnız kapalı adımda basılır. Go
// (app_kilitlenme.go) üç koşulu kayıtlardan türetir; hüküm ancak
// üçü birlikte gösterilirse "kilitlenme"dir, eksikse hüküm
// "belirlenemiyor" kalır ve eksik koşullar tek tek adlandırılır —
// eksik hücre olumsuza çevrilmez (üç değer ilkesi).
const LOCK_MISSING_KEYS = {
  reason: 'steps.lockMissingReason',
  function: 'steps.lockMissingFunction',
  newInfo: 'steps.lockMissingNewInfo',
};

export function lockVerdictHTML(step, t, escapeHTML) {
  if (!step?.disabled || !step.lockVerdict) {
    return '';
  }
  if (step.lockVerdict === 'kilitlenme') {
    return `<span class="step-lock-verdict lock-established">${escapeHTML(t('steps.lockVerdictLock'))}</span>`;
  }
  const labels = (step.lockMissing || [])
    .filter((code) => LOCK_MISSING_KEYS[code])
    .map((code) => escapeHTML(t(LOCK_MISSING_KEYS[code])));
  const suffix = labels.length ? ` — ${escapeHTML(t('steps.lockMissingLabel'))}: ${labels.join(' · ')}` : '';
  return `<span class="step-lock-verdict">${escapeHTML(t('steps.lockVerdictUnknown'))}${suffix}</span>`;
}

// Adım günlüğü ayrıntı kodları (5.5): G<kod>[:<sayı|->[:<sayı|->]].
// '-' ölçülemeyen yük demektir. Kodlar mekanizma adı taşımaz; anlam
// i18n etiketlerindedir (steps.detailG*). Tanınmayan ayrıntı eski
// serbest metindir: olduğu gibi gösterilir, yorumlanmaz (geriye
// dönüklük — uyduurma yerine kayıt aynen durur).
const DETAIL_CODE_RE = /^G([1-9])(?::(\d{1,18}|-))?(?::(\d{1,18}|-))?$/;

// Katı alan sayısı: eksik/fazla yük taşıyan ayrıntı yorumlanmaz,
// ham gösterilir (bozuk kayıt geçerli sonuç gibi görünmez).
// G7/G8/G9 pencere teşhisidir (10.1, M8): araç yok / yol yok / kaynak yok;
// yük taşımaz — kapalı pencerenin cinsi kodun kendisidir.
const DETAIL_ARITY = {'1': 0, '2': 1, '3': 0, '4': 2, '5': 1, '6': 1, '7': 0, '8': 0, '9': 0};

export function parseStepDetail(detail) {
  const m = DETAIL_CODE_RE.exec((detail || '').trim());
  if (!m) {
    return null;
  }
  const fields = [m[2], m[3]].filter((f) => f !== undefined);
  if (fields.length !== DETAIL_ARITY[m[1]]) {
    return null;
  }
  return {code: m[1], fields};
}

function bytesOrUnmeasured(field, t, formatBytes) {
  if (field === undefined || field === '-') {
    return t('steps.gainUnmeasured');
  }
  return formatBytes ? formatBytes(Number(field)) : `${field} B`;
}

export function stepDetailText(detail, t, formatBytes) {
  const parsed = parseStepDetail(detail);
  if (!parsed) {
    return detail;
  }
  const [f1, f2] = parsed.fields;
  switch (parsed.code) {
    case '1': return t('steps.detailG1');
    case '2': return t('steps.detailG2', {bytes: bytesOrUnmeasured(f1, t, formatBytes)});
    case '3': return t('steps.detailG3');
    case '4': return t('steps.detailG4', {code: f1 ?? '', gain: bytesOrUnmeasured(f2, t, formatBytes)});
    case '5': return t('steps.detailG5', {gain: bytesOrUnmeasured(f1, t, formatBytes)});
    case '6': return t('steps.detailG6', {gain: bytesOrUnmeasured(f1, t, formatBytes)});
    case '7': return t('steps.detailG7');
    case '8': return t('steps.detailG8');
    case '9': return t('steps.detailG9');
    default: return detail;
  }
}

// Kullanıcı kararının gerekçe kodu (M7): 1..3 kayıtlı gerekçeler;
// 0 = belirtilmedi/kayıt yok (satır hiç basılmaz — uydurma yerine sessiz).
const REASON_KEYS = {1: 'steps.reasonNeeded', 2: 'steps.reasonLater', 3: 'steps.reasonRisky'};

export function decisionReasonHTML(step, t, escapeHTML) {
  const key = REASON_KEYS[step?.decisionReason];
  if (!key) {
    return '';
  }
  return `<span class="step-decision-reason">${escapeHTML(t('steps.decisionReason', {reason: t(key)}))}</span>`;
}

export function lastRunChipHTML(step, t, escapeHTML, formatBytes) {
  // Betik, kazancı ölçülemeyen bitmiş koşumu da "bitti" yazar; ayrıntı
  // bunu söyler (kodlu kayıtta G6:-, eskide "kazanç ölçülemedi").
  // Tamamlanma hükmü, ölçülemeyen sonucu olumlu bir değere çevirmez:
  // çip bilinmiyorluğu açıkça gösterir.
  const detail = (step.lastDetail || '').trim();
  const parsed = parseStepDetail(detail);
  const unmeasured = step.lastStatus === 'bitti' && (parsed
    ? parsed.code === '6' && parsed.fields[0] === '-'
    : detail.includes('ölçülemedi'));
  const key = unmeasured ? 'steps.lastRunUnmeasured' : LAST_RUN_KEYS[step.lastStatus];
  if (!key) {
    return '';
  }
  const when = (step.lastWhen || '').trim();
  const parts = [t(key, {when})];
  const detailText = stepDetailText(detail, t, formatBytes);
  if (detailText && !unmeasured) {
    parts.push(detailText);
  }
  const cls = unmeasured ? 'bilinmiyor' : step.lastStatus;
  return `<span class="step-last-run last-${escapeHTML(cls)}">${escapeHTML(parts.join(' · '))}</span>`;
}
