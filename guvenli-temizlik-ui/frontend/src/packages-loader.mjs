// Paket taraması ana betiğin tek-çalışan-kilit politikasıyla uyumlu olmalı.
// Meşgulken gelen yenileme isteklerini birleştirir ve UI boşta kalınca bir
// kez çalıştırır; taramanın kendi busy durumu da burada tutulur.
export function createPackagesLoader({isBusy, setBusy, scan, onStart, onSuccess, onError}) {
  let loading = false;
  let queued = false;

  function start() {
    loading = true;
    setBusy(true);
    onStart();
    Promise.resolve()
      .then(scan)
      .then(onSuccess)
      .catch(onError)
      .finally(() => {
        loading = false;
        setBusy(false);
        // A request that arrived during the scan is now safe to run. An
        // unrelated operation may still own the busy flag; its later
        // idle() callback will drain the queue.
        drain();
      });
  }

  function drain() {
    if (!queued || loading || isBusy()) return;
    queued = false;
    start();
  }

  return {
    load() {
      if (loading || isBusy()) {
        queued = true;
        return false;
      }
      start();
      return true;
    },
    // Call after any non-package operation releases the shared busy state.
    idle: drain,
    get loading() { return loading; },
    get queued() { return queued; },
  };
}
