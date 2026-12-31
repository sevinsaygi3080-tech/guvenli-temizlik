// One-click diagnostic report: assembles version, system profile,
// doctor findings and the last operation journal into a single text the
// user can paste into an issue. The report is a diagnostic artifact and
// stays Turkish like all script output (it is meant for maintainers).
// It contains no secrets: versions, sizes, paths and log lines only.
import {formatBytes} from './scan-format.mjs';

const JOURNAL_MAX_CHARS = 6000;

function systemLines(profile) {
  if (!profile) return ['(sistem bilgisi alınamadı)'];
  const lines = [];
  if (profile.os) lines.push(`OS: ${profile.os}`);
  if (profile.kernel) lines.push(`Kernel: ${profile.kernel}`);
  if (profile.cpu) lines.push(`CPU: ${profile.cpu}${profile.cores ? ` (${profile.cores} çekirdek)` : ''}`);
  if (profile.ramTotalBytes > 0) {
    lines.push(`RAM: ${formatBytes(profile.ramTotalBytes)}` +
      (profile.ramAvailableBytes > 0 ? ` (boşta ${formatBytes(profile.ramAvailableBytes)})` : ''));
  }
  for (const d of profile.disks || []) {
    lines.push(`Disk ${d.path}: ${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)} kullanıldı, ${formatBytes(d.availableBytes)} boş`);
  }
  return lines.length ? lines : ['(sistem bilgisi alınamadı)'];
}

function healthLines(findings) {
  if (!findings?.length) return ['(bulgu yok ya da sağlık denetimi koşulamadı)'];
  return findings.map((f) => `[${f.level}] ${f.text}`);
}

function journalLines(journalText) {
  const text = String(journalText ?? '').trim();
  if (!text) return ['(günlük kaydı yok)'];
  return [text.length > JOURNAL_MAX_CHARS ? `…\n${text.slice(-JOURNAL_MAX_CHARS)}` : text];
}

export function buildErrorReport({version, profile, findings, journalText, generatedAt} = {}) {
  const lines = [
    'Güvenli Temizlik — teknik rapor',
    `Oluşturma: ${generatedAt ? new Date(generatedAt).toISOString() : '—'}`,
    `Sürüm (betik): ${version || '—'}`,
    '',
    '== Sistem ==',
    ...systemLines(profile),
    '',
    '== Sağlık denetimi (--dogrula) ==',
    ...healthLines(findings),
    '',
    '== Son işlem günlüğü ==',
    ...journalLines(journalText),
  ];
  return lines.join('\n') + '\n';
}
