const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const api = {};
vm.runInNewContext(fs.readFileSync(require.resolve('../Kmonad.js'), 'utf8'), api);

test('service recovery respects unit state and avoids starting a second manager', () => {
  const unit = state => `CanStop=yes\nLoadState=loaded\nActiveState=${state}\nCanStart=yes\n`;
  for (const state of ['inactive', 'failed']) {
    assert.equal(api.recoveryAction(unit(state), false), 'start');
    assert.equal(api.recoveryAction(unit(state), true), '');
  }
  assert.equal(api.recoveryAction(unit('active'), false), 'restart');
  assert.equal(api.recoveryAction(unit('active'), true), 'restart');
  for (const output of [unit('activating'), unit('deactivating'), '',
    unit('active').replace('loaded', 'masked'), unit('active').replace('CanStop=yes', 'CanStop=no'),
    unit('failed').replace('CanStart=yes', 'CanStart=no')]) {
    assert.equal(api.recoveryAction(output, false), '');
  }
});

test('keyboard rows exclude current and remembered manager outputs', () => {
  const data = snapshot();
  data.devices.push(...data.devices.map(device => ({
    ...device, id: device.id + '_output', role: 'manager_output'
  })));
  const keyboards = api.rows(data).filter(row => !row.mapping);
  assert.deepEqual(Array.from(keyboards, row => row.id), ['dev_a', 'dev_b']);
});

function snapshot() {
  return {
    event_cursor: { server_id: 'srv_1', event_id: 0 }, health: { healthy: true },
    devices: [{ id: 'dev_a', display_name: 'Laptop', availability: 'connected' },
      { id: 'dev_b', display_name: 'Laptop', availability: 'disconnected' }],
    configurations: [
      { id: 'cfg_a', device_id: 'dev_b', ownership: 'managed', enabled: false, desired_revision: 3 },
      { id: 'cfg_b', device_id: '', ownership: 'external', name: 'Laptop', enabled: true,
        desired_revision: 1, runtime: { phase: 'failed', reason: 'Invalid mapping' } }
    ]
  };
}

test('only bind by device identity and keep unmatched external failures visible', () => {
  const [a, b, managed, external] = api.rows(snapshot());
  assert.equal(a.identify, true);
  assert.equal(b.identify, false);
  assert.equal(managed.parent, b.id);
  assert.equal(managed.managed, true);
  assert.equal(external.parent, '');
  assert.equal(external.managed, false);
  assert.match(external.detail, /Invalid mapping/);
});

test('reject ambiguous identities and suppress actions without a valid revision', () => {
  const data = snapshot();
  data.configurations[0].desired_revision = 0;
  assert.equal(api.rows(data)[2].managed, false);
  data.devices.push(data.devices[0]);
  assert.equal(api.rows(data), null);
  assert.equal(api.rows(api.parse('not JSON')), null);
});

test('summary counts observed active mappings, not enabled or waiting ones', () => {
  const data = snapshot();
  data.configurations[1].runtime = { phase: 'discovered', healthy: false };
  const rows = api.rows(data);
  assert.equal(rows[3].status, 'Waiting');
  assert.equal(rows[2].status, 'Disabled');
  assert.equal(api.summary(rows), '1 connected · 0 active mappings');
  data.configurations[1].device_id = 'dev_a';
  data.configurations[1].runtime = { phase: 'running', healthy: true };
  assert.equal(api.summary(api.rows(data)), '1 connected · 1 active mapping');
});

test('disconnected devices keep their mappings together across hotplug and surface failures', () => {
  const data = snapshot();
  const initial = api.groups(api.rows(data), []);
  assert.deepEqual([...initial.main], ['dev_a', 'cfg_b']);
  assert.deepEqual([...initial.offline], ['dev_b', 'cfg_a']);
  assert.equal(initial.count, 1);
  assert.equal(initial.attention, false);
  data.configurations[0].enabled = true;
  data.configurations[0].runtime = { phase: 'failed', reason: 'Invalid mapping' };
  const failed = api.rows(data);
  assert.equal(api.groups(failed, initial.order).attention, true);
  assert.equal(api.summary(failed), '2 mapping errors · 0 active');
  data.devices[1].availability = 'connected';
  data.devices.reverse();
  const reconnected = api.groups(api.rows(data), initial.order);
  assert.deepEqual([...reconnected.main], ['dev_a', 'dev_b', 'cfg_a', 'cfg_b']);
  assert.equal(reconnected.count, 0);
  assert.equal(reconnected.attention, false);
});

test('explain expected disconnects without losing the original diagnosis', () => {
  const check = { severity: 'temporary', reason_code: 'runtime_waiting_for_device',
    summary: 'Input mini-m.kbd: input device is disconnected', remediation: 'Run doctor again.' };
  const result = api.diagnostics({ checks: [check] });
  assert.equal(result.issues[0].summary, 'mini-m.kbd');
  assert.match(result.issues[0].remediation, /Connect the keyboard/);
  assert.equal(result.issues[0].technical, `${check.summary}\n${check.remediation}`);
});

test('friendly names require matching hardware and details retain the system identity', () => {
  const device = { display_name: 'AT Translated Set 2 keyboard', id: 'dev_1',
    vendor: '0001', product: '0001', identity_stability: 'topology' };
  assert.equal(api.deviceName(device), 'PS/2 keyboard');
  assert.equal(api.deviceName({ ...device, vendor: 'other' }), device.display_name);
  const facts = Object.fromEntries(api.deviceDetails(device));
  assert.equal(facts['System name'], device.display_name);
  assert.equal(facts.Identity, 'Connection location');
  assert.equal(facts['Device ID'], device.id);
  assert.equal(facts.Connection, undefined);
});

function service() {
  const source = fs.readFileSync(require.resolve('../KmonadService.qml'), 'utf8');
  const functions = source.match(/^  function [\s\S]*?^  }$/gm);
  const ctx = {
    Kmonad: api, binary: 'manager', unit: 'manager.service', available: false, healthy: false,
    entries: [], capabilities: [], serverId: '', operationId: '', generation: 0, busy: false,
    failedMappings: null, pageActive: true, resident: false, recovering: false, requesting: false,
    pendingRecovery: false, missing: '', backend: null, Quickshell: { processId: process.pid },
    retryDelay: 1500, request: {}, snapshot: {}, serviceJob: {}, unitState: {}, metadata: {}, events: {},
    refreshTimer: { stop() {}, restart() {} }, clearFeedback: { stop() {} }, expiry: { stop() {} },
    reconnect: { restart() { this.running = true; }, stop() { this.running = false; } }
  };
  vm.runInNewContext(functions.join('\n'), ctx);
  return ctx;
}

test('resident snapshots and actions never start fallback processes or retry timers', () => {
  const backend = service();
  const sent = [];
  backend.resident = true;
  backend.channel = { request(message) { sent.push(message); return true; } };
  backend.refresh();
  backend.receive({ kind: 'snapshot', data: snapshot(), capabilities: ['managed_configurations'], recovery: '' });
  backend.toggleMapping(backend.entries[2]);
  assert.equal(sent[0].kind, 'refresh');
  assert.equal(sent[1].server, 'srv_1');
  assert.deepEqual([...sent[1].args], ['config', 'enable', 'cfg_a', '3']);
  assert.equal(backend.pendingRequest, true);
  backend.receive({ kind: 'result', error: 'Revision changed' });
  assert.equal(backend.pendingRequest, false);
  assert.equal(backend.feedback, 'Revision changed');
  backend.receive({ kind: 'snapshot', data: null, capabilities: [], recovery: 'start' });
  assert.equal(backend.entries.length, 4);
  backend.recover();
  assert.equal(sent[2].action, 'start');
  assert.equal(backend.pendingRecovery, true);
  backend.receive({ kind: 'recovered', error: 'Failed' });
  assert.equal(backend.recoveryError, 'Failed');
  for (const name of ['events', 'snapshot', 'serviceJob', 'request', 'metadata', 'unitState', 'reconnect'])
    assert.ok(!backend[name].running);
});

test('names survive serialization, distinguish identical keyboards and reset independently', () => {
  const first = api.renamed({}, 'dev_a', '  Left  ');
  const both = JSON.parse(JSON.stringify(api.renamed(first, 'dev_b', 'Right')));
  assert.deepEqual(both, { dev_a: 'Left', dev_b: 'Right' });
  const reset = api.renamed(both, 'dev_a', '  ');
  assert.equal(reset.dev_a, undefined);
  assert.equal(reset.dev_b, 'Right');
});

test('background alerts ignore the baseline, retries and reconnects; a recovered mapping can fail again', () => {
  const backend = service();
  backend.pageActive = false;
  const notifications = [];
  backend.Quickshell.execDetached = command => notifications.push(command);
  const state = snapshot();
  const mapping = state.configurations[1];
  mapping.name = 'A & <B>';
  backend.accept(state);
  backend.accept(null);
  backend.accept(state);
  assert.equal(notifications.length, 0);
  mapping.runtime = { phase: 'running', healthy: true };
  backend.accept(state);
  mapping.runtime = { phase: 'failed' };
  backend.accept(state);
  backend.accept(state);
  mapping.runtime = { phase: 'discovered' };
  backend.accept(state);
  mapping.runtime = { phase: 'failed' };
  backend.accept(state);
  assert.equal(notifications.length, 1);
  assert.match(notifications[0].at(-1), /A &amp; &lt;B&gt;/);
  mapping.runtime = { phase: 'running', healthy: true };
  backend.accept(state);
  mapping.runtime = { phase: 'failed' };
  backend.accept(state);
  assert.equal(notifications.length, 2);
});

test('copy includes passed checks and original fixes but not unrelated payload fields', () => {
  const report = api.diagnostics({ checks: [
    { severity: 'ok', summary: 'Manager active', remediation: 'No action required.' },
    { severity: 'temporary', summary: 'Waiting', remediation: 'Connect keyboard.', resource: 'internal-id' }
  ] });
  assert.match(report.text, /\[ok\] Manager active/);
  assert.match(report.text, /\[temporary\] Waiting\n  Connect keyboard\./);
  assert.doesNotMatch(report.text, /internal-id|No action required/);
  assert.equal(api.diagnostics(null).text, undefined);
});

test('outage keeps stale rows, backs off without starting a service and resumes at the new cursor', () => {
  const backend = service();
  const state = snapshot();
  backend.accept(state);
  const last = backend.entries;
  backend.events.running = false;
  for (let i = 0; i < 8; i++) backend.accept(null);
  assert.equal(backend.available, false);
  assert.equal(backend.entries, last);
  assert.equal(backend.reconnect.interval, 15000);
  assert.equal(backend.serviceJob.command, undefined);
  state.event_cursor = { server_id: 'srv_new', event_id: 27 };
  backend.accept(state);
  assert.equal(backend.reconnect.running, false);
  assert.equal(backend.retryDelay, 1500);
  assert.deepEqual([...backend.events.command].slice(7),
    ['manager', 'events', 'subscribe', '--after', '27', '--server', 'srv_new', '--json']);
});

test('fallback execs the subscriber only for the original shell parent', () => {
  const { spawnSync } = require('node:child_process');
  for (const parent of [process.pid, 0]) {
    const backend = service();
    backend.binary = '/bin/echo';
    backend.Quickshell.processId = parent;
    backend.accept(snapshot());
    const [cmd, ...args] = backend.events.command;
    const result = spawnSync(cmd, args, { encoding: 'utf8', timeout: 2000 });
    assert.equal(result.status, parent ? 0 : 1);
    assert.equal(result.stdout, parent ? 'events subscribe --after 0 --server srv_1 --json\n' : '');
  }
});

test('recovery requires an explicit action and invalidates in-flight snapshots', () => {
  const backend = service();
  backend.accept(null);
  backend.recovery = 'start';
  backend.refresh();
  backend.recover();
  assert.notEqual(backend.snapshotEpoch, backend.generation);
  assert.equal(backend.serviceJob.running, true);
  assert.deepEqual([...backend.serviceJob.command], ['timeout', '45', 'systemctl', '--user', 'start', 'manager.service']);
  backend.showSetup('KMonad');
  assert.equal(backend.reconnect.running, false);
  assert.equal(backend.recovery, '');
  assert.equal(backend.entries.length, 0);
});

test('managed toggles wait for observation and use the captured mapping revision', () => {
  const backend = service();
  const state = snapshot();
  backend.accept(state);
  backend.toggleMapping(backend.entries[3]);
  assert.equal(backend.request.command, undefined);
  backend.toggleMapping(backend.entries[2]);
  assert.deepEqual([...backend.request.command].slice(3), ['config', 'enable', 'cfg_a', '3', '--json']);
  assert.equal(backend.entries[2].enabled, false);
  backend.request.running = false;
  state.configurations[0].enabled = true;
  state.configurations[0].desired_revision = 4;
  backend.accept(state);
  backend.toggleMapping(backend.entries[2]);
  assert.deepEqual([...backend.request.command].slice(3), ['config', 'disable', 'cfg_a', '4', '--json']);
});

test('diagnostics prioritize failures, retain remediation and summarize passing checks', () => {
  const result = api.diagnostics({ healthy: false, checks: [
    { severity: 'ok', summary: 'Ready' },
    { severity: 'temporary', summary: 'Waiting.', remediation: 'Connect keyboard.' },
    { severity: 'error', summary: 'Cannot open input.' }
  ] });
  assert.equal(result.summary, '1 needs attention · 1 waiting · 1 passed');
  assert.equal(result.issues[0].summary, 'Cannot open input.');
  assert.equal(result.issues[1].remediation, 'Connect keyboard.');
});
