// Boot failure surfacing: the startup loaders run in parallel and each
// renders its own placeholder on failure, but a placeholder hidden inside
// an inactive tab is easy to miss. Failures noted through the reporter are
// therefore summarised once boot settles: one status-pill line (visible on
// every tab) plus one log entry with the per-section error text. After the
// summary the reporter seals itself — later refresh-loads of the same
// sections keep their in-context placeholders and are not re-reported.

function errorText(err) {
  if (err == null) return '';
  return String(err.message ?? err);
}

export function createBootFailureReporter({showStatus, writeLog, t, plural, translateMessage}) {
  const failures = [];
  let sealed = false;
  return {
    note(nameKey, err) {
      if (!sealed) failures.push({nameKey, message: errorText(err)});
    },
    // One-shot: shows the summary on the status pill and appends the
    // details to the output log without opening the drawer. Returns the
    // summary, or null when nothing failed.
    report() {
      sealed = true;
      const drained = failures.splice(0, failures.length);
      if (drained.length === 0) return null;
      const lines = drained.map((f) => {
        const name = t(f.nameKey);
        return f.message ? `[HATA] ${name}: ${translateMessage(f.message)}` : `[HATA] ${name}`;
      });
      const summary = {
        count: drained.length,
        statusText: plural('boot.failed', drained.length),
        logText: lines.join('\n'),
      };
      showStatus(summary.statusText, 'error');
      writeLog?.(summary.logText, 'açılış', false);
      return summary;
    },
  };
}
