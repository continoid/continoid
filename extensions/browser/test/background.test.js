'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../src/background.js'), 'utf8');

function background(storage = {}, now = 1000) {
  let badgeText = '';
  let alarmListener;
  let nextTimer = 0;
  const timers = new Map();
  const event = { addListener() {} };
  const context = vm.createContext({
    ContinoidLib: {},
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
      },
      storage: { local: {
        async get() { return { ...storage }; },
        async set(values) { Object.assign(storage, values); },
        async remove(key) { delete storage[key]; },
      } },
      alarms: {
        create() {},
        clear() {},
        onAlarm: { addListener(callback) { alarmListener = callback; } },
      },
      contextMenus: { onClicked: event },
      commands: { onCommand: event },
      runtime: { onMessage: event, onInstalled: event, onStartup: event },
    },
  });
  vm.runInContext(source, context);
  return {
    ready: vm.runInContext('cacheReady', context),
    badge: (ok) => vm.runInContext(`badge(${ok})`, context),
    alarm: () => alarmListener({ name: 'clear-badge' }),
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
