const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const source = fs.readFileSync(path.join(__dirname, '../VpnService.qml'), 'utf8');

function setup() {
  const service = { history: { destinations: '[]' }, installed: true, state: 'disconnected', pending: false, generation: 0,
    error: '', statusError: '', location: '', country: '', locations: [], selectedLocation: '', destinationEdited: false };
  const action = { running: false, command: [] };
  const status = { running: false };
  const confirmationTimeout = { running: false, restart() { this.running = true; }, stop() { this.running = false; } };
  Object.defineProperties(service, {
    connected: { get: () => service.state === 'connected' },
    statusKnown: { get: () => service.state !== 'unknown' },
    busy: { get: () => service.pending || action.running },
  });
  const context = vm.createContext({ service, store: service.history, action, status, confirmationTimeout, countries: { running: false } });
  for (const match of source.matchAll(/^  function \w+\([^]*?\n  \}/gm)) {
    const name = match[0].match(/function (\w+)/)[1];
    service[name] = vm.runInContext(`(${match[0]})`, context);
  }
  return { service, action, status, confirmationTimeout };
}

test('VPN-01: three distinct explicit destinations survive restart in most recent order', () => {
  const { service, action } = setup();
  for (const location of ['France', 'Sweden', 'United_States', 'Sweden', 'Denmark', ''])
    service.selectLocation(location);
  service.applyStatus('Status: Connected\nCountry: Canada', 0, 0);
  service.pending = true;
  service.selectLocation('Norway');
  assert.equal(action.running, false);
  const restored = setup().service;
  assert.deepEqual([...restored.readRecent(service.history.destinations)], ['Denmark', 'Sweden', 'United_States']);
  assert.deepEqual([...restored.readRecent('invalid')], []);
});

test('VPN retains busy state after command exit until fresh requested state is confirmed', () => {
  const { service, action, confirmationTimeout } = setup();
  service.connectLocation('Sweden');
  assert.deepEqual([...action.command], ['env', 'LC_ALL=C', 'timeout', '--kill-after=2s', '45s', 'nordvpn', 'connect', 'Sweden']);
  service.toggle();
  assert.equal(service.generation, 1);
  action.running = false;
  service.finishAction(0, 'Success');
  service.applyStatus('Status: Connected\nCountry: Sweden\nCity: Stockholm', 0, 1);
  assert.equal(service.pending, true, 'Old request must not confirm new action');
  service.applyStatus('Status: Connected\nCountry: Denmark', 0, 2);
  assert.equal(service.pending, true, 'Old destination is not confirmation');
  service.applyStatus('Status: Connected\nCountry: Sweden\nCity: Stockholm', 0, 2);
  assert.equal(service.pending, false);
  assert.equal(service.location, 'Sweden / Stockholm');
  assert.equal(confirmationTimeout.running, false);
});

test('refreshes during a VPN command wait for the post-command status sample', () => {
  const { service, action, status } = setup();
  service.connectLocation('Sweden');
  service.refresh();
  assert.equal(status.running, false);
  action.running = false;
  service.finishAction(0, '');
  assert.equal(status.running, true);
  assert.equal(status.generation, service.generation);
  assert.equal(service.pending, true);
});

test('VPN status errors remain unknown rather than disconnected and prevent blind toggles', () => {
  const { service, action } = setup();
  service.applyStatus('Cannot connect to daemon', 1, 0);
  assert.equal(service.state, 'unknown');
  assert.match(service.statusError, /daemon/);
  service.toggle();
  assert.equal(action.running, false);
  service.applyStatus('Status: Disconnected', 0, 0);
  assert.equal(service.state, 'disconnected');
  assert.equal(service.statusError, '');
});

test('VPN classifies authentication, permissions, command and confirmation timeouts', () => {
  const { service, action } = setup();
  assert.match(service.failureMessage('You are not logged in', 1), /authentication/);
  assert.match(service.failureMessage('Permission denied', 1), /permission/);
  service.toggle();
  action.running = false;
  service.finishAction(124, '');
  assert.equal(service.pending, false);
  assert.match(service.error, /timed out/);
  service.connectLocation('');
  service.expireRequest();
  assert.equal(service.state, 'unknown');
  assert.equal(service.pending, false);
  assert.match(service.error, /did not confirm/);
});

test('VPN disconnect also requires backend confirmation', () => {
  const { service, action } = setup();
  service.state = 'connected';
  service.toggle();
  assert.equal(action.command.at(-1), 'disconnect');
  action.running = false;
  service.finishAction(0, '');
  service.applyStatus('Status: Connected', 0, service.generation);
  assert.equal(service.pending, true);
  service.applyStatus('Status: Disconnected', 0, service.generation);
  assert.equal(service.pending, false);
});

test('destination is selectable before connecting and fresh status preserves an unapplied choice', () => {
  const { service, action } = setup();
  service.selectLocation('Sweden');
  assert.equal(action.running, false);
  service.applyStatus('Status: Disconnected', 0, 0);
  assert.equal(service.selectedLocation, 'Sweden');
  service.toggle();
  assert.equal(action.command.at(-1), 'Sweden');
  action.running = false;
  service.finishAction(0, '');
  service.applyStatus('Status: Connected\nCountry: Sweden', 0, service.generation);
  assert.equal(service.destinationEdited, false);
  service.selectLocation('United_States');
  service.applyStatus('Status: Connected\nCountry: Sweden', 0, service.generation);
  assert.equal(service.selectedLocation, 'United_States');
});

test('fresh VPN state reflects active country when there is no unapplied destination', () => {
  const { service } = setup();
  service.applyStatus('Status: Connected\nCountry: United States', 0, 0);
  assert.equal(service.selectedLocation, 'United_States');
});

test('empty country and city fields do not consume the following status line', () => {
  const { service } = setup();
  service.applyStatus('Status: Connected\nCountry: \nCity: Stockholm', 0, 0);
  assert.equal(service.location, '');
  assert.equal(service.selectedLocation, '');
  service.applyStatus('Status: Connected\nCountry: Sweden\nCity:\nTransfer: 12 MB', 0, 0);
  assert.equal(service.location, 'Sweden');
  assert.equal(service.selectedLocation, 'Sweden');
});

test('ambiguous status and diagnostic text cannot confirm a VPN action', () => {
  const { service, action } = setup();
  service.connectLocation('Sweden');
  action.running = false;
  service.finishAction(0, '');
  for (const output of ['', 'Status:\nConnected', 'Status: Connected\nStatus: Disconnected']) {
    service.applyStatus(output, 0, service.generation, 'Status: Connected\nCountry: Sweden');
    assert.equal(service.state, 'unknown');
    assert.equal(service.pending, true);
  }
  service.applyStatus('', 1, service.generation, 'Permission denied');
  assert.match(service.statusError, /permission denied/);
  service.applyStatus('Status: Connected\nCountry: Sweden', 0, service.generation);
  assert.equal(service.pending, false);
});

function resident() {
  const { service, action } = setup();
  const requests = [];
  service.backend = { enabled: true, ready: true };
  service.channel = { generation: 1, request(data) { requests.push(data); return true; } };
  const sample = { installed: true, state: 'connected', country: 'Sweden', city: 'Stockholm',
    error: '', statusError: '', pending: false };
  return { service, action, requests, sample };
}

test('resident VPN fences old snapshots and defers country refresh until confirmation', () => {
  const { service, requests, action, sample } = resident();
  service.selectLocation('Sweden');
  service.toggle();
  service.refreshLocations();
  service.refresh();
  service.toggle();
  assert.equal(action.running, false);
  assert.equal(requests.length, 1);
  assert.equal(requests[0].action, 'connect');
  assert.equal(requests[0].location, 'Sweden');
  service.receive({ ...sample, id: 0 });
  assert.equal(service.state, 'disconnected');
  service.receive({ ...sample, id: 1, pending: true, country: 'Denmark' });
  assert.equal(service.pending, true);
  assert.equal(service.selectedLocation, 'Sweden');
  service.receive({ ...sample, id: 1 });
  assert.equal(service.location, 'Sweden / Stockholm');
  assert.equal(service.pending, false);
  assert.equal(service.destinationEdited, false);
  assert.equal(requests[1].countries, true);
  service.receive({ id: 2, locations: ['Sweden'], locationsError: '' });
  service.refreshLocations();
  assert.equal(requests.length, 2);
});

test('resident VPN interruption never replays a mutation or drops an edited target', () => {
  const { service, requests, sample } = resident();
  service.selectLocation('Sweden');
  service.toggle();
  service.interrupted();
  assert.equal(service.pending, false);
  assert.equal(service.statusKnown, false);
  assert.match(service.error, /interrupted/);
  service.sendRequest();
  assert.equal(requests[1].action, 'status');
  service.receive({ ...sample, id: 2, country: 'Denmark' });
  assert.equal(service.selectedLocation, 'Sweden');
  service.toggle();
  assert.equal(requests[2].action, 'disconnect');
  service.receive({ ...sample, id: 3, error: 'permission denied' });
  assert.equal(service.error, 'permission denied');
  assert.equal(service.destinationEdited, true);
});
