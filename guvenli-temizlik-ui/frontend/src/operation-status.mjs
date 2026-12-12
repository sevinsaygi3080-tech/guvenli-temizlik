const BUSY_ERROR_MARKERS = [
  'başka bir guvenli-temizlik süreci çalışıyor',
  'başka bir betik işlemi sürüyor',
];

export function isBusyError(error) {
  const message = String(error).toLocaleLowerCase('tr-TR');
  return BUSY_ERROR_MARKERS.some((marker) => message.includes(marker));
}

// Remembers the last user-triggered action so a lock-busy failure can be
// retried with one click. The remembered callback re-invokes the same UI
// entry point (including any confirmation dialogs), never the backend
// directly.
export function createBusyRetry() {
  let action = null;
  return {
    remember(fn) {
      action = typeof fn === 'function' ? fn : null;
    },
    clear() {
      action = null;
    },
    get pending() {
      return action !== null;
    },
    retry() {
      if (!action) return false;
      try {
        action();
        return true;
      } catch {
        return false;
      }
    },
  };
}
