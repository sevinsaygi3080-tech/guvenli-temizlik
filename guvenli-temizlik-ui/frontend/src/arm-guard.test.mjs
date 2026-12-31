import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createArmGuard} from './arm-guard.mjs';

function fakeButton() {
  const classes = new Set();
  return {
    textContent: 'idle',
    dataset: {},
    classList: {
      add: (c) => classes.add(c),
      remove: (c) => classes.delete(c),
      contains: (c) => classes.has(c),
    },
  };
}

function fakeTimers() {
  const timers = [];
  return {
    timers,
    setTimeoutFn(fn, ms) {
      timers.push({fn, ms, cleared: false});
      return timers.length - 1;
    },
    clearTimeoutFn(id) {
      if (timers[id]) timers[id].cleared = true;
    },
  };
}

function makeGuard(btn, extra = {}) {
  const t = fakeTimers();
  const guard = createArmGuard({
    getButton: () => btn,
    idleLabel: () => 'idle',
    armedLabel: () => 'armed?',
    setTimeoutFn: t.setTimeoutFn,
    clearTimeoutFn: t.clearTimeoutFn,
    ...extra,
  });
  return {guard, timers: t.timers};
}

test('ilk tıklama kurar: etiket + ready sınıfı + zamanlayıcı', () => {
  const btn = fakeButton();
  const {guard, timers} = makeGuard(btn);
  assert.equal(guard.handleClick(), false);
  assert.equal(guard.armed, true);
  assert.equal(btn.textContent, 'armed?');
  assert.equal(btn.classList.contains('ready'), true);
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, 4000);
});

test('ikinci tıklama onaylar: önce eski etikete döner, zamanlayıcı temizlenir', () => {
  const btn = fakeButton();
  const {guard, timers} = makeGuard(btn);
  guard.handleClick();
  assert.equal(guard.handleClick(), true);
  assert.equal(guard.armed, false);
  assert.equal(btn.textContent, 'idle');
  assert.equal(btn.classList.contains('ready'), false);
  assert.equal(timers[0].cleared, true);
});

test('süre dolunca kendiliğinden söner; sonraki tıklama yeniden kurar', () => {
  const btn = fakeButton();
  const {guard, timers} = makeGuard(btn);
  guard.handleClick();
  timers[0].fn();
  assert.equal(guard.armed, false);
  assert.equal(btn.textContent, 'idle');
  assert.equal(guard.handleClick(), false);
  assert.equal(guard.armed, true);
});

test('özel gecikme zamanlayıcıya geçer; disarm() etiketi geri yükler', () => {
  const btn = fakeButton();
  const {guard, timers} = makeGuard(btn, {delayMs: 1234});
  guard.handleClick();
  assert.equal(timers[0].ms, 1234);
  guard.disarm();
  assert.equal(guard.armed, false);
  assert.equal(btn.textContent, 'idle');
});

test('buton yoksa (yeniden render arası) tıklama akışı çökmez', () => {
  const {guard} = makeGuard(null);
  assert.equal(guard.handleClick(), false);
  assert.equal(guard.handleClick(), true);
  guard.disarm();
});
