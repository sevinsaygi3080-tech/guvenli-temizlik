// Screen-reader announcements for asynchronous UI results (Madde 8).
//
// Two visually hidden live regions are created lazily: a polite one for
// normal progress/completion and an assertive one for failures. The visible
// status pill is NOT a live region (it also contains the retry button, and
// interactive content inside a live region is unreliable); showStatus()
// routes its text here instead.
//
// Re-announcing the same text must work (e.g. two identical failures in a
// row), so each announcement clears the region first and writes the message
// on the next tick. Repeated announcements are the caller's decision;
// announce() itself never dedupes.

function makeRegion(doc, id, live) {
  const el = doc.createElement('div');
  el.id = id;
  el.className = 'sr-only';
  el.setAttribute('aria-live', live);
  el.setAttribute('role', live === 'assertive' ? 'alert' : 'status');
  doc.body.appendChild(el);
  return el;
}

export function createAnnouncer(doc, schedule) {
  const later = typeof schedule === 'function'
    ? schedule
    : (fn) => setTimeout(fn, 40);
  let politeEl = null;
  let assertiveEl = null;
  return {
    announce(message, assertive = false) {
      const text = String(message ?? '').trim();
      if (!text) return;
      if (assertive) {
        if (!assertiveEl) assertiveEl = makeRegion(doc, 'sr-assertive', 'assertive');
        assertiveEl.textContent = '';
        later(() => { assertiveEl.textContent = text; });
      } else {
        if (!politeEl) politeEl = makeRegion(doc, 'sr-polite', 'polite');
        politeEl.textContent = '';
        later(() => { politeEl.textContent = text; });
      }
    },
  };
}
