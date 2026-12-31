// Two-click arm guard for destructive buttons (package removal, trash
// emptying). The first click arms the button (armed label + .ready class)
// for a few seconds; a click while armed disarms and reports the
// confirmation so the caller can run the action. getButton is a callback
// because some guarded buttons are re-rendered (trash status card).
export function createArmGuard({
  getButton,
  idleLabel,
  armedLabel,
  delayMs = 4000,
  setTimeoutFn = setTimeout,
  clearTimeoutFn = clearTimeout,
} = {}) {
  let armed = false;
  let timer = null;

  function disarm() {
    armed = false;
    if (timer !== null) {
      clearTimeoutFn(timer);
      timer = null;
    }
    const btn = getButton?.();
    if (btn) {
      btn.textContent = idleLabel(btn);
      btn.classList.remove('ready');
    }
  }

  // Returns true when this click confirms. A confirming click disarms
  // first, so the idle label is restored before the action runs.
  function handleClick() {
    if (!armed) {
      armed = true;
      const btn = getButton?.();
      if (btn) {
        btn.textContent = armedLabel(btn);
        btn.classList.add('ready');
      }
      timer = setTimeoutFn(disarm, delayMs);
      return false;
    }
    disarm();
    return true;
  }

  return {handleClick, disarm, get armed() { return armed; }};
}
