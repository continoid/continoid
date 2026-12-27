'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const Lib = require('../src/lib.js');

const source = fs.readFileSync(path.join(__dirname, '../src/background.js'), 'utf8');

function background(storage = {}, now = 1000, hooks = {}) {
  let badgeText = '';
  let alarmListener;
  let messageListener;
  let nextTimer = 0;
  const timers = new Map();
  const events = [];
  const event = { addListener() {} };
  const context = vm.createContext({
    ContinoidLib: Lib,
    Date: { now: () => now },
    setTimeout(callback, delay) {
      const id = ++nextTimer;
      timers.set(id, { callback, deadline: now + delay });
      return id;
    },
    clearTimeout: (id) => timers.delete(id),
    chrome: {
      action: {
        setBadgeBackgroundColor() {},
        setBadgeText({ text }) { badgeText = text; },
        openPopup() {
          events.push('openPopup');
          return hooks.openPopup ? hooks.openPopup() : Promise.resolve();
        },
      },
      storage: { local: {
        async get() { return { ...storage }; },
        set(values) {
          events.push('storage.set');
          if (hooks.storageSet) return hooks.storageSet(values, storage);
          Object.assign(storage, values);
          return Promise.resolve();
        },
        remove(key) {
          events.push('storage.remove');
          if (hooks.storageRemove) return hooks.storageRemove(key, storage);
          delete storage[key];
          return Promise.resolve();
        },
      } },
      alarms: {
        create() {},
        clear() {},
        onAlarm: { addListener(callback) { alarmListener = callback; } },
      },
      contextMenus: {
        onClicked: event,
        removeAll: async () => {},
        create(_item, cb) { if (cb) cb(); },
      },
      commands: { onCommand: event },
      runtime: {
        id: 'test-ext',
        sendNativeMessage: hooks.sendNativeMessage || (async () => ({ v: 1, ok: false, error: 'app_not_running' })),
        onMessage: { addListener(callback) { messageListener = callback; } },
        onInstalled: event,
        onStartup: event,
      },
    },
  });
  vm.runInContext(source, context);
  return {
    ready: vm.runInContext('cacheReady', context),
    badge: (ok) => vm.runInContext(`badge(${ok})`, context),
    openPopupFor: (url, title, isLink) => vm.runInContext(`openPopupFor(${JSON.stringify(url)}, ${JSON.stringify(title)}, ${JSON.stringify(isLink)})`, context),
    sendToChosen: (url, title, deviceId, isLink) => vm.runInContext(`sendToChosen(${JSON.stringify(url)}, ${JSON.stringify(title)}, ${JSON.stringify(deviceId)}, ${JSON.stringify(isLink)})`, context),
    setCachedDevices: (devices) => { context.__devices = devices; vm.runInContext('cachedDevices = __devices', context); },
    sendMessage(message) {
      return new Promise((resolve) => {
        const keepOpen = messageListener(message, { id: 'test-ext' }, resolve);
        if (!keepOpen) {
          // Synchronous reply already invoked.
        }
      });
    },
    alarm: () => alarmListener({ name: 'clear-badge' }),
    events,
    get text() { return badgeText; },
    advance(time) {
      now = time;
      for (const [id, timer] of timers) {
        if (timer.deadline <= now) {
          timers.delete(id);
          timer.callback();
        }
      }
    },
  };
}

test('a queued alarm cannot clear a newer badge before its own deadline', async () => {
  const storage = {};
  const worker = background(storage);
  await worker.ready;
  worker.badge(true);
  worker.advance(4999);
  worker.badge(false);
  await worker.alarm();
  assert.equal(worker.text, '!');
  assert.equal(storage.badgeClearAt, 8999);
  worker.advance(8998);
  assert.equal(worker.text, '!');
  worker.advance(8999);
  assert.equal(worker.text, '');
  assert.equal(storage.badgeClearAt, undefined);
});

test('on worker wake a queued alarm respects the persisted badge deadline', async () => {
  const storage = { badgeClearAt: 9000 };
  const worker = background(storage, 6000);
  // The alarm arrives as the background worker is hydrating its state.
  await worker.alarm();
  assert.equal(storage.badgeClearAt, 9000);
  worker.advance(9000);
  assert.equal(storage.badgeClearAt, undefined);
});

test('openPopupFor calls openPopup synchronously before storage.local settles', async () => {
  const storage = {};
  let resolveSet;
  let resolveRemove;
  const setPromise = new Promise((r) => { resolveSet = r; });
  const removePromise = new Promise((r) => { resolveRemove = r; });
  const worker = background(storage, 1000, {
    storageSet(values) {
      Object.assign(storage, values);
      return setPromise;
    },
    storageRemove(key) {
      delete storage[key];
      return removePromise;
    },
  });
  await worker.ready;
  const call = worker.openPopupFor('https://example.com/a', 'Link A', true);
  // openPopup must already have been called in the same synchronous turn while storage.set is still pending.
  assert.deepEqual(worker.events, ['storage.set', 'openPopup']);
  const firstTake = await worker.sendMessage({ type: 'take-pending-target' });
  assert.equal(firstTake.known, true);
  assert.deepEqual({ ...firstTake.pendingTarget }, { url: 'https://example.com/a', title: 'Link A', at: 1000 });
  resolveSet();
  await call;
  // A subsequent page click clears any stale target without awaiting storage.remove before openPopup.
  worker.events.length = 0;
  const pageCall = worker.openPopupFor('https://example.com/page', 'Page', false);
  assert.deepEqual(worker.events, ['openPopup']);
  const secondTake = await worker.sendMessage({ type: 'take-pending-target' });
  assert.deepEqual({ ...secondTake }, { pendingTarget: null, known: true });
  resolveRemove();
  await pageCall;
});

test('take-pending-target on cold wake reports unknown without deleting stored fallback', async () => {
  const storage = { pendingTarget: { url: 'https://example.com/cold', title: 'Cold', at: 1000 } };
  const worker = background(storage, 1000);
  const reply = await worker.sendMessage({ type: 'take-pending-target' });
  assert.deepEqual({ ...reply }, { pendingTarget: null, known: false });
  assert.deepEqual(storage.pendingTarget, { url: 'https://example.com/cold', title: 'Cold', at: 1000 });
});

test('sendToChosen opens popup synchronously when cachedDevices is ambiguous', async () => {
  const storage = {};
  const worker = background(storage, 2000, {
    storageSet() { return new Promise(() => {}); },
  });
  worker.setCachedDevices([
    { id: 'a', name: 'A', connected: true, links: true, calls: false },
    { id: 'b', name: 'B', connected: true, links: true, calls: false },
  ]);
  const p = worker.sendToChosen('https://example.com/link', 'My Link', '', true);
  assert.deepEqual(worker.events, ['storage.set', 'openPopup']);
  await p;
});
