const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const source = fs.readFileSync(path.join(__dirname, '../NotificationService.qml'), 'utf8');
const popupSource = fs.readFileSync(path.join(__dirname, '../NotificationPopup.qml'), 'utf8');
const defaultsSource = fs.readFileSync(path.join(__dirname, '../NotificationDefaults.js'), 'utf8');
const NotificationDefaults = vm.runInNewContext(defaultsSource.replace(/^\.pragma library\s*/, '') + '\n;({ applications })');

function serviceForTest(settings = { historyJson: '[]', githubSeenJson: '[]', doNotDisturb: false }, callLater = callback => callback()) {
  const service = {
    temporaryMutes: [],
    muteExpiry: { stop() { this.running = false; }, start() { this.running = true; } },
    history: [],
    unreadIds: new Set(),
    popup: [],
    live: {},
    nativeIds: {},
    historyIdPrefix: 'test-run',
    historyIdSequence: 0,
    githubSeenIds: {},
    pendingPopupRecords: [],
    _pendingBluetoothBatteries: {},
    _bluetoothBatteryRetry: { start() {}, stop() {} },
    liveDeadlines: {},
    liveRevision: 0,
    historyLimit: 100,
    activationPendingId: null,
    clearedHistory: [],
    clearUndoTimer: { restart() { this.running = true; }, stop() { this.running = false; } },
    tagMap: new Map(), liveTags: new Map(),
    hovered: {},
    popupLimit: 5,
    popupDurationSeconds: 20,
    popupGroupWindow: 30,
    notificationGroupWindow: 5 * 60,
    historyGroups: [],
    historyGroupSequence: 0,
    applications: [],
    saveHistory: () => {},
    pruneHistory: () => {},
    refreshDndSchedule: () => {},
    notificationSound: { running: false },
    soundChannel: { request: () => false }, soundSerial: 0,
  };
  const removed = [];
  service.popupRecordRemoved = id => removed.push(id);
  service.historyRecordDismissed = () => {};
  service.playNotificationSound = () => {};
  for (const name of ['startSound', 'stopNotificationSound']) {
    service[name] = vm.runInNewContext(`(${source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0]})`, { service });
  }
  service.osdTimer = { restart() {}, stop() {} };
  const Bluetooth = { devices: { values: [] } };
  Object.defineProperty(service, "bluetoothDevices", { get: () => Bluetooth.devices.values });
  const context = vm.createContext({ service, Date, settings, NotificationDefaults, Bluetooth,
    historyGroupTimer: { start() {} }, popupUpdateTimer: { start() {} },
    Qt: { callLater }, NotificationUrgency: { Critical: 2, Low: 0 },
  });
  for (const name of ['isDndSuppressed', 'suppressDndRecords', 'applyDoNotDisturb', 'migrateApplicationDefaults', 'loadApplications', 'trackApplication', 'setApplicationPreference', 'appKey', 'groupHistory', 'groupPopup', 'computeExpiry', 'effectiveUrgency', 'isTeamsNotification', 'isTeamsUrgent', 'syncPopup', 'dismissRecords', 'dismissRecord', 'dismissTag', 'expireDue', 'releaseLive', 'restoreHistory', 'sanitizeRecord', 'isLiveOnlySource', 'isEphemeralSource', 'activateRecord', 'launchActivation', 'finishActivation', 'restoredId', 'newHistoryId', 'loadInitial', 'handleNotification', 'buildRecord', 'bluetoothConnectedBody', 'buildActions', 'isBrowserIcon', 'displayBody', 'isSystemOsd', 'addHistory', 'isGithubReview', 'setHovered', 'setRecordsHovered', 'isGithubReviewSeen']) {
    const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
    assert.ok(match, `Missing QML function ${name}`);
    const functionSource = name === 'bluetoothConnectedBody' ? match[0].replace('): string', ')') : match[0];
    service[name] = vm.runInContext(`(${functionSource})`, context);
  }
  for (const name of ['updateMutes', 'muteApplication', 'markRead', 'clearHistoryWithUndo', 'undoClearHistory', 'scheduleExpiry', 'replaceOsd', 'showOsd', 'applicationEntry', 'replacementTag']) {
    const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
    service[name] = vm.runInContext(`(${match[0]})`, context);
  }
  const retry = source.match(/  function refreshBluetoothNotificationBatteries\([^]*?\n  \}/);
  service.refreshBluetoothNotificationBatteries = vm.runInContext(`(${retry[0]})`, context);
  return { service, removed, settings, Bluetooth };
}

test('NOTIFICATIONS-03: silence only the chosen sender, retain history and never replay on expiry', t => {
  let now = new Date(2026, 10, 10, 10).getTime();
  t.mock.method(Date, 'now', () => now);
  const { service, settings } = serviceForTest();
  const sounds = [];
  service.playNotificationSound = record => sounds.push(record.appName);
  const first = nativeNotification(1, { appName: 'A', expireTimeout: 0 });
  service.handleNotification(first);
  service.syncPopup();
  const preferences = settings.applicationsJson;
  service.muteApplication('a', 30);
  assert.equal(settings.applicationsJson, preferences);
  assert.equal(service.muteExpiry.interval, 1800000);
  assert.equal(service.popup.length, 0);
  assert.equal(service.pendingPopupRecords.length, 0);
  service.handleNotification(first);
  service.handleNotification(nativeNotification(2, { appName: 'A', expireTimeout: 0 }));
  service.handleNotification(nativeNotification(3, { appName: 'B' }));
  assert.equal(service.history.length, 3);
  assert.equal(service.unreadIds.size, 3);
  assert.deepEqual(sounds, ['A', 'B']);
  const restored = serviceForTest().service;
  restored.updateMutes(JSON.parse(settings.temporaryMutesJson));
  assert.equal(restored.temporaryMutes[0].until, now + 1800000);
  now += 1800000;
  restored.updateMutes(restored.temporaryMutes);
  assert.equal(restored.muteExpiry.running, false);
  service.handleNotification(nativeNotification(4, { appName: 'A' }));
  service.updateMutes(service.temporaryMutes);
  service.syncPopup();
  assert.deepEqual(sounds, ['A', 'B', 'A']);
  assert.equal(service.popup.length, 1);
  assert.equal(service.popup[0].id, service.nativeIds[4]);
  assert.equal(first.dismissals, 0);
});

test('NOTIFICATIONS-03: changing duration and unmuting after Clear leave DND and permanent policy intact', () => {
  const { service } = serviceForTest();
  service.handleNotification(nativeNotification(1));
  service.doNotDisturb = true;
  service.muteApplication('test app', 15);
  service.muteApplication('test app', -1);
  assert.equal(service.temporaryMutes.length, 1);
  assert.equal(new Date(service.temporaryMutes[0].until).getHours(), 0);
  service.clearHistoryWithUndo(service.history.slice());
  service.muteApplication('test app', 0);
  assert.equal(service.temporaryMutes.length, 0);
  assert.ok(service.doNotDisturb);
  assert.ok(service.applications[0].enabled && service.applications[0].sound);
});

test('unread state tracks new deliveries and replacements independently of restored history', () => {
  const { service } = serviceForTest();
  service.history = [{ id: 'restored' }];
  service.historyLimit = 2;
  service.addHistory({ id: 'a' });
  assert.deepEqual([...service.unreadIds], ['a']);
  service.markRead('a');
  assert.equal(service.unreadIds.size, 0);
  service.addHistory({ id: 'a' });
  assert.ok(service.unreadIds.has('a'));
  service.addHistory({ id: 'b' });
  service.addHistory({ id: 'c' });
  assert.deepEqual([...service.unreadIds], ['c', 'b']);
  service.markRead('b');
  assert.deepEqual([...service.unreadIds], ['c']);
  assert.deepEqual(service.githubSeenIds, {});
});

test('expiry sleeps without eligible deadlines and tracks replacements and hover', () => {
  const { service } = serviceForTest();
  const timer = service.expiryTimer = {
    start() { this.running = true; }, stop() { this.running = false; },
  };
  const now = Date.now();
  service.liveDeadlines = { sticky: 0, reading: now - 1, later: now + 30000 };
  service.hovered.reading = true;
  service.scheduleExpiry();
  assert.ok(timer.running && timer.interval > 29000 && timer.interval <= 30000);
  service.liveDeadlines.later = 0;
  service.scheduleExpiry();
  assert.equal(timer.running, false);
  service.hovered.reading = false;
  service.scheduleExpiry();
  assert.equal(timer.interval, 1);
  assert.equal(timer.running, true);
});

test('clear undo restores sanitized history without native actions, popups or later arrivals being lost', () => {
  const { service } = serviceForTest();
  const old = { id: 'old', appName: 'Chat', time: 1, urgency: 'normal', nativeId: 7,
    image: 'image://qsimage/gone', actions: [{ sourceIndex: 0, text: 'Reply' }] };
  const newer = { id: 'new', appName: 'Other', time: 2, urgency: 'normal', actions: [] };
  service.history = [old];
  const snapshot = service.history.slice();
  service.history.unshift(newer);
  let dismissed = 0;
  service.live.old = { dismiss() { dismissed++; } };
  service.clearHistoryWithUndo(snapshot);
  assert.equal(dismissed, 1);
  assert.deepEqual(Array.from(service.history, record => record.id), ['new']);
  assert.equal(service.clearUndoTimer.running, true);
  service.syncPopup = () => assert.fail('Undo must not replay popups');
  service.undoClearHistory();
  assert.deepEqual(Array.from(service.history, record => record.id), ['new', 'old']);
  const restored = service.history[1];
  assert.equal(restored.nativeId, undefined);
  assert.equal(restored.image, '');
  assert.equal(restored.actions.length, 0);
  assert.equal(service.live.old, undefined);
  assert.equal(service.clearUndoTimer.running, false);
  service.undoClearHistory();
  assert.equal(service.history.length, 2);
});

test('repeated clears replace the undo snapshot and restoration respects identities and history limit', () => {
  const { service } = serviceForTest();
  const record = (id, time) => ({ id, time, appName: 'App', urgency: 'normal', actions: [] });
  service.history = [record('first', 1)];
  service.clearHistoryWithUndo(service.history.slice());
  service.history = [record('second', 2)];
  service.clearHistoryWithUndo(service.history.slice());
  service.history = [record('latest', 3)];
  service.historyLimit = 2;
  service.undoClearHistory();
  assert.deepEqual(Array.from(service.history, record => record.id), ['latest', 'second']);
  service.clearedHistory = [record('latest', 0), record('older', 0)];
  service.undoClearHistory();
  assert.deepEqual(Array.from(service.history, record => record.id), ['latest', 'second']);
  assert.equal(service.history[0].time, 3);
});

test('Bluetooth connected notifications include the matching device battery level', () => {
  const { service, Bluetooth } = serviceForTest();
  Bluetooth.devices.values = [
    { name: 'Headphones', connected: true, batteryAvailable: true, battery: 0.73 },
    { name: 'Mouse', connected: true, batteryAvailable: true, battery: 0.42 },
  ];
  assert.equal(service.bluetoothConnectedBody({
    summary: 'Bluetooth device connected', body: 'Headphones connected',
  }), 'Headphones connected\nBattery: 73%');
  assert.equal(service.bluetoothConnectedBody({
    summary: 'Bluetooth device connected', body: 'Unknown device connected',
  }), 'Unknown device connected');
  assert.equal(service.bluetoothConnectedBody({
    summary: 'Device connected', body: 'Headphones connected',
  }), 'Headphones connected');
});

test('Bluetooth connected notification only uses a sole battery device when its name is omitted', () => {
  const { service, Bluetooth } = serviceForTest();
  Bluetooth.devices.values = [
    { name: 'Headphones', connected: true, batteryAvailable: true, battery: 0.73 },
  ];
  assert.equal(service.bluetoothConnectedBody({ summary: 'Bluetooth device connected', body: '' }), 'Battery: 73%');
  Bluetooth.devices.values.push({ name: 'Mouse', connected: true, batteryAvailable: true, battery: 0.42 });
  assert.equal(service.bluetoothConnectedBody({ summary: 'Bluetooth device connected', body: '' }), '');
  Bluetooth.devices.values[0].batteryAvailable = false;
  assert.equal(service.bluetoothConnectedBody({ summary: 'Bluetooth device connected', body: '' }), '');
});

test('a delayed headphone battery updates the existing notification without replaying it', () => {
  const { service, Bluetooth } = serviceForTest();
  const headphones = { name: 'WH-1000XM5', connected: true, batteryAvailable: false, battery: 0 };
  Bluetooth.devices.values = [headphones,
    { name: 'Mouse', connected: true, batteryAvailable: true, battery: 0.5 }];
  const notification = { summary: 'Bluetooth device connected', body: 'Audio device: WH-1000XM5', actions: [] };
  const entry = service.buildRecord(notification, '', -1, 'headphones');
  assert.equal(entry.body, notification.body);
  service.history = [entry];
  service.pendingPopupRecords = [entry];
  let updates = 0;
  let stops = 0;
  service.syncPopup = () => updates++;
  service._bluetoothBatteryRetry.stop = () => stops++;
  service.refreshBluetoothNotificationBatteries();
  assert.equal(updates, 0);
  headphones.batteryAvailable = true;
  headphones.battery = 1;
  service.refreshBluetoothNotificationBatteries();
  assert.equal(service.history[0].body, 'Audio device: WH-1000XM5\nBattery: 100%');
  assert.equal(service.pendingPopupRecords[0].body, service.history[0].body);
  assert.equal(service.history[0].id, entry.id);
  assert.equal(service.history[0].expiresAt, entry.expiresAt);
  assert.equal(updates, 1);
  assert.equal(stops, 1);
});

test('battery retries expire without using another device or resurrecting removed history', () => {
  const { service } = serviceForTest();
  service._pendingBluetoothBatteries = {
    missing: { body: '', deadline: Date.now() + 15000 },
    expired: { body: '', deadline: 0 },
  };
  service.history = [{ id: 'expired', body: '' }];
  service.refreshBluetoothNotificationBatteries();
  assert.equal(Object.keys(service._pendingBluetoothBatteries).length, 0);
  assert.equal(service.history[0].body, '');
});

function record(id, appName = 'A', urgency = 'normal') {
  return { id, appName, urgency, time: id, expiresAt: Date.now() + 5000 };
}

test('sound mute preserves popups and history, independently of DND and sender hints', () => {
  for (const muted of [false, true]) {
    for (const dnd of [false, true]) {
      for (const suppressSound of [false, true]) {
        const { service } = serviceForTest();
        const settings = {};
        let popupUpdates = 0;
        let soundStarts = 0;
        const popupUpdateTimer = { start: () => popupUpdates++ };
        service.notificationSound = { running: false };
        service.notificationSoundTimer = { running: false, start: () => soundStarts++ };
        service.pendingPopupRecords = [];
        service.doNotDisturb = dnd;
        service.buildRecord = (n, tag, value, id) => ({ ...record(id), popupSuppressed: service.doNotDisturb });
        service.isSystemOsd = () => false;
        service.addHistory = item => service.history.unshift(item);
        const context = vm.createContext({ service, settings, popupUpdateTimer });
        for (const name of ['setNotificationSoundsMuted', 'playNotificationSound', 'handleNotification']) {
          service[name] = vm.runInContext(`(${source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0]})`, context);
        }

        service.setNotificationSoundsMuted(muted);
        service.handleNotification({ id: 1, hints: { 'suppress-sound': suppressSound }, closed: { connect: () => {} } });

        assert.equal(settings.notificationSoundsMuted, muted);
        assert.equal(service.doNotDisturb, dnd);
        assert.equal(service.history.length, 1);
        assert.equal(popupUpdates, dnd ? 0 : 1);
        assert.equal(soundStarts, muted || dnd || suppressSound ? 0 : 1);
        service.syncPopup();
        assert.equal(service.popup.length, dnd ? 0 : 1);
      }
    }
  }
});

test('low and critical battery notifications bypass DND regardless of critical-notification preference', () => {
  const { service } = serviceForTest();
  service.doNotDisturb = true;
  service.allowCriticalDuringDnd = false;

  assert.equal(service.isDndSuppressed({ tag: 'battery-low', urgency: 'normal' }), false);
  assert.equal(service.isDndSuppressed({ tag: 'battery-critical', urgency: 'critical' }), false);
  assert.equal(service.isDndSuppressed({ tag: 'another-alert', urgency: 'normal' }), true);
});

test('sound mute is restored from settings and survives DND changes', () => {
  const { service } = serviceForTest();
  const settings = { historyJson: '[]', githubSeenJson: '[]', doNotDisturb: false, notificationSoundsMuted: true };
  service.githubSeenIds = {};
  service.saveHistory = () => {};
  const context = vm.createContext({ service, settings });
  for (const name of ['loadInitial', 'setDoNotDisturb']) {
    service[name] = vm.runInContext(`(${source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0]})`, context);
  }
  service.loadInitial();
  assert.equal(service.notificationSoundsMuted, true);
  service.setDoNotDisturb(true);
  service.setDoNotDisturb(false);
  assert.equal(service.notificationSoundsMuted, true);
  assert.equal(settings.notificationSoundsMuted, true);
});

test('application registry survives history removal and restores validated independent preferences', () => {
  const { service, settings } = serviceForTest();
  service.trackApplication(record(1, ' Chat '));
  service.trackApplication(record(2, 'CHAT'));
  service.trackApplication(record(3, '__proto__'));
  assert.equal(service.applications.length, 2);
  service.setApplicationPreference('chat', 'sound', false);
  service.setApplicationPreference('chat', 'enabled', false);
  service.history = [];
  service.applications = [];
  service.loadApplications();
  assert.equal(service.applications.length, 2);
  assert.equal(service.trackApplication(record(4, 'Chat')).enabled, false);
  service.setApplicationPreference('chat', 'enabled', true);
  assert.equal(service.applications[0].sound, false);
  const saved = JSON.parse(settings.applicationsJson);
  settings.applicationsJson = JSON.stringify([null, {}, ...saved, saved[0], { appName: 'New', enabled: 'false' }]);
  service.loadApplications();
  assert.equal(service.applications.length, 3);
  assert.equal(service.applications[2].enabled, true);
});

test('restored senders follow saved policy and defaults in first-seen order', () => {
  const { service, settings } = serviceForTest();
  settings.applicationsJson = JSON.stringify([{ appName: 'Mail', enabled: false }]);
  settings.historyJson = JSON.stringify(['CHAT', 'Other', 'Chat', 'USB connections', 'mail']
    .map((name, i) => record(5 - i, name)));
  service.loadInitial();
  const apps = JSON.parse(settings.applicationsJson);
  assert.deepEqual(apps.map(app => app.appName),
    ['Mail', 'Bluetooth connections', 'USB connections', 'Power connection', 'Chat', 'Other']);
  assert.equal(apps[0].enabled, false);
  assert.equal(apps[2].sound, false);
  assert.equal(apps[4].sound, true);
});

test('connection sound defaults migrate once and preserve saved choices across reloads', () => {
  const { service, settings } = serviceForTest();
  service.migrateApplicationDefaults();
  assert.equal(service.applications.length, 3);
  for (const entry of service.applications) {
    assert.equal(entry.enabled, true);
    assert.equal(entry.sound, false);
  }
  assert.equal(service.trackApplication({ appName: 'System' }).sound, true);
  service.setApplicationPreference('usb connections', 'sound', true);
  service.setApplicationPreference('bluetooth connections', 'enabled', false);
  const saved = settings.applicationsJson;
  service.loadApplications();
  service.migrateApplicationDefaults();
  assert.equal(settings.applicationsJson, saved);
  assert.equal(service.trackApplication({ appName: 'USB connections' }).sound, true);
  assert.equal(service.trackApplication({ appName: 'Bluetooth connections' }).enabled, false);
});

test('sound selection decodes local file URLs, preserves literal filenames and resets to ICQ', () => {
  const settings = { soundFilePath: '' };
  const service = { soundPreview: { running: false }, soundChannel: { request: () => false }, soundSerial: 0 };
  const context = vm.createContext({ service, settings });
  for (const name of ['setNotificationSoundFile', 'stopSoundPreview', 'previewNotificationSound', 'startSound']) {
    service[name] = vm.runInContext(`(${source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0]})`, context);
  }
  const file = '/home/test/My sounds/chime #1 $(hello).mp3';
  assert.equal(service.setNotificationSoundFile('file:///home/test/My%20sounds/chime%20%231%20%24(hello).mp3'), true);
  assert.equal(settings.soundFilePath, file);
  service.notificationSoundPath = settings.soundFilePath;
  service.notificationSoundsMuted = true;
  service.doNotDisturb = true;
  service.previewNotificationSound();
  assert.equal(service.soundPreview.running, true);
  assert.deepEqual(Array.from(service.soundPreview.command), ['play', '-q', file, 'trim', '0', '10', 'vol', '0.5']);
  for (const invalid of ['https://example.com/chime.mp3', 'file://remote/chime.mp3', 'file:///bad%ZZ', 'file:///bad%00.mp3', 'file:///directory/']) {
    assert.equal(service.setNotificationSoundFile(invalid), false);
    assert.equal(settings.soundFilePath, file);
    assert.ok(service.soundSelectionError);
  }
  assert.equal(service.setNotificationSoundFile('file://localhost/home/test/chime.wav'), true);
  assert.equal(settings.soundFilePath, '/home/test/chime.wav');
  assert.equal(service.soundPreview.running, false);
  assert.equal(service.soundPreviewCancelled, true);
  assert.equal(service.setNotificationSoundFile(''), true);
  assert.equal(settings.soundFilePath, '');
  assert.equal(service.soundSelectionError, '');
});

test('disabling an app removes its active popups without deleting history or replaying on enable', () => {
  const { service } = serviceForTest();
  service.history = [record(1, 'Chat'), record(2, 'Other')];
  service.live = { 1: {}, 2: {} };
  service.pendingPopupRecords = service.history.slice();
  service.trackApplication(service.history[0]);
  service.syncPopup();
  service.setApplicationPreference('chat', 'enabled', false);
  assert.equal(service.history.length, 2);
  assert.deepEqual(Array.from(service.popup, entry => entry.id), [2]);
  assert.deepEqual(Array.from(service.pendingPopupRecords, entry => entry.id), [2]);
  service.setApplicationPreference('chat', 'enabled', true);
  service.syncPopup();
  assert.deepEqual(Array.from(service.popup, entry => entry.id), [2]);
});

test('per-app policy blocks delivery and sound while system OSDs bypass application settings', () => {
  for (const enabled of [false, true]) {
    for (const sound of [false, true]) {
      for (const osd of [false, true]) {
        const { service } = serviceForTest();
        let dismissed = 0;
        let sounds = 0;
        let updates = 0;
        service.trackApplication(record(1));
        service.setApplicationPreference('a', 'enabled', enabled);
        service.setApplicationPreference('a', 'sound', sound);
        service.buildRecord = (n, tag, value, id) => record(id);
        service.isSystemOsd = () => osd;
        service.osdTimer = { restart() {} };
        service.addHistory = item => service.history.push(item);
        service.playNotificationSound = () => sounds++;
        const context = vm.createContext({ service, popupUpdateTimer: { start: () => updates++ } });
        const handle = vm.runInContext(`(${source.match(/  function handleNotification\([^]*?\n  \}/)[0]})`, context);
        handle({ id: 1, closed: { connect() {} }, dismiss: () => dismissed++ });
        assert.equal(dismissed, !osd && !enabled ? 1 : 0);
        assert.equal(service.history.length, !osd && enabled ? 1 : 0);
        assert.equal(sounds, !osd && enabled && sound ? 1 : 0);
        assert.equal(updates, !osd && enabled ? 1 : 0);
        if (!osd && !enabled) {
          assert.equal(Object.keys(service.live).length, 0);
          assert.equal(Object.keys(service.liveDeadlines).length, 0);
          assert.equal(service.nativeIds[1], undefined);
        }
      }
    }
  }
});

function nativeNotification(id, overrides = {}) {
  const callbacks = [];
  return {
    id, appName: 'Test app', summary: 'A message', body: '', appIcon: '', hints: {},
    urgency: 1, expireTimeout: 20000, actions: [],
    closed: { connect: callback => callbacks.push(callback) },
    dismissals: 0, expirations: 0,
    dismiss() { this.dismissals++; for (const callback of callbacks) callback(); },
    expire() { this.expirations++; for (const callback of callbacks) callback(); },
    ...overrides,
  };
}

test('native replacement signals coalesce into one complete update and ignore closed objects', () => {
  const pending = new Set();
  const { service } = serviceForTest(undefined, callback => pending.add(callback));
  const signal = () => {
    const callbacks = [];
    return { connect(callback) { callbacks.push(callback); }, emit() { callbacks.forEach(callback => callback()); }, callbacks };
  };
  const notification = nativeNotification(1, {
    summaryChanged: signal(), bodyChanged: signal(), hintsChanged: signal(),
  });
  service.handleNotification(notification);
  const id = service.history[0].id;
  service.pendingPopupRecords = [];
  notification.summary = 'Updated summary';
  notification.summaryChanged.emit();
  notification.body = 'Updated body';
  notification.bodyChanged.emit();
  notification.hints = { value: 80 };
  notification.hintsChanged.emit();
  assert.equal(pending.size, 1);
  assert.equal(service.history[0].summary, 'A message');
  const flush = () => { const callbacks = [...pending]; pending.clear(); callbacks.forEach(callback => callback()); };
  flush();
  assert.equal(service.history.length, 1);
  assert.equal(service.history[0].id, id);
  assert.equal(service.history[0].summary, 'Updated summary');
  assert.equal(service.history[0].body, 'Updated body');
  assert.equal(service.history[0].value, 80);
  assert.equal(service.pendingPopupRecords.length, 1);
  assert.equal(notification.summaryChanged.callbacks.length, 1);
  notification.summaryChanged.emit();
  service.dismissRecord(id);
  flush();
  assert.equal(service.history.length, 0);
  assert.equal(service.live[id], undefined);
});

test('legacy history and GitHub seen IDs migrate idempotently, including a partially migrated save', () => {
  const settings = {
    historyJson: JSON.stringify([{ ...record(7), githubReviewUrl: 'https://github.com/org/repo/pull/1' }]),
    githubSeenJson: '["7"]', doNotDisturb: false,
  };
  const first = serviceForTest(settings).service;
  first.loadInitial();
  assert.equal(first.history[0].id, 'history:legacy:7');
  assert.equal(first.isGithubReviewSeen(first.history[0]), true);
  assert.deepEqual(JSON.parse(settings.githubSeenJson), ['history:legacy:7']);
  assert.equal(Object.keys(first.nativeIds).length, 0);
  const savedHistory = settings.historyJson;
  // Simulate interruption between the two settings writes.
  settings.githubSeenJson = '["7"]';
  const second = serviceForTest(settings).service;
  second.loadInitial();
  assert.equal(settings.historyJson, savedHistory);
  assert.equal(second.isGithubReviewSeen(second.history[0]), true);
  assert.equal(second.history[0].id, first.history[0].id);
});

test('a restarted server can reuse a native ID without replacing, activating or dismissing saved history', () => {
  const first = serviceForTest().service;
  first.handleNotification(nativeNotification(1));
  const savedId = first.history[0].id;
  const saved = first.sanitizeRecord(first.history[0]);
  assert.equal(saved.nativeId, undefined);
  const settings = { historyJson: JSON.stringify([saved]), githubSeenJson: JSON.stringify([savedId]), doNotDisturb: false };
  const second = serviceForTest(settings).service;
  // Deliberately reuse even the generator prefix: collision checking must work.
  second.loadInitial();
  let activated = 0;
  const incoming = nativeNotification(1, { actions: [{ identifier: 'default', text: 'Open', invoke() { activated++; } }] });
  second.handleNotification(incoming);
  const newId = second.history[0].id;
  assert.notEqual(newId, savedId);
  assert.equal(second.history.length, 2);
  assert.equal(second.history[1].id, savedId);
  assert.equal(second.live[savedId], undefined);
  assert.equal(second.live[newId], incoming);
  assert.equal(second.githubSeenIds[newId], undefined);
  second.focusRecord = () => false;
  assert.equal(second.activateRecord(savedId), false);
  assert.equal(activated, 0);
  second.dismissRecord(savedId);
  assert.equal(incoming.dismissals, 0);
  assert.equal(second.history[0].id, newId);
  assert.equal(second.nativeIds[1], newId);
  assert.equal(second.activateRecord(newId), true);
  assert.equal(activated, 1);
});

test('active replacements keep their history ID, but reuse after closure gets a new ID', () => {
  const { service } = serviceForTest();
  const notification = nativeNotification(5);
  service.handleNotification(notification);
  const originalId = service.history[0].id;
  notification.summary = 'Updated message';
  service.handleNotification(notification);
  assert.equal(service.history.length, 1);
  assert.equal(service.history[0].id, originalId);
  assert.equal(service.history[0].summary, 'Updated message');
  notification.expire();
  assert.equal(service.nativeIds[5], undefined);
  const newer = nativeNotification(5);
  service.handleNotification(newer);
  const newId = service.history[0].id;
  assert.notEqual(newId, originalId);
  // A repeated late signal from the old object cannot release the new delivery.
  notification.expire();
  assert.equal(service.nativeIds[5], newId);
  assert.equal(service.live[newId], newer);
  service.dismissRecords([{ id: originalId }]);
  assert.equal(newer.dismissals, 0);
});

test('only the current OSD retains a native delivery across tags and internal overlays', () => {
  const { service } = serviceForTest();
  const first = nativeNotification(1, { appName: 'System', summary: 'Volume', hints: { 'wired-tag': 'volume' } });
  const next = nativeNotification(2, { appName: 'System', summary: 'Brightness' });
  service.handleNotification(first);
  service.handleNotification(first);
  assert.equal(first.expirations, 0);
  service.handleNotification(next);
  assert.equal(first.expirations, 1);
  assert.equal(service.tagMap.has('volume'), false);
  assert.equal(service.nativeIds[1], undefined);
  assert.equal(service.live[service.osd.id], next);
  service.showOsd('Layout', 0, 'maximize', 'Tabbed');
  assert.equal(next.expirations, 1);
  assert.equal(service.osd.summary, 'Layout');
  assert.equal(Object.keys(service.live).length, 0);
  assert.equal(service.history.length, 0);
});

test('repeated internal feedback extends visibility without hiding icon or screen label changes', () => {
  const { service } = serviceForTest();
  let starts = 0;
  service.osdTimer.restart = () => starts++;
  service.showOsd('Microphone', 0, 'mic');
  const first = service.osd;
  service.showOsd('Microphone', 0, 'mic');
  assert.equal(service.osd, first);
  assert.equal(starts, 2);
  service.showOsd('Microphone', 0, 'mic-off');
  assert.equal(service.osd.appIcon, 'mic-off');
  service.showOsd('Monitor', 0, 'monitor', 'Display', { HDMI: '1' });
  service.showOsd('Monitor', 0, 'monitor', 'Display', { HDMI: '2' });
  assert.equal(service.osd.osdScreenLabels.HDMI, '2');
});

test('an in-place replacement uses only the deadline for its current presentation', () => {
  const { service } = serviceForTest();
  const item = nativeNotification(3, { appName: 'System', summary: 'Volume' });
  service.handleNotification(item);
  const id = service.osd.id;
  item.summary = 'Other';
  service.handleNotification(item);
  assert.equal(service.osd, null);
  assert.ok(service.liveDeadlines[id] > 0);
  item.summary = 'Volume';
  service.handleNotification(item);
  assert.equal(service.liveDeadlines[id], undefined);
  service.replaceOsd(null);
  assert.equal(item.expirations, 1);
  assert.equal(service.live[id], undefined);
});

test('in-place replacements retire old tags and accept arbitrary sender tag names', () => {
  const { service } = serviceForTest();
  const item = nativeNotification(1);
  for (const tag of ['first', 'constructor', '__proto__', '']) {
    item.hints = { 'wired-tag': tag };
    service.handleNotification(item);
    assert.equal(service.tagMap.size, tag ? 1 : 0);
    assert.equal(service.liveTags.size, tag ? 1 : 0);
    if (tag) assert.equal(service.tagMap.get(tag), item);
  }
  service.dismissTag('first');
  assert.equal(item.dismissals, 0);
  const other = nativeNotification(2, { hints: { 'wired-tag': 'first' } });
  service.handleNotification(other);
  assert.equal(item.expirations, 0);
  item.expire();
  service.dismissTag('first');
  assert.equal(other.dismissals, 1);
  assert.equal(service.tagMap.size, 0);
  assert.equal(service.liveTags.size, 0);
});

test('tag replacement and tagged OSD dismissal resolve runtime IDs without persisting them', () => {
  const { service } = serviceForTest();
  const first = nativeNotification(1, { hints: { 'wired-tag': 'status' } });
  service.handleNotification(first);
  const previousId = service.history[0].id;
  const second = nativeNotification(2, { hints: { 'wired-tag': 'status' } });
  service.handleNotification(second);
  assert.equal(first.expirations, 1);
  assert.equal(service.live[previousId], undefined);
  assert.equal(service.nativeIds[1], undefined);
  assert.equal(service.history.length, 1);
  service.dismissTag('status');
  assert.equal(second.dismissals, 1);
  assert.equal(service.nativeIds[2], undefined);
  const osd = nativeNotification(3, { appName: 'System', summary: 'Volume', hints: { 'wired-tag': 'volume' } });
  service.handleNotification(osd);
  assert.equal(service.osd.id, service.nativeIds[3]);
  assert.equal(service.live[service.osd.id], osd);
  service.dismissTag('volume');
  assert.equal(service.osd, null);
  assert.equal(osd.dismissals, 1);
});

for (const levels of [[20, 10], [10, 5]]) {
  test(`battery warnings at ${levels.join(' → ')}% replace each other and yield to charging`, () => {
    const { service } = serviceForTest();
    for (const level of levels) {
      const low = level === 20;
      service.handleNotification(nativeNotification(level, {
        appName: 'System', summary: low ? 'Battery low' : 'Battery critical',
        urgency: low ? 1 : 2, expireTimeout: low ? -1 : 86400000,
        hints: { 'wired-tag': low ? 'battery-low' : 'battery-critical', value: level },
      }));
      service.syncPopup();
      assert.deepEqual(Object.keys(service.nativeIds), [String(level)]);
      assert.deepEqual(Array.from(service.popup, record => record.value), [level]);
      assert.deepEqual(Array.from(service.history, record => record.value), [level]);
    }
    assert.equal(service.popup[0].expiresAt, 0);

    const charging = nativeNotification(100, {
      appName: 'Power connection', summary: 'Charging started', expireTimeout: -1,
      hints: { 'wired-tag': 'battery-charging', value: levels.at(-1) },
    });
    const before = Date.now();
    service.handleNotification(charging);
    service.syncPopup();
    assert.deepEqual(Object.keys(service.nativeIds), [String(charging.id)]);
    assert.deepEqual(Array.from(service.popup, record => record.summary), ['Charging started']);
    assert.deepEqual(Array.from(service.history, record => record.summary), ['Charging started']);
    const deadline = service.popup[0].expiresAt;
    const timeout = service.popupDurationSeconds * 1000;
    assert.ok(deadline >= before + timeout && deadline <= Date.now() + timeout);
    service.now = deadline - 1;
    service.expireDue();
    assert.equal(service.popup.length, 1);
    service.now = deadline;
    service.expireDue();
    assert.equal(service.popup.length, 0);
    assert.equal(charging.expirations, 1);
  });
}

test('only adjacent notifications with the same app and urgency group', () => {
  const { service } = serviceForTest();
  const records = [record(1), record(2), record(3, 'B'), record(4), record(5, 'A', 'critical'), record(6)];
  for (const group of [service.groupPopup, service.groupHistory]) {
    const ids = JSON.parse(JSON.stringify(group(records).map(entry => entry.records.map(item => item.id))));
    assert.deepEqual(ids, [[1, 2], [3], [4], [5], [6]]);
  }
});

test('grouping stops five minutes after the first notification', () => {
  const { service } = serviceForTest();
  const liveRecords = Array.from({ length: 11 }, (_, index) => record(index * 30)).concat(record(301));
  const groupedIds = groups => JSON.parse(JSON.stringify(groups.map(group => group.records.map(item => item.id))));

  assert.deepEqual(groupedIds(service.groupPopup(liveRecords)), [
    Array.from({ length: 11 }, (_, index) => index * 30),
    [301],
  ]);

  assert.deepEqual(groupedIds(service.groupHistory(liveRecords.slice().reverse())), [
    [301, 300, 270, 240, 210, 180, 150, 120, 90, 60, 30],
    [0],
  ]);
});

test('history group identity survives arrivals and removal of its newest record', () => {
  const { service } = serviceForTest();
  service.historyGroups = service.groupHistory([record(2), record(1)]);
  const key = service.historyGroups[0].key;
  service.historyGroups = service.groupHistory([record(3), record(2), record(1)]);
  assert.equal(service.historyGroups[0].key, key);
  service.historyGroups = service.groupHistory([record(2), record(1)]);
  assert.equal(service.historyGroups[0].key, key);
  // Splitting a former group must not give two delegates the same key.
  const split = service.groupHistory([record(2), record(9, 'B'), record(1)]);
  assert.equal(new Set(split.map(group => group.key)).size, 3);
});

test('live stacks use the same first-record cutoff as popup groups', () => {
  const { service } = serviceForTest();
  const stack = { records: [record(0), record(30), record(270), record(300)], expiring: false, service };
  const latestToast = { dismissing: false };
  const context = vm.createContext({ stack, latestToast, Math });
  const match = popupSource.match(/    function canAddRecord\([^]*?\n    \}/);
  assert.ok(match, 'Missing PopupStack.canAddRecord');
  const canAddRecord = vm.runInContext(`(${match[0]})`, context);

  assert.equal(canAddRecord(record(300)), true);
  assert.equal(canAddRecord(record(301)), false);
});

test('timeouts use milliseconds and zero stays persistent', () => {
  const { service } = serviceForTest();
  const before = Date.now();
  const defaultExpiry = service.computeExpiry({ expireTimeout: -1 }, 'normal');
  assert.ok(defaultExpiry >= before + 20000 && defaultExpiry <= Date.now() + 20000);
  const expiry = service.computeExpiry({ expireTimeout: 1000 }, 'normal');
  assert.ok(expiry >= before + 1000 && expiry <= Date.now() + 1000);
  assert.equal(service.computeExpiry({ expireTimeout: 0 }, 'normal'), 0);
  assert.equal(service.computeExpiry({ expireTimeout: 1000 }, 'critical'), 0);
});

test('low-battery notifications expose the profile action only when a lower profile is available', () => {
  const { service } = serviceForTest();
  service.buildActions = vm.runInContext(`(${source.match(/  function buildActions\([^]*?\n  \}/)[0]})`, vm.createContext({ service }));

  const notification = { actions: [], hints: { 'x-power-profile-can-lower': true } };
  assert.deepEqual(JSON.parse(JSON.stringify(service.buildActions(notification, 'battery-low'))), [
    { identifier: 'lower-profile', text: 'Use lower power profile', sourceIndex: -1 },
  ]);
  assert.deepEqual(JSON.parse(JSON.stringify(service.buildActions(notification, 'battery-critical'))), []);
  assert.deepEqual(JSON.parse(JSON.stringify(service.buildActions({ actions: [], hints: {} }, 'battery-low'))), []);
});

test('a tagged notification can be dismissed through IPC', () => {
  const { service } = serviceForTest();
  const dismissed = [];
  service.dismissRecord = id => dismissed.push(id);
  service.tagMap.set('lock-warning', { id: 42 });
  service.nativeIds[42] = 'history:test:42';

  service.dismissTag('lock-warning');
  service.dismissTag('missing');

  assert.deepEqual(dismissed, ['history:test:42']);
});

test('ordinary Teams critical notifications are treated as normal', () => {
  const { service } = serviceForTest();
  const teams = {
    appName: 'Chromium',
    appIcon: 'chromium',
    body: 'teams.microsoft.com\n\nCan you review this?'
  };

  assert.equal(service.isTeamsNotification(teams), true);
  assert.equal(service.effectiveUrgency(teams, 'critical'), 'normal');
  assert.ok(service.computeExpiry({ ...teams, expireTimeout: 0 }, 'normal') > Date.now());
});

test('explicitly urgent Teams notifications stay critical', () => {
  const { service } = serviceForTest();
  const teams = {
    appName: 'Microsoft Teams',
    summary: 'Urgent message from Mira',
    body: 'Please join now.'
  };

  assert.equal(service.isTeamsUrgent(teams), true);
  assert.equal(service.effectiveUrgency(teams, 'critical'), 'critical');
  assert.equal(service.computeExpiry({ ...teams, expireTimeout: 0 }, 'critical'), 0);
});

test('non-Teams critical notifications remain critical', () => {
  const { service } = serviceForTest();
  const notification = { appName: 'PagerDuty', summary: 'Incident', body: 'Production is down' };

  assert.equal(service.isTeamsNotification(notification), false);
  assert.equal(service.effectiveUrgency(notification, 'critical'), 'critical');
});

test('hidden changes preserve popup groups but same-ID replacements publish new content', () => {
  const { service, removed } = serviceForTest();
  service.history = [record(1), record(2), record(3), record(4), record(5), record(6)];
  for (const item of service.history) service.live[item.id] = {};
  service.syncPopup();
  const displayed = service.popupReversed;
  delete service.live[6];
  service.syncPopup();
  assert.equal(service.popupReversed, displayed);
  service.history[0] = { ...service.history[0], body: 'Updated' };
  service.syncPopup();
  assert.equal(service.popupReversed.at(-1).body, 'Updated');
  assert.deepEqual(removed, []);
});

test('hover protects an overdue notification from a full burst', () => {
  const { service, removed } = serviceForTest();
  const reading = { ...record(1), expiresAt: Date.now() - 1000 };
  service.popup = [reading];
  service.history = [record(6), record(5), record(4), record(3), record(2), reading];
  for (const item of service.history) service.live[item.id] = {};
  service.hovered[1] = true;
  service.syncPopup();
  assert.equal(service.popup.length, 5);
  assert.ok(service.popup.some(item => item.id === 1));
  assert.deepEqual(removed, []);
  delete service.hovered[1];
  service.syncPopup();
  assert.deepEqual(removed, [1]);
});

test('dismissal broadcasts to every popup and a later reconciliation does not repeat it', () => {
  const { service, removed } = serviceForTest();
  const item = record(1);
  service.history = [item];
  service.popup = [item];
  service.live[1] = { dismiss() {} };
  service.dismissRecord(1);
  assert.equal(service.popup.length, 0);
  assert.equal(service.popupReversed.length, 0);
  assert.deepEqual(removed, [1]);
  service.syncPopup();
  assert.deepEqual(removed, [1]);
});

test('expiry covers hidden and trimmed notifications while preserving hover and persistent deadlines', () => {
  const { service } = serviceForTest();
  const expired = [];
  service.now = Date.now();
  service.doNotDisturb = true;
  // No popup or history entries: lifetime must not depend on either list.
  for (const id of [1, 2, 3, 4]) {
    service.live[id] = { expire: () => expired.push(id) };
    service.liveDeadlines[id] = service.now - 1;
  }
  service.liveDeadlines[3] = 0;
  service.hovered[4] = true;
  service.expireDue();
  assert.deepEqual(expired, [1, 2]);
  assert.deepEqual(Object.keys(service.live), ['3', '4']);
  delete service.hovered[4];
  service.expireDue();
  assert.deepEqual(expired, [1, 2, 4]);
  assert.deepEqual(Object.keys(service.liveDeadlines), ['3']);
});

test('stack hover protects only live cards and preserves independent sender deadlines', () => {
  const { service } = serviceForTest();
  const stack = [record(1), record(2), record(3), record(4)];
  service.history = stack;
  service.live = { 1: { expireTimeout: 800 }, 2: { expireTimeout: 9000 }, 3: { expireTimeout: 0 } };
  service.liveDeadlines = { 1: 1, 2: 1, 3: 0 };
  service.setRecordsHovered(stack, true);
  assert.deepEqual(Object.keys(service.hovered), ['1', '2', '3']);
  const start = Date.now();
  service.setRecordsHovered(stack, false);
  assert.deepEqual(Object.keys(service.hovered), []);
  assert.ok(service.liveDeadlines[1] >= start + 800);
  assert.equal(service.liveDeadlines[2] - service.liveDeadlines[1], 4200);
  assert.equal(service.liveDeadlines[3], 0);
  assert.equal(service.liveDeadlines[4], undefined);
});

test('leaving a hovered live popup gives timed notifications five fresh seconds', () => {
  const { service } = serviceForTest();
  const item = { ...record(1), expiresAt: Date.now() - 1000 };
  const expired = [];
  service.history = [item];
  service.live[1] = { expire: () => expired.push(1) };
  service.liveDeadlines[1] = item.expiresAt;
  service.setRecordsHovered([item], true);
  service.now = Date.now();
  service.expireDue();
  assert.deepEqual(expired, []);

  const leftAt = Date.now();
  service.setRecordsHovered([item], false);
  assert.ok(service.liveDeadlines[1] >= leftAt + 5000);
  assert.ok(service.liveDeadlines[1] <= Date.now() + 5000);
  assert.equal(item.expiresAt, service.liveDeadlines[1]);
  service.syncPopup();
  assert.deepEqual(Array.from(service.popup, entry => entry.id), [1]);
  service.now = service.liveDeadlines[1] - 1;
  service.expireDue();
  assert.deepEqual(expired, []);

  service.setHovered(1, true);
  service.now = service.liveDeadlines[1] + 1;
  service.expireDue();
  assert.deepEqual(expired, []);
  service.setHovered(1, false);
  service.now = service.liveDeadlines[1];
  service.expireDue();
  assert.deepEqual(expired, [1]);
});

test('hover exit does not create deadlines for persistent or closed notifications', () => {
  const { service } = serviceForTest();
  const persistent = { ...record(1), expiresAt: 0 };
  service.history = [persistent];
  service.live[1] = { expire: () => assert.fail('persistent notification expired') };
  service.liveDeadlines[1] = 0;
  service.setHovered(1, true);
  service.setHovered(1, false);
  assert.equal(service.liveDeadlines[1], 0);
  assert.equal(persistent.expiresAt, 0);

  service.setHovered(1, true);
  service.releaseLive(1, service.live[1]);
  service.setHovered(1, false);
  assert.equal(service.liveDeadlines[1], undefined);
});

test('hover exit respects sender timeouts shorter than five seconds', () => {
  const { service } = serviceForTest();
  const item = { ...record(1), expiresAt: Date.now() + 1000 };
  service.history = [item];
  service.live[1] = { expireTimeout: 1000, expire() {} };
  service.liveDeadlines[1] = item.expiresAt;
  service.setHovered(1, true);
  const leftAt = Date.now();
  service.setHovered(1, false);
  assert.ok(item.expiresAt >= leftAt + 1000);
  assert.ok(item.expiresAt <= Date.now() + 1000);

  service.live[1].expireTimeout = -1;
  service.popupDurationSeconds = 2;
  service.setHovered(1, true);
  const leftAgainAt = Date.now();
  service.setHovered(1, false);
  assert.ok(item.expiresAt >= leftAgainAt + 2000);
  assert.ok(item.expiresAt <= Date.now() + 2000);
});

test('DND suppression survives reconciliation and does not dismiss native actions or OSDs', () => {
  const { service } = serviceForTest();
  const settings = {};
  service.setDoNotDisturb = vm.runInContext(`(${source.match(/  function setDoNotDisturb\([^]*?\n  \}/)[0]})`, vm.createContext({ service, settings }));
  service.saveHistory = () => {};
  service.history = [record(1)];
  service.live[1] = { dismiss: () => assert.fail('DND must not dismiss') };
  service.osd = { id: 'volume' };
  service.syncPopup();
  service.setDoNotDisturb(true);
  service.history.unshift({ ...record(2), popupSuppressed: true });
  service.live[2] = {};
  service.syncPopup();
  assert.equal(service.popup.length, 0);
  assert.equal(service.osd.id, 'volume');
  assert.ok(service.live[1]);
  service.setDoNotDisturb(false);
  assert.equal(service.popup.length, 0);
  service.history.unshift(record(3));
  service.live[3] = {};
  service.syncPopup();
  assert.deepEqual(Array.from(service.popup, item => item.id), [3]);
});

test('clearing a snapshot preserves later arrivals and the OSD', () => {
  const { service } = serviceForTest();
  const original = record(1);
  const arrivedDuringAnimation = record(2);
  const dismissed = [];
  service.saveHistory = () => {};
  service.osd = { id: 3, summary: 'Volume' };
  service.history = [arrivedDuringAnimation, original];
  service.popup = [arrivedDuringAnimation, original];
  for (const id of [1, 2, 3]) service.live[id] = { dismiss: () => dismissed.push(id) };
  service.dismissRecords([original]);
  assert.deepEqual(dismissed, [1]);
  assert.equal(service.history.length, 1);
  assert.equal(service.history[0].id, 2);
  assert.equal(service.osd.id, 3);
  assert.ok(service.live[3]);
});

test('restored history skips malformed records and normalizes valid neighbors', () => {
  const { service } = serviceForTest();
  const restored = service.restoreHistory([null, [], { id: 1 }, { id: {}, time: 1 },
    { id: 2, time: 123, summary: 'Keep me', urgency: 'invalid', actions: null, body: {}, image: 'image://qsimage/old' },
    { id: '2', time: 123 }, { id: 3, time: 124, appName: 'App', body: 'Still here' }]);
  assert.deepEqual(Array.from(restored, record => record.id), ['history:legacy:2', 'history:legacy:3']);
  assert.equal(restored[0].body, '');
  assert.equal(restored[0].image, '');
  assert.equal(restored[0].appName, 'Unknown');
  assert.equal(restored[0].urgency, 'normal');
  assert.equal(restored[0].actions.length, 0);
  assert.equal(restored[1].body, 'Still here');
  assert.equal(service.restoreHistory({}).length, 0);
});

test('native closure updates observers and a stale closure cannot release a replacement', () => {
  const { service } = serviceForTest();
  const original = {};
  const replacement = {};
  service.live[1] = replacement;
  service.liveDeadlines[1] = 123;
  service.hovered[1] = true;
  service.tagMap.set('tag', replacement);
  service.liveTags.set(1, 'tag');
  service.releaseLive(1, original);
  assert.equal(service.live[1], replacement);
  assert.equal(service.liveRevision, 0);
  assert.equal(service.hovered[1], true);
  service.releaseLive(1, replacement);
  assert.equal(service.live[1], undefined);
  assert.equal(service.tagMap.has('tag'), false);
  assert.equal(service.liveDeadlines[1], undefined);
  assert.equal(service.liveRevision, 1);
});

test('failed and unavailable activation retain notification history', () => {
  const { service } = serviceForTest();
  service.history = [record(1)];
  service.focusRecord = () => false;
  assert.equal(service.activateRecord(1), false);
  assert.match(service.activationError, /No application/);
  service.live[1] = { actions: [{ identifier: 'default', invoke() { throw Error('closed'); } }] };
  assert.equal(service.activateRecord(1), false);
  assert.match(service.activationError, /no longer available/);
  assert.equal(service.history.length, 1);
});

test('opening commands reject duplicate requests and report backend failure, including i3 success=false', () => {
  const { service } = serviceForTest();
  service.windowFocus = {};
  service.activationTimer = { restart() {}, stop() {} };
  assert.equal(service.launchActivation(record(1), ['i3-msg', 'focus']), true);
  assert.equal(service.launchActivation(record(2), ['xdg-open', 'https://github.com/test']), false);
  assert.equal(service.activationPendingId, 1);
  service.activationOutput = '[{"success":false}]';
  service.finishActivation(0, 0);
  assert.equal(service.activationPendingId, null);
  assert.equal(service.activationErrorId, 1);
  assert.match(service.activationError, /Could not open/);
  service.launchActivation(record(2), ['hyprctl', 'dispatch', 'focuswindow', 'class:App']);
  service.activationOutput = 'ok\n';
  service.finishActivation(0, 0);
  assert.equal(service.activationError, '');
  service.launchActivation(record(3), ['xdg-open', 'https://github.com/test']);
  service.finishActivation(124, 0);
  assert.match(service.activationError, /Could not open/);
});
