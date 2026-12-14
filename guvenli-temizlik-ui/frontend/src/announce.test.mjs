import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createAnnouncer} from './announce.mjs';

function fakeElement(tag) {
  return {
    tagName: tag.toUpperCase(),
    id: '',
    className: '',
    textContent: '',
    attrs: {},
    setAttribute(name, value) { this.attrs[name] = value; },
    getAttribute(name) { return this.attrs[name] ?? null; },
  };
}

function fakeDoc() {
  const appended = [];
  return {
    appended,
    body: {appendChild(el) { appended.push(el); }},
    createElement: (tag) => fakeElement(tag),
  };
}

// Synchronous scheduler: announcements land immediately in tests.
const sync = (fn) => fn();

test('regions are created lazily, one per politeness', () => {
  const doc = fakeDoc();
  const {announce} = createAnnouncer(doc, sync);
  assert.equal(doc.appended.length, 0);
  announce('Plan hazır');
  assert.equal(doc.appended.length, 1);
  announce('Yine de hazır');
  assert.equal(doc.appended.length, 1);
  announce('Hata oluştu', true);
  assert.equal(doc.appended.length, 2);
  const [polite, assertive] = doc.appended;
  assert.equal(polite.getAttribute('aria-live'), 'polite');
  assert.equal(polite.className, 'sr-only');
  assert.equal(assertive.getAttribute('aria-live'), 'assertive');
  assert.equal(assertive.getAttribute('role'), 'alert');
});

test('message lands in the matching region', () => {
  const doc = fakeDoc();
  const {announce} = createAnnouncer(doc, sync);
  announce('Envanter tamamlandı');
  announce('Plan oluşturulamadı', true);
  assert.equal(doc.appended[0].textContent, 'Envanter tamamlandı');
  assert.equal(doc.appended[1].textContent, 'Plan oluşturulamadı');
});

test('empty messages announce nothing and create no regions', () => {
  const doc = fakeDoc();
  const {announce} = createAnnouncer(doc, sync);
  announce('');
  announce('   ');
  announce(null);
  announce(undefined, true);
  assert.equal(doc.appended.length, 0);
});

test('same message can be announced twice (clear then set)', () => {
  const doc = fakeDoc();
  const seen = [];
  let queue = [];
  const {announce} = createAnnouncer(doc, (fn) => queue.push(fn));
  announce('Meşgul');
  assert.equal(doc.appended[0].textContent, '');
  queue.forEach((fn) => fn()); queue = [];
  seen.push(doc.appended[0].textContent);
  announce('Meşgul');
  assert.equal(doc.appended[0].textContent, '');
  queue.forEach((fn) => fn()); queue = [];
  seen.push(doc.appended[0].textContent);
  assert.deepEqual(seen, ['Meşgul', 'Meşgul']);
});
