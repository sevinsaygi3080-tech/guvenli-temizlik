// Boot failure surfacing: the startup loaders run in parallel and each
// renders its own placeholder on failure, but a placeholder hidden inside
// an inactive tab is easy to miss. Failures noted through the reporter are
// therefore summarised once boot settles: one status-pill line (visible on
// every tab) plus one log entry with the per-section error text. After the
// summary the reporter seals itself — later refresh-loads of the same
// sections keep their in-context placeholders and are not re-reported.

export function errorText(err) {
  if (err == null) return '';
  return String(err.message ?? err);
}

export function createBootFailureCollector() {
  const failures = [];
  return {
    note(nameKey, err) {
      failures.push({nameKey, message: errorText(err)});
    },
    drain() {
      return failures.splice(0, failures.length);
    },
    get size() {
      return failures.length;
    },
  };
}

// Pure summary for a drained failure list. Returns null when nothing
// failed so callers can skip touching the status pill entirely.
export function summarizeBootFailures(failures, {t, plural, translateMessage = (s) => s} = {}) {
  if (!failures || failures.length === 0) return null;
  const lines = failures.map((f) => {
    const name = t(f.nameKey);
    return f.message ? `[HATA] ${name}: ${translateMessage(f.message)}` : `[HATA] ${name}`;
  });
  return {
    count: failures.length,
    statusText: plural('boot.failed', failures.length),
    logText: lines.join('\n'),
  };
}

export function createBootFailureReporter({collector, showStatus, writeLog, t, plural, translateMessage}) {
  let sealed = false;
  return {
    note(nameKey, err) {
      if (!sealed) collector.note(nameKey, err);
    },
    // One-shot: drains the collector, shows the summary on the status pill
    // and appends the details to the output log without opening the drawer.
    report() {
      sealed = true;
      const summary = summarizeBootFailures(collector.drain(), {t, plural, translateMessage});
      if (!summary) return null;
      showStatus(summary.statusText, 'error');
      writeLog?.(summary.logText, 'açılış', false);
      return summary;
    },
    get pending() {
      return collector.size;
    },
  };
}
