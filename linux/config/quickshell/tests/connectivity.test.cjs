const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const source = ['ConnectivityService', 'BluetoothService'].map(name => fs.readFileSync(path.join(__dirname, `../${name}.qml`), 'utf8')).join('\n');
const ConnectionState = { Disconnected: 0, Connecting: 1, Connected: 2 };
const BluetoothAdapterState = { Blocked: 0 };
const NetworkConnectivity = { Unknown: 0, None: 1, Portal: 2, Limited: 3, Full: 4 };
const WifiSecurityType = { Open: 0, Owe: 1, WpaPsk: 2, Wpa2Psk: 3, Sae: 4, Wpa2Eap: 5 };

test('Wi-Fi strength uses qualitative labels while Bluetooth batteries keep percentages', () => {
  const panel = ['ConnectivityCenter', 'NetworkControls', 'BluetoothControls'].map(name => fs.readFileSync(path.join(__dirname, `../${name}.qml`), 'utf8')).join('\n');
  const functions = {};
  for (const name of ['strengthText', 'percentageText']) {
    const match = panel.match(new RegExp(`^( +)function ${name}\\([^]*?\\n\\1\\}`, 'm'));
    assert.ok(match, `Missing QML function ${name}`);
    functions[name] = vm.runInNewContext(`(${match[0]})`);
  }
  for (const [strength, label] of [
    [0, 'Weak'], [0.24, 'Weak'], [0.25, 'Fair'], [0.49, 'Fair'],
    [0.5, 'Good'], [0.74, 'Good'], [0.75, 'Excellent'], [1, 'Excellent'],
  ]) {
    assert.equal(functions.strengthText(strength), label);
  }
  assert.equal(functions.percentageText(0.75), '75%');
  assert.match(panel, /popup\.strengthText\(controls\.popup\.service\.wifiStrength\)/);
  assert.match(panel, /popup\.strengthText\(modelData\.signalStrength\)/);
  assert.match(panel, /popup\.percentageText\(deviceRow\.single\.level\)/);
});

test('Wi-Fi strength colors follow the label thresholds and theme tokens', () => {
  const panel = ['ConnectivityCenter', 'NetworkControls', 'BluetoothControls'].map(name => fs.readFileSync(path.join(__dirname, `../${name}.qml`), 'utf8')).join('\n');
  const controller = {
    controlDownloadIcon: 'green', controlActiveIcon: 'blue',
    controlWarningText: 'amber', urgent: 'red',
  };
  const match = panel.match(/^( +)function strengthColor\([^]*?\n\1\}/m);
  assert.ok(match);
  const strengthColor = vm.runInNewContext(`(${match[0]})`, { popup: { controller } });
  for (const [strength, color] of [
    [0, 'red'], [0.24, 'red'], [0.25, 'amber'], [0.49, 'amber'],
    [0.5, 'blue'], [0.74, 'blue'], [0.75, 'green'], [1, 'green'],
  ]) {
    assert.equal(strengthColor(strength), color);
  }
  const action = fs.readFileSync(path.join(__dirname, '../ConnectivityAction.qml'), 'utf8');
  assert.match(action, /text: action\.qualityText\s+color: action\.qualityColor/);
  assert.match(action, /text: action\.qualityText \? action\.subtitle\.slice\(0, -action\.qualityText\.length\) : action\.subtitle/);
  assert.match(panel, /popup\.strengthColor\(controls\.popup\.service\.wifiStrength\)/);
  assert.match(panel, /modelData && !connecting\s*\? controls\.popup\.strengthColor\(modelData\.signalStrength\)/);
});

const Device = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../BluetoothDevice.js'), 'utf8'), Device);

test('Bluetooth batteries require valid observations and use the configured warning threshold', () => {
  const Design = {};
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../DesignTokens.js'), 'utf8')
    .replace(/^\.pragma library/, ''), Design);
  const match = source.match(/  function lowBattery\([^]*?\n  \}/);
  const low = vm.runInNewContext(`(${match[0]})`, {
    Design,
    batteries: device => Device.batteries({ connected: true, ...device }, null, 0.2),
  });
  for (const battery of [-1, NaN, 1.1, null]) {
    assert.equal(Device.hasBattery({ batteryAvailable: true, battery }), false);
  }
  assert.equal(low({ batteryAvailable: false, battery: 0 }), false);
  assert.equal(low({ batteryAvailable: true, battery: 0.2 }), true);
  assert.equal(low({ batteryAvailable: true, battery: 0.21 }), false);
});

test('Bluetooth retries distinguish pairing failures from transient connection errors', () => {
  assert.equal(Device.connectionFailure('org.bluez.Error.AuthenticationFailed').repair, true);
  assert.match(Device.connectionFailure('org.freedesktop.DBus.Error.NoReply').message, /closer/);
  assert.match(Device.connectionFailure('org.bluez.Error.NotReady').message, /adapter/);
  assert.equal(Device.connectionFailure('org.bluez.Error.Failed').repair, false);
  assert.equal(Device.connectionFailure('Custom driver diagnostic').message, 'Custom driver diagnostic');
});

test('Bluetooth playback follows active app routes independently of the selected roles', () => {
  const device = { address: 'AA:BB:CC:11:22:33', connected: true };
  const output = 'bluez_output.AA_BB_CC_11_22_33.1';
  const other = 'bluez_output.AA_BB_CC_11_22_34.1';
  const audio = { outputs: [{ name: output }], inputs: [], defaultSink: output,
    playbackApplications: [{ name: 'Browser', outputName: other }] };
  const routes = () => Device.routes(device, audio, [device]);
  assert.equal(routes().label, 'Audio output');
  audio.playbackApplications.push({ name: 'Music', outputName: output });
  assert.equal(routes().label, 'Audio output');
  assert.equal(routes().playback, 'Playing · Music');
  audio.defaultSink = other;
  assert.equal(routes().label, '');
  assert.equal(routes().playback, 'Playing · Music');
  audio.playbackApplications = [];
  assert.equal(routes().label, '');
  assert.equal(routes().playback, '');
});

test('audio components replace the aggregate in L/R/Case order without inventing missing levels', () => {
  const device = { connected: true, icon: 'audio-headset', dbusPath: '/org/bluez/hci0/dev_A', batteryAvailable: true, battery: 0.5 };
  const path = device.dbusPath;
  const entries = [{ path, name: 'Headphones', percentage: 0.5, state: 'charging' }];
  const power = { bluetoothBatteries(path) { assert.equal(path, device.dbusPath); return entries; } };
  const details = () => Device.batteries(device, power, 0.15);
  assert.equal(details()[0].charging, true);
  entries.push({ path: path + '/3', name: 'Charging case', percentage: 0.12 },
    { path: path + '/2', name: 'Right earbud', percentage: 0.4 },
    { path: path + '/1', name: 'Left earbud', percentage: 0.6, state: 'charging' });
  assert.equal(details().map(part => part.label).join(), 'L,R,Case');
  assert.equal(details().map(Device.componentIcon).join(), 'earbud,earbud,charging-case');
  assert.equal(details()[0].charging, true);
  assert.equal(details()[2].low, true);
  entries[1].percentage = NaN;
  entries[3].percentage = -1;
  assert.equal(details().map(part => part.label).join(), 'R');
  assert.equal(details()[0].level, 0.4);
  device.connected = false;
  assert.equal(details().length, 0);
});

test('non-audio batteries retain their names and valid zero levels', () => {
  const device = { connected: true, icon: 'input-keyboard', dbusPath: '/keyboard' };
  const power = { bluetoothBatteries: () => [
    { path: '/keyboard/1', name: 'Left half', percentage: 0 },
    { path: '/keyboard/2', name: 'Right half', percentage: 1 },
  ] };
  const parts = Device.batteries(device, power, 0.2);
  assert.equal(parts.map(part => part.label).join(), 'Left half,Right half');
  assert.equal(parts[0].low, true);
  assert.equal(parts[1].low, false);
  assert.equal(Device.componentIcon(parts[0]), 'battery');
  assert.equal(Device.componentIcon({ label: 'Wireless mouse' }), 'mouse');
  assert.equal(Device.componentIcon({ label: 'Mic' }), 'mic');
});

test('Bluetooth prioritizes active routes then defaults, with recent saved devices first', () => {
  const devices = ['a', 'b', 'c', 'd'].map(dbusPath => ({ dbusPath, connected: true }));
  const routes = { a: {}, b: { label: 'Audio output' }, c: { recording: 'Call' }, d: { playback: 'Music' } };
  const ranked = Device.ordered(devices, d => routes[d.dbusPath], []);
  assert.equal(ranked.map(d => d.dbusPath).join(''), 'cdba');
  devices.forEach(d => { d.connected = false });
  const saved = Device.ordered(devices, () => ({}), ['d', 'b']);
  assert.equal(saved.map(d => d.dbusPath).join(''), 'dbac');
  assert.equal(devices.map(d => d.dbusPath).join(''), 'abcd');
});

test('Bluetooth audio mode uses active node metadata and only offers an unambiguous internal microphone', () => {
  const device = { connected: true, address: 'AA:BB:CC:DD:EE:FF' };
  const name = 'bluez_input.AA_BB_CC_DD_EE_FF.0';
  const node = { name, ready: true, properties: { 'api.bluez5.profile': 'headset-head-unit', 'api.bluez5.codec': 'msbc' } };
  const audio = { defaultSource: name, bluetoothNodes: [node], outputs: [], inputs: [{ name }, { name: 'mic', internalMic: true }] };
  const routes = () => Device.routes(device, audio, [device]);
  assert.equal(routes().quality, 'Call mode · mSBC');
  assert.equal(routes().internalMic, 'mic');
  audio.inputs.push({ name: 'mic2', internalMic: true });
  assert.equal(routes().internalMic, '');
  node.ready = false;
  assert.equal(routes().quality, '');
  assert.equal(Device.soundInfo({ 'api.bluez5.profile': 'a2dp-sink' }).text, 'Media · A2DP');
});

test('Bluetooth recording follows the actual microphone and reports mute state', () => {
  const device = { address: 'AA:BB:CC:11:22:33', connected: true };
  const inputName = 'bluez_input.AA_BB_CC_11_22_33.0';
  const audio = { outputs: [], inputs: [{ name: inputName }], defaultSource: 'internal',
    recordingApplications: [{ name: 'Browser', inputName: 'internal' }, { name: 'Call', inputName, muted: true }] };
  const routes = () => Device.routes(device, audio, [device]);
  assert.equal(routes().recording, 'Recording · Call (muted)');
  assert.equal(routes().label, '');
  audio.recordingApplications[1].muted = false;
  assert.equal(routes().recording, 'Recording · Call');
  audio.recordingApplications = [];
  assert.equal(routes().recording, '');
});

test('Bluetooth routes distinguish selected defaults from available devices and reject ambiguous matches', () => {
  const device = { address: 'AA:BB:CC:11:22:33', connected: true };
  const output = 'bluez_output.aa_bb_cc_11_22_33.1';
  const input = 'bluez_source.AA_BB_CC_11_22_33.headset_head_unit';
  const audio = { outputs: [{ name: output }], inputs: [{ name: input }], defaultSink: output, defaultSource: input };
  const routes = () => Device.routes(device, audio, [device]);
  assert.equal(routes().label, 'Audio output · Microphone');
  audio.defaultSource = 'internal';
  assert.equal(routes().label, 'Audio output');
  assert.equal(routes().input, input);
  audio.defaultSink = 'speakers';
  assert.equal(routes().label, '');
  assert.equal(routes().output, output);
  assert.equal(Device.routes(device, audio, [device, { ...device }]).output, undefined);
  audio.outputs.push({ name: output + '2' });
  assert.equal(routes().output, '');
  audio.outputs = [{ name: 'bluez_output.AA_BB_CC_11_22_334.1' }];
  assert.equal(routes().output, '');
  device.connected = false;
  assert.equal(routes().input, undefined);
});

function serviceForTest() {
  const calls = { connect: 0, restart: 0, stop: 0, power: [] };
  Object.defineProperties(calls, {
    ethernetConnect: { value: 0, writable: true },
    ethernetDisconnect: { value: 0, writable: true },
    autoconnect: { value: [], writable: true },
  });
  const network = {
    known: true,
    security: WifiSecurityType.Wpa2Psk,
    connected: false,
    state: ConnectionState.Disconnected,
    connect() { calls.connect++; },
    connectWithPsk(value) { calls.psk = value; },
    forget() { calls.forgot = true; this.known = false; },
    disconnect() { assert.fail('Activation must not disconnect a network'); },
  };
  const adapter = {
    state: BluetoothAdapterState.Blocked,
    get enabled() { return false; },
    set enabled(value) { calls.power.push(['bluetooth', value]); },
  };
  const wiredNetwork = {
    known: true,
    connected: false,
    state: ConnectionState.Disconnected,
    connect() { calls.ethernetConnect++; },
  };
  const wiredDevice = {
    name: 'eth0', nmManaged: true, hasLink: true, network: wiredNetwork,
    networks: { values: [wiredNetwork] },
    connected: true,
    state: ConnectionState.Connected,
    set autoconnect(value) { calls.autoconnect.push(value); },
    disconnect() { calls.ethernetDisconnect++; },
  };
  const service = {
    wifiAvailable: true,
    wifiEnabled: true,
    wifiHardwareEnabled: true,
    wifiAvailable: true,
    bluetoothAvailable: true,
    savedNetworks: [network],
    knownNetworks: [network],
    discoveredNetworks: [],
    wifiDiscoveryEnabled: true,
    wifiRescanSuspended: false,
    _rescanResume: { restart() { calls.rescan = (calls.rescan || 0) + 1; } },
    activeNetwork: { connected: true, disconnect: network.disconnect },
    ethernetAvailable: true,
    ethernetDevice: wiredDevice,
    _wiredDevices: [wiredDevice],
    _wiredNetworks: [wiredNetwork],
    _state: {
      requestedNetwork: null, pending: false, sawConnecting: false,
      wifiError: '', wifiErrorReason: -1, ethernetError: '', bluetoothError: '',
      ethernetPending: false,
    },
    _connectionTimeout: {
      restart() { calls.restart++; },
      stop() { calls.stop++; },
    },
    _ethernetTimeout: { restart() {}, stop() {} },
  };
  // Only extracted JavaScript runs; no QML imports, native radios or real timers.
  const context = vm.createContext({
    service,
    ConnectionState,
    WifiSecurityType,
    NetworkConnectivity,
    ConnectionFailReason: { toString: reason => `Connection failure ${reason}` },
    BluetoothAdapterState,
    Bluetooth: { adapters: { values: [adapter] } },
    Networking: {
      get wifiEnabled() { return service.wifiEnabled; },
      set wifiEnabled(value) { calls.power.push(['wifi', value]); },
    },
  });
  for (const name of ['connectNetwork', 'connectDiscoveredNetwork', 'forgetWifiNetwork', 'wifiNeedsPassphrase', 'wifiCanConnectDiscovered', 'rescanWifi', '_finishConnection', 'setWifiEnabled', 'setEthernetEnabled',
    'setBluetoothEnabled', 'onConnectionFailed', 'onStateChanged', 'finishEthernet', 'reconcileEthernet', 'ethernetStatus', 'internetStatusText']) {
    const match = source.match(new RegExp(`^( +)function ${name}\\([^]*?\\n\\1\\}`, 'm'));
    assert.ok(match, `Missing QML function ${name}`);
    const javascript = match[0].replace(/^[^{]+/, signature =>
      signature.replace(/:\s*\w+/g, ''));
    service[name] = vm.runInContext(`(${javascript})`, context);
  }
  return { service, network, wiredNetwork, wiredDevice, calls };
}

test('Ethernet toggle disables autoconnect and disconnects active adapters', () => {
  const { service, calls } = serviceForTest();
  assert.equal(service.setEthernetEnabled(false), true);
  assert.deepEqual(calls.autoconnect, [false]);
  assert.equal(calls.ethernetDisconnect, 1);
  assert.equal(calls.ethernetConnect, 0);
});

test('saved profiles remain manageable out of range, connect without disconnecting, and forget only when safe', () => {
  const { service, network, calls } = serviceForTest();
  service.savedNetworks = [];
  service.knownNetworks = [network];
  assert.equal(service.connectNetwork(network), true);
  assert.equal(calls.connect, 1);
  service._state.pending = false;
  service._connectionTimeout.stop();
  network.connected = true;
  assert.equal(service.forgetWifiNetwork(network), false);
  network.connected = false;
  assert.equal(service.forgetWifiNetwork(network), true);
  assert.equal(calls.forgot, true);
});

test('discovered Wi-Fi uses native PSK connection and validates security/passphrases and current discovery', () => {
  const { service, calls, network } = serviceForTest();
  network.known = false;
  service.knownNetworks = [];
  service.discoveredNetworks = [network];
  assert.equal(service.connectDiscoveredNetwork(network, 'short'), false);
  assert.match(service._state.wifiError, /8–63/);
  assert.equal(calls.psk, undefined);
  assert.equal(service.connectDiscoveredNetwork(network, 'correct horse'), true);
  assert.equal(calls.psk, 'correct horse');
  assert.equal(service._state.requestedNetwork, network);
  service._finishConnection('');
  network.security = WifiSecurityType.Open;
  assert.equal(service.connectDiscoveredNetwork(network, ''), true);
  assert.equal(calls.psk, 'correct horse');
  assert.equal(calls.connect, 1);
  service._finishConnection('');
  network.security = WifiSecurityType.Owe;
  assert.equal(service.connectDiscoveredNetwork(network, ''), true);
  assert.equal(calls.connect, 2);
  service._finishConnection('');
  service.discoveredNetworks = [];
  assert.equal(service.connectDiscoveredNetwork(network, 'correct horse'), false);
  assert.match(service._state.wifiError, /no longer available/);
});

test('replacement passwords only update an unambiguous saved personal profile', () => {
  const { service, network, calls } = serviceForTest();
  network.security = WifiSecurityType.Wpa2Psk;
  network.nmSettings = [{}, {}];
  assert.equal(service.connectNetwork(network, 'new password'), false);
  network.nmSettings.pop();
  assert.equal(service.connectNetwork(network, 'new password'), true);
  assert.equal(calls.psk, 'new password');
  assert.equal(calls.connect, 0);
});

test('discovered enterprise networks reject personal authentication', () => {
  const { service, network } = serviceForTest();
  for (const security of [WifiSecurityType.Open, WifiSecurityType.Owe, WifiSecurityType.WpaPsk,
    WifiSecurityType.Wpa2Psk, WifiSecurityType.Sae]) {
    network.security = security;
    assert.equal(service.wifiCanConnectDiscovered(network), true);
  }
  network.security = WifiSecurityType.Wpa2Eap;
  assert.equal(service.wifiCanConnectDiscovered(network), false);
  network.known = false;
  service.knownNetworks = [];
  service.discoveredNetworks = [network];
  assert.equal(service.connectDiscoveredNetwork(network, 'password123'), false);
  assert.match(service._state.wifiError, /personal Wi-Fi authentication/);
});

test('rescan explicitly restarts the scanner only while discovery page and radio are active', () => {
  const { service, calls } = serviceForTest();
  service.rescanWifi();
  assert.equal(service.wifiRescanSuspended, true);
  assert.equal(calls.rescan, 1);
  service.wifiRescanSuspended = false;
  service.wifiDiscoveryEnabled = false;
  service.rescanWifi();
  assert.equal(calls.rescan, 1);
  service.wifiDiscoveryEnabled = true;
  service.wifiEnabled = false;
  service.rescanWifi();
  assert.equal(calls.rescan, 1);
});

test('Wi-Fi discovery scanner is enabled only for a visible network panel, explicit discover page or weak suggestions', () => {
  const bar = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');
  assert.match(bar, /wifiScanningEnabled: Qt\.binding\(\(\) => root\.connectivityTarget !== null && root\.connectivityTarget\.visible/);
  assert.match(bar, /wifiDiscoveryEnabled: Qt\.binding\(\(\) => root\.wifiSettingsOpen/);
  assert.match(source, /service\.wifiScanningEnabled \|\| service\.wifiDiscoveryEnabled \|\| service\.wifiSuggestionsEnabled && service\.wifiWeak/);
  assert.match(source, /service\.wifiEnabled && !service\.wifiRescanSuspended/);
});

test('Ethernet toggle enables autoconnect and activates an available profile', () => {
  const { service, wiredDevice, calls } = serviceForTest();
  wiredDevice.connected = false;
  wiredDevice.state = ConnectionState.Disconnected;
  assert.equal(service.setEthernetEnabled(true), true);
  assert.deepEqual(calls.autoconnect, [true]);
  assert.equal(calls.ethernetConnect, 1);
  assert.equal(calls.ethernetDisconnect, 0);
});

test('Ethernet targets one adapter and rejects duplicate requests until confirmed', () => {
  const { service, wiredDevice, calls } = serviceForTest();
  service._wiredDevices.push({ connected: true, set autoconnect(_) { assert.fail('Unrelated adapter changed'); } });
  assert.equal(service.setEthernetEnabled(false, wiredDevice), true);
  assert.equal(service._state.ethernetPending, true);
  assert.equal(service.setEthernetEnabled(false, wiredDevice), false);
  assert.equal(calls.ethernetDisconnect, 1);
  wiredDevice.connected = false;
  wiredDevice.state = ConnectionState.Disconnected;
  service.reconcileEthernet();
  assert.equal(service._state.ethernetPending, false);
  assert.equal(service._state.ethernetError, '');
});

test('Ethernet reports missing cable, failed activation and disappearing devices', () => {
  const { service, wiredDevice } = serviceForTest();
  wiredDevice.connected = false;
  wiredDevice.state = ConnectionState.Disconnected;
  wiredDevice.hasLink = false;
  assert.equal(service.ethernetStatus(wiredDevice), 'Cable unplugged');
  assert.equal(service.setEthernetEnabled(true), false);
  wiredDevice.hasLink = true;
  assert.equal(service.ethernetStatus(wiredDevice), 'Disconnected');
  service.setEthernetEnabled(true);
  assert.equal(service.ethernetStatus(wiredDevice), 'Connecting…');
  wiredDevice.state = ConnectionState.Connecting;
  service.reconcileEthernet();
  wiredDevice.state = ConnectionState.Disconnected;
  service.reconcileEthernet();
  assert.match(service._state.ethernetError, /failed/);
  service.setEthernetEnabled(true);
  service._wiredDevices = [];
  service.reconcileEthernet();
  assert.match(service._state.ethernetError, /disappeared/);
});

test('saved network activation does not disconnect the active network or change power', () => {
  const { service, network, calls } = serviceForTest();
  service._state.wifiError = 'Previous failure';
  service._state.wifiErrorReason = 7;
  assert.equal(service.connectNetwork(network), true);
  assert.equal(calls.connect, 1);
  assert.equal(calls.restart, 1);
  assert.equal(calls.stop, 0);
  assert.deepEqual(calls.power, []);
  assert.equal(service.activeNetwork.connected, true);
  assert.equal(service._state.requestedNetwork, network);
  assert.equal(service._state.pending, true);
  assert.equal(service._state.sawConnecting, false);
  assert.equal(service._state.wifiError, '');
  assert.equal(service._state.wifiErrorReason, -1);
});

test('pending requests reject duplicate and competing activation without altering state', () => {
  const { service, network, calls } = serviceForTest();
  service.connectNetwork(network);
  service._state.wifiError = 'Keep pending error';
  service._state.wifiErrorReason = 7;
  const state = { ...service._state };
  const other = { ...network, connect() { assert.fail('Competing activation'); } };
  service.savedNetworks.push(other);
  for (const requested of [network, other, null]) {
    assert.equal(service.connectNetwork(requested), false);
    assert.deepEqual(service._state, state);
  }
  assert.equal(calls.connect, 1);
  assert.equal(calls.restart, 1);
  assert.equal(calls.stop, 0);
});

for (const scenario of ['unavailable', 'disabled', 'hardware blocked', 'missing', 'not saved', 'unknown']) {
  test(`activation rejects ${scenario} networks without native side effects`, () => {
    const { service, network, calls } = serviceForTest();
    if (scenario === 'unavailable') service.wifiAvailable = false;
    if (scenario === 'disabled') service.wifiEnabled = false;
    if (scenario === 'hardware blocked') service.wifiHardwareEnabled = false;
    if (scenario === 'not saved') service.knownNetworks = [];
    if (scenario === 'unknown') network.known = false;
    service._state.wifiError = 'Previous failure';
    service._state.wifiErrorReason = 7;
    assert.equal(service.connectNetwork(scenario === 'missing' ? null : network), false);
    assert.equal(service._state.wifiError, ['unavailable', 'disabled', 'hardware blocked'].includes(scenario)
      ? 'Wi-Fi is unavailable, disabled or hardware blocked.'
      : 'The saved Wi-Fi network is no longer available.');
    assert.equal(service._state.wifiErrorReason, -1);
    assert.equal(service._state.requestedNetwork, null);
    assert.equal(service._state.pending, false);
    assert.deepEqual(calls, { connect: 0, restart: 0, stop: 0, power: [] });
  });
}

test('already connected networks succeed without activation or a timer', () => {
  const { service, network, calls } = serviceForTest();
  network.connected = true;
  network.state = ConnectionState.Connected;
  assert.equal(service.connectNetwork(network), true);
  assert.equal(service._state.pending, false);
  assert.deepEqual(calls, { connect: 0, restart: 0, stop: 0, power: [] });
});

test('already connecting networks are tracked without activating again', () => {
  const { service, network, calls } = serviceForTest();
  network.state = ConnectionState.Connecting;
  assert.equal(service.connectNetwork(network), true);
  assert.equal(service._state.pending, true);
  assert.equal(service._state.sawConnecting, true);
  assert.equal(calls.connect, 0);
  assert.equal(calls.restart, 1);
});

test('async state changes keep the request pending until connection succeeds', async () => {
  const { service, network, calls } = serviceForTest();
  service.connectNetwork(network);
  await Promise.resolve();
  service.onStateChanged();
  assert.equal(service._state.pending, true);
  network.state = ConnectionState.Connecting;
  service.onStateChanged();
  assert.equal(service._state.sawConnecting, true);
  assert.equal(service._state.pending, true);
  assert.equal(calls.stop, 0);
  network.state = ConnectionState.Connected;
  service.onStateChanged();
  assert.equal(service._state.pending, false);
  assert.equal(service._state.wifiError, '');
  assert.equal(service._state.wifiErrorReason, -1);
  assert.equal(calls.stop, 1);
});

test('async failure preserves its reason through later state notifications and resets on retry', async () => {
  const { service, network, calls } = serviceForTest();
  service.connectNetwork(network);
  await Promise.resolve();
  service.onConnectionFailed(7);
  assert.equal(service._state.pending, false);
  assert.equal(service._state.wifiError, 'Connection failure 7');
  assert.equal(service._state.failedNetwork, network);
  assert.equal(service._state.wifiErrorReason, 7);
  for (const state of [ConnectionState.Disconnected, ConnectionState.Connected]) {
    network.state = state;
    service.onStateChanged();
    assert.equal(service._state.wifiError, 'Connection failure 7');
    assert.equal(service._state.wifiErrorReason, 7);
  }
  assert.equal(calls.stop, 1);
  network.state = ConnectionState.Disconnected;
  assert.equal(service.connectNetwork(network), true);
  assert.equal(service._state.wifiError, '');
  assert.equal(service._state.wifiErrorReason, -1);
  assert.equal(calls.connect, 2);
});

test('disconnecting after a connecting state finishes with an error', () => {
  const { service, network, calls } = serviceForTest();
  service.connectNetwork(network);
  network.state = ConnectionState.Connecting;
  service.onStateChanged();
  network.state = ConnectionState.Disconnected;
  service.onStateChanged();
  assert.equal(service._state.pending, false);
  assert.equal(service._state.wifiError, 'Wi-Fi connection ended before it was established.');
  assert.equal(service._state.wifiErrorReason, -1);
  assert.equal(calls.stop, 1);
});

test('synchronous activation exceptions finish the request and stop its timer', () => {
  const { service, network, calls } = serviceForTest();
  network.connect = () => { throw new Error('Activation rejected'); };
  assert.equal(service.connectNetwork(network), false);
  assert.equal(service._state.pending, false);
  assert.equal(service._state.wifiError, 'Error: Activation rejected');
  assert.equal(service._state.wifiErrorReason, -1);
  assert.equal(calls.restart, 1);
  assert.equal(calls.stop, 1);
});

test('hardware blocked Wi-Fi cannot be powered on', () => {
  const { service, calls } = serviceForTest();
  service.wifiHardwareEnabled = false;
  service._state.wifiErrorReason = 7;
  assert.equal(service.setWifiEnabled(true), false);
  assert.equal(service._state.wifiError, 'Wi-Fi is hardware blocked.');
  assert.equal(service._state.wifiErrorReason, -1);
  assert.deepEqual(calls.power, []);
});

test('blocked Bluetooth adapters cannot be powered on', () => {
  const { service, calls } = serviceForTest();
  assert.equal(service.setBluetoothEnabled(true), false);
  assert.equal(service.bluetoothError, 'A Bluetooth adapter is blocked.');
  assert.deepEqual(calls.power, []);
});

test('internet status distinguishes link-only, portal and unavailable checks', () => {
  const { service } = serviceForTest();
  assert.equal(service.internetStatusText(true, NetworkConnectivity.Full), 'Internet available');
  assert.equal(service.internetStatusText(true, NetworkConnectivity.Portal), 'Sign-in required');
  assert.equal(service.internetStatusText(true, NetworkConnectivity.Limited), 'Local network only');
  assert.equal(service.internetStatusText(true, NetworkConnectivity.None), 'No internet connection');
  assert.equal(service.internetStatusText(true, NetworkConnectivity.Unknown), 'Internet status unknown');
  assert.equal(service.internetStatusText(false, NetworkConnectivity.None), 'Internet status unknown');
  assert.equal(service.internetStatusText(false, NetworkConnectivity.Full), 'Internet status unknown');
});
