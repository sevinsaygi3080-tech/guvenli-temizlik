// Log search/filter for the output drawer. Pure helpers: the caller owns
// the canonical buffer (logBuffer in main.js); these functions decide which
// lines are visible and mark query hits in already-escaped HTML.
import {escapeHTML} from './scan-format.mjs';

// Turkish-aware lowercasing that preserves length (İ→i, I→ı before folding),
// so indices found in the folded string map back onto the original.
export function trLower(text) {
  return String(text ?? '')
    .replace(/İ/g, 'i')
    .replace(/I/g, 'ı')
    .toLowerCase();
}

// English folding for ASCII status tokens the script emits verbatim
// ([FAIL], ERROR): trLower would turn FAIL into "faıl" and hide it.
function enLower(text) {
  return String(text ?? '').replace(/İ/g, 'i').toLowerCase();
}

const ERROR_RE = /(hata|uyarı|başarısız|ölçülemedi|fail|error)/;

export function isErrorLine(line) {
  return ERROR_RE.test(trLower(line)) || ERROR_RE.test(enLower(line));
}

export function lineMatches(line, {query = '', errorsOnly = false} = {}) {
  if (errorsOnly && !isErrorLine(line)) return false;
  const qTr = trLower(query).trim();
  if (!qTr) return true;
  return trLower(line).includes(qTr) || enLower(line).includes(enLower(query).trim());
}

export function filterLogLines(text, opts = {}) {
  const all = String(text ?? '').split('\n');
  const lines = all.filter((line) => lineMatches(line, opts));
  return {lines, shown: lines.length, total: all.length};
}

// Wrap case-insensitive occurrences of query in <mark> inside text segments
// of already-escaped HTML; tags are passed through untouched.
export function highlightHTML(html, query) {
  const q = String(query ?? '').trim();
  if (!q) return html;
  const escQ = escapeHTML(q);
  const parts = String(html).split(/(<[^>]+>)/g);
  return parts.map((part, i) => {
    if (i % 2 === 1 || !part) return part;
    // Prefer Turkish folding; fall back to English so ASCII tokens ([FAIL])
    // still highlight. Both folds preserve length, so indices stay valid.
    let folded = null;
    let foldedQ = null;
    for (const fold of [trLower, enLower]) {
      const fq = fold(escQ);
      if (fq && fold(part).includes(fq)) {
        folded = fold(part);
        foldedQ = fq;
        break;
      }
    }
    if (folded === null) return part;
    let out = '';
    let pos = 0;
    let idx = folded.indexOf(foldedQ, pos);
    while (idx >= 0) {
      out += part.slice(pos, idx) + '<mark>' + part.slice(idx, idx + foldedQ.length) + '</mark>';
      pos = idx + foldedQ.length;
      idx = folded.indexOf(foldedQ, pos);
    }
    return out + part.slice(pos);
  }).join('');
}
