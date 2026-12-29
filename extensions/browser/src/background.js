/*
 * Continoid browser extension, background (a service worker in Chrome and Edge, an event page in Firefox).
 * It owns every native message: the popup, the page and link menu items and the keyboard shortcut all come here.
 * Nothing is sent anywhere except to the Continoid app on this computer, through the native messaging host.
 */
'use strict';

if (typeof ContinoidLib === 'undefined' && typeof importScripts === 'function') {
  importScripts('lib.js');
}

const ext = globalThis.browser || globalThis.chrome;
const Lib = globalThis.ContinoidLib;
const t = (key, ...subs) => ext.i18n.getMessage(key, subs.map(String)) || key;
/** Context menu items name at most this many devices; the popup lists them all. */
const MENU_DEVICES = 8;
const BADGE_MS = 4000;
const BADGE_ALARM = 'clear-badge';

let cachedDevices = null;
let cachedLastDevice = '';
let pendingTarget = null;
let pendingTargetTimer = null;
const TARGET_TTL_MS = 30_000;

// A link can include credentials or message text. Never persist the popup handoff.
function clearPendingTarget(expected) {
  if (expected !== undefined && pendingTarget !== expected) return;
  if (pendingTargetTimer !== null) clearTimeout(pendingTargetTimer);
  pendingTargetTimer = null;
  pendingTarget = null;
}

async function hydrateCache() {
  try {
    const values = await ext.storage.local.get(['devices', 'lastDevice', 'badgeClearAt', 'pendingTarget']);
    // Discard unconsumed links written by older versions, including on a cold worker start.
    if ('pendingTarget' in values) await ext.storage.local.remove('pendingTarget').catch(() => {});
    if (cachedDevices === null && Array.isArray(values.devices)) cachedDevices = values.devices;
    if (cachedLastDevice === '' && typeof values.lastDevice === 'string') cachedLastDevice = values.lastDevice;
    if (!badgeUpdated && typeof values.badgeClearAt === 'number') {
      badgeClearAt = values.badgeClearAt;
      clearBadgeWhenDue();
    }
  } catch (e) {}
}

async function askHost(message) {
  try {
    const reply = await ext.runtime.sendNativeMessage(Lib.HOST, message);
    return reply || { v: 1, ok: false, error: 'failed' };
  } catch (error) {
    return { v: 1, ok: false, error: Lib.errorFromException(error) };
  }
}

async function stored(key, fallback) {
  const values = await ext.storage.local.get(key);
  return values[key] === undefined ? fallback : values[key];
}

/** Asks the app for the device list and rebuilds the menus. Returns { devices } or { error }. */
async function refreshDevices() {
  await cacheReady;
  const reply = await askHost(Lib.devicesRequest());
  const devices = Lib.readDevices(reply);
  if (devices === null) {
    const error = reply && reply.ok === false && typeof reply.error === 'string' ? reply.error : 'failed';
    // Keep existing per-device menus across transient host errors; clear only when uninstalled or uncached.
    if (error === 'not_installed' || !Array.isArray(cachedDevices)) {
      await rebuildMenus([]);
    }
    return { error };
  }
  cachedDevices = devices;
  await ext.storage.local.set({ devices });
  await rebuildMenus(devices);
  return { devices };
}

let menuWork = Promise.resolve();

/** One item per device for pages and one for links (offline devices say so), or one plain item when none is known. */
function rebuildMenus(devices) {
  menuWork = menuWork
    .then(async () => {
      await ext.contextMenus.removeAll();
      const listed = devices.slice(0, MENU_DEVICES);
      const create = (item) =>
        new Promise((resolve) => {
          ext.contextMenus.create(item, () => {
            void (ext.runtime.lastError);
            resolve();
          });
        });
      if (listed.length === 0) {
        await create({ id: 'page:', title: t('menuSendPage'), contexts: ['page'] });
        await create({ id: 'link:', title: t('menuSendLink'), contexts: ['link'] });
        return;
      }
      for (const device of listed) {
        const page = device.connected ? t('menuSendPageTo', device.name) : t('menuSendPageToOffline', device.name);
        const link = device.connected ? t('menuSendLinkTo', device.name) : t('menuSendLinkToOffline', device.name);
        await create({ id: 'page:' + device.id, title: page, contexts: ['page'] });
        await create({ id: 'link:' + device.id, title: link, contexts: ['link'] });
      }
    })
    .catch(() => {});
  return menuWork;
}

let badgeTimer = null;
let badgeUpdated = false;
let badgeClearAt = null;
const cacheReady = hydrateCache();

function clearBadgeWhenDue() {
  clearTimeout(badgeTimer);
  badgeTimer = null;
  if (badgeClearAt === null) return;
  const remaining = badgeClearAt - Date.now();
  if (remaining > 0) {
    badgeTimer = setTimeout(clearBadgeWhenDue, remaining);
    return;
  }
  badgeUpdated = true;
  badgeClearAt = null;
  ext.action.setBadgeText({ text: '' });
  ext.storage.local.remove('badgeClearAt').catch(() => {});
  if (ext.alarms && typeof ext.alarms.clear === 'function') {
    ext.alarms.clear(BADGE_ALARM);
  }
}

function badge(ok) {
  badgeUpdated = true;
  badgeClearAt = Date.now() + BADGE_MS;
  ext.action.setBadgeBackgroundColor({ color: ok ? '#006C49' : '#B3261E' });
  ext.action.setBadgeText({ text: ok ? '✓' : '!' });
  ext.storage.local.set({ badgeClearAt }).catch(() => {});
  clearBadgeWhenDue();
  // MV3 service workers may suspend before 4s; an alarm guarantees the badge clears on wake.
  // Use 1 minute to match CHROME_MIN (127) and FIREFOX_MIN (140.0) without clamping or warnings.
  if (ext.alarms && typeof ext.alarms.create === 'function') {
    ext.alarms.create(BADGE_ALARM, { delayInMinutes: 1 });
  }
}

if (ext.alarms && ext.alarms.onAlarm && typeof ext.alarms.onAlarm.addListener === 'function') {
  ext.alarms.onAlarm.addListener(async (alarm) => {
    if (alarm && alarm.name === BADGE_ALARM) {
      await cacheReady;
      clearBadgeWhenDue();
    }
  });
}

/** Sends one address to one device, remembers it in the recent list and shows the outcome on the toolbar button. */
async function send(device, url, title) {
  const request = Lib.sendRequest(device.id, url);
  const outcome = request ? Lib.describeSend(await askHost(request)) : Lib.describeSend({ v: 1, ok: false, error: 'bad_url' });
  if (request) {
    const recent = Lib.addRecent(await stored('recent', []), Lib.recentEntry(request.url, title, device, outcome, Date.now()));
    const values = { recent };
    if (outcome.ok) {
      values.lastDevice = device.id;
      cachedLastDevice = device.id;
    }
    await ext.storage.local.set(values);
  }
  badge(outcome.ok);
  return outcome;
}

async function openPopupFor(normalised, title, isLink) {
  clearPendingTarget();
  const target = isLink ? { url: normalised, title: String(title || '').slice(0, 80), at: Date.now() } : null;
  if (target) {
    pendingTarget = target;
    pendingTargetTimer = setTimeout(() => clearPendingTarget(target), TARGET_TTL_MS);
  }
  try {
    await ext.action.openPopup();
  } catch (error) {
    if (isLink) clearPendingTarget(target);
    throw error;
  }
}

/** A menu item or the shortcut without a device: the last device used, or the only one that can take it. */
async function sendToChosen(url, title, deviceId, isLink) {
  const normalised = Lib.normaliseUrl(url);
  const kind = Lib.kindOf(normalised || '');
  if (!kind) {
    badge(false);
    return;
  }
  // Never await storage.local before openPopup(), so Firefox keeps the active user-input handler context.
  if (deviceId === '' && Array.isArray(cachedDevices) && cachedDevices.length > 0 && !Lib.pickDevice(cachedDevices, cachedLastDevice, kind)) {
    try {
      await openPopupFor(normalised, title, isLink);
      refreshDevices().catch(() => {});
      return;
    } catch (e) {
      // Fall through to refreshing devices and picking/reporting below.
    }
  }
  const fresh = await refreshDevices();
  const devices = fresh.devices || [];
  let device = deviceId ? devices.find((d) => d.id === deviceId) : null;
  if (deviceId && (!device || !Lib.canSend(device, kind))) {
    badge(false);
    return;
  }
  if (!device && deviceId === '') device = Lib.pickDevice(devices, await stored('lastDevice', ''), kind);
  if (!device) {
    // Several devices could take it: let the person choose in the popup where the browser allows opening it.
    try {
      await openPopupFor(normalised, title, isLink);
    } catch (e) {
      badge(false);
    }
    return;
  }
  await send(device, normalised, title);
}

ext.contextMenus.onClicked.addListener((info, tab) => {
  const id = String(info.menuItemId || '');
  const split = id.indexOf(':');
  if (split < 0) return;
  const deviceId = id.slice(split + 1);
  const isLink = id.startsWith('link:');
  const url = isLink ? info.linkUrl : info.pageUrl || (tab && tab.url);
  // info.linkText is Firefox-only; Chrome and Edge leave it undefined so recent sends show the host instead.
  const title = isLink ? info.linkText || '' : (tab && tab.title) || '';
  sendToChosen(url || '', title, deviceId, isLink).catch(() => badge(false));
});

ext.commands.onCommand.addListener(async (command, tab) => {
  if (command !== 'send-page') return;
  let target = tab;
  if (!target || !target.url) {
    const tabs = await ext.tabs.query({ active: true, currentWindow: true });
    target = tabs[0];
  }
  sendToChosen((target && target.url) || '', (target && target.title) || '', '', false).catch(() => badge(false));
});

ext.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.id !== ext.runtime.id || !message || typeof message.type !== 'string') return false;
  if (message.type === 'devices') {
    refreshDevices().then(reply, () => reply({ error: 'failed' }));
    return true;
  }
  if (message.type === 'send' && message.device && typeof message.device.id === 'string' && typeof message.url === 'string') {
    const device = { id: message.device.id, name: String(message.device.name || '').slice(0, 64) };
    send(device, message.url, String(message.title || '')).then(reply, () => reply(Lib.describeSend({ v: 1, ok: false, error: 'failed' })));
    return true;
  }
  if (message.type === 'take-pending-target') {
    const target = pendingTarget;
    clearPendingTarget();
    const age = target ? Date.now() - target.at : -1;
    reply({ pendingTarget: age >= 0 && age < TARGET_TTL_MS ? target : null });
    return false;
  }
  if (message.type === 'clear-recent') {
    clearPendingTarget();
    Promise.all([ext.storage.local.remove('recent'), ext.storage.local.remove('pendingTarget')]).then(() => reply({ ok: true }), () => reply({ ok: false }));
    return true;
  }
  return false;
});

ext.runtime.onInstalled.addListener(() => {
  refreshDevices().catch(() => {});
});
ext.runtime.onStartup.addListener(() => {
  refreshDevices().catch(() => {});
});
