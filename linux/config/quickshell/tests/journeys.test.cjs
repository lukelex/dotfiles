const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const read = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');

test('all primary journeys retain their intent, path, recovery, destination and test mapping', () => {
  assert.match(read('AGENTS.md'), /JOURNEYS\.md/);
  const ids = new Set();
  for (const row of read('JOURNEYS.md').split('\n').filter(line => /^\| [A-Z]+-/.test(line))) {
    const fields = row.slice(1, -1).split('|').map(value => value.trim());
    assert.equal(fields.length, 7, row);
    assert.ok(fields.every(Boolean), row);
    const [id, , route, , , status, suite] = fields;
    assert.match(id, /^[A-Z]+-\d\d$/);
    assert.ok(!ids.has(id), id);
    ids.add(id);
    assert.match(route, /→/);
    assert.match(status, /^(Planned|Implemented|Verified)$/);
    assert.match(suite, /^(?:[\w-]+\.test\.cjs|tst_\w+\.qml)$/);
    assert.match(read(`tests/${suite}`), /test\(|function test_/);
  }
  for (const id of `BAR-01 BAR-02 SOUND-01 SOUND-02 NETWORK-01 NETWORK-02 VPN-01
    BLUETOOTH-01 BLUETOOTH-02 NOTIFICATIONS-01 NOTIFICATIONS-02 NOTIFICATIONS-03
    POWER-01 DISPLAY-01 IDLE-01 TODAY-01 MEDIA-01 PRIVACY-01 DEVICE-01 SYSTEM-01
    SESSION-01 TRAY-01 EFFECTS-01`.split(/\s+/)) assert.ok(ids.has(id), id);
});

test('BAR-01 / VPN-01: dedicated VPN trigger, independent monitoring and contextual settings', () => {
  const bar = read('Bar.qml');
  const trigger = bar.match(/id: vpnWidget[^]*?\n        \}/)[0];
  assert.match(trigger, /onEntered: .*hostPanel.openVpn\(\)/);
  assert.match(trigger, /onExited: vpnCenter.scheduleClose\(\)/);
  assert.match(trigger, /onClicked: hostPanel.openVpn\(true\)/);
  assert.match(trigger, /openSystemSettings\(hostPanel.screen, "network", "vpn"\)/);
  assert.doesNotMatch(read('NetworkControls.qml') + read('ControlCenter.qml'), /VpnControls|vpnOnly|openVpn/);
  const monitoring = bar.match(/monitoring: Qt.binding\(\(\) => (!!root.vpnTarget[^]*?)\) \}\)/)[1];
  const root = { connectivityTarget: { visible: true } };
  assert.equal(vm.runInNewContext(monitoring, { root }), false);
  root.vpnTarget = { visible: true };
  assert.equal(vm.runInNewContext(monitoring, { root }), true);
});

test('NETWORK-01: choosing a secure nearby network waits for credentials; open networks join directly', () => {
  const handler = read('NetworkControls.qml').match(/id: nearbyList[^]*?onActivated: \{([^]*?)\n      \}/)[1];
  for (const secured of [true, false]) {
    const entry = { name: 'Cafe' };
    const calls = [];
    const controls = { popup: { requestOpen: pin => calls.push(pin), service: {
      wifiNeedsPassphrase: () => secured, connectDiscoveredNetwork: (...args) => calls.push(args)
    } } };
    vm.runInNewContext(handler, { controls, entry });
    assert.deepEqual(calls, secured ? [true] : [true, [entry, '']]);
    assert.equal(controls.joining, secured ? entry : null);
  }
});

test('VPN-01: panel uses the same guarded activation as Network settings', () => {
  assert.match(read('VpnPanel.qml'), /module: "NetworkSettings.qml"[^]*profilesOnly: true/);
  const action = read('NetworkSettings.qml').match(/page.run\("vpn".*/)[0];
  const modelData = { uuid: 'selected', activation: '/active/1', name: 'Duplicate name' };
  const profileSection = {};
  vm.runInNewContext(action, { profileSection, tunnel: { modelData }, page: { run(command, target, feedbackCard) {
    assert.equal(command, 'vpn');
    assert.equal(feedbackCard, profileSection);
    assert.deepEqual({ ...target }, { uuid: 'selected', activation: '/active/1' });
  } } });
});
