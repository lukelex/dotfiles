const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const serviceSource = fs.readFileSync(path.join(__dirname, '..', 'AudioService.qml'), 'utf8');
const barSource = fs.readFileSync(path.join(__dirname, '..', 'Bar.qml'), 'utf8');
const switchSource = fs.readFileSync(path.join(__dirname, '..', 'scripts', 'audio-switch'), 'utf8');

function loadFunction(name, globals) {
  const match = serviceSource.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  assert.ok(match, `Missing AudioService function ${name}`);
  return vm.runInNewContext(`(${match[0]})`, globals);
}

function loadBarFunction(name, globals) {
  const match = barSource.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  assert.ok(match, `Missing Bar function ${name}`);
  return vm.runInNewContext(`(${match[0]})`, globals);
}

test('bar audio volume and mute state use the live PipeWire default sink', () => {
  assert.doesNotMatch(barSource, /import Quickshell\.Services\.Pipewire/);
  assert.match(serviceSource, /PwObjectTracker \{\n\s+objects: \[service\.defaultAudioSink, service\.defaultMicrophone\]/);
  assert.match(barSource, /readonly property real audioVolume: root\.audioAvailable \? root\.defaultAudioSink\.audio\.volume \* 100 : 0/);
  assert.doesNotMatch(barSource, /id: audioStatus|interval: 1000[\s\S]{0,100}audioStatus/);

});

test('bar describes the current output and distinguishes silence, mute and missing levels', () => {
  const service = {};
  service.friendlyDescription = loadFunction('friendlyDescription', {});
  service.outputDescription = loadFunction('outputDescription', { service });
  const root = { audioService: service, audioAvailable: true, audioMuted: false, audioVolume: 0,
    defaultAudioSink: { name: 'usb-Audeze_Maxwell' } };
  const summary = loadBarFunction('audioOutputSummary', { root });
  assert.equal(summary(), 'Maxwell headphones · 0%');
  root.audioMuted = true;
  root.audioVolume = 42.6;
  assert.equal(summary(), 'Maxwell headphones · Muted · 43%');
  root.defaultAudioSink = { name: 'speaker', description: 'Desk speakers' };
  root.audioMuted = false;
  root.audioVolume = 115;
  assert.equal(summary(), 'Desk speakers · 115%');
  for (const value of [NaN, -1, Infinity]) {
    root.audioVolume = value;
    assert.equal(summary(), 'Desk speakers · Volume unavailable');
  }
  root.audioAvailable = false;
  root.defaultAudioSink = null;
  assert.equal(summary(), 'Output unavailable');
});

test('playback groups active streams by app and actual destination', () => {
  const collect = loadFunction('collectPlaybackApplications', {
    PwLinkState: { Active: 1 },
    service: { outputs: [{ name: 'usb', description: 'Headset' }] },
  });
  const link = (name, state = 1, ready = true) => ({
    state, source: { ready, properties: { 'application.name': 'Browser' } },
    target: { ready: true, name, description: 'Display' },
  });
  const routes = collect([link('usb'), link('usb'), link('hdmi'), link('idle', 0), link('new', 1, false)]);
  assert.deepEqual(Array.from(routes, app => [app.name, app.outputDescription]),
    [['Browser', 'Display'], ['Browser', 'Headset']]);
});

function adjustmentState() {
  const timer = () => ({ running: false, start() { this.running = true; }, restart() { this.running = true; }, stop() { this.running = false; } });
  const globals = {
    audioApplyTimer: timer(), microphoneApplyTimer: timer(),
    audioFeedbackTimeout: timer(), microphoneFeedbackTimeout: timer(),
  };
  const node = () => ({ name: 'device', ready: true, audio: { volume: 0.5, muted: false } });
  const root = globals.root = {
    audioAvailable: true, microphoneAvailable: true,
    defaultAudioSink: node(), defaultMicrophone: node(),
    pendingAudioVolume: -1, pendingMicrophoneVolume: -1,
    audioFeedbackVolume: -1, microphoneFeedbackVolume: -1,
    audioFeedbackMute: -1, microphoneFeedbackMute: -1,
    notificationService: { showOsd: (...args) => { root.osd = args; } },
    icon: name => name, audioIcon: () => 'volume-2',
  };
  for (const name of ['setAudioVolume', 'setMicrophoneVolume', 'applyAudioVolume', 'applyMicrophoneVolume', 'cancelAudioAdjustment', 'confirmAudioAdjustment', 'toggleAudio', 'toggleMicrophone'])
    root[name] = loadBarFunction(name, globals);
  return root;
}

for (const microphone of [false, true]) {
  const label = microphone ? 'microphone' : 'output';
  const set = microphone ? 'setMicrophoneVolume' : 'setAudioVolume';
  const apply = microphone ? 'applyMicrophoneVolume' : 'applyAudioVolume';
  const current = microphone ? 'defaultMicrophone' : 'defaultAudioSink';

  test(`${label} slider coalesces drag updates against its captured node`, () => {
    const root = adjustmentState();
    root[set](65);
    root[set](70);
    root[set](85);
    assert.equal(root[current].audio.volume, 0.5);
    assert.equal(root.osd, undefined);
    root[apply]();
    assert.equal(root[current].audio.volume, 0.85);
    assert.deepEqual(root.osd, [microphone ? 'Microphone' : 'Volume', 85, microphone ? 'mic' : 'volume-2']);
  });

  test(`${label} queued adjustment cannot affect a replacement with the same name`, () => {
    const root = adjustmentState();
    const oldNode = root[current];
    root[set](85);
    root[current] = { name: oldNode.name, ready: true, audio: { volume: 0.2, muted: false } };
    root[apply]();
    assert.equal(root[current].audio.volume, 0.2);
    assert.equal(oldNode.audio.volume, 0.5);
    assert.equal(root.osd, undefined);
  });

  test(`${label} queued adjustment is discarded when the device disappears`, () => {
    const root = adjustmentState();
    const oldNode = root[current];
    root[set](85);
    root[current] = null;
    root[microphone ? 'microphoneAvailable' : 'audioAvailable'] = false;
    root[apply]();
    assert.equal(oldNode.audio.volume, 0.5);
    assert.equal(root[microphone ? 'pendingMicrophoneVolume' : 'pendingAudioVolume'], -1);
  });

  test(`${label} feedback waits until the backend reflects the adjustment`, () => {
    const root = adjustmentState();
    let volume = 0.5;
    Object.defineProperty(root[current].audio, 'volume', { get: () => volume, set() {} });
    root[set](85);
    root[apply]();
    assert.equal(root.osd, undefined);
    volume = 0.85;
    root.confirmAudioAdjustment(microphone);
    assert.equal(root.osd[1], 85);
  });
}

test('fallback watches native defaults; the resident channel owns Rust refreshes', () => {
  assert.match(serviceSource, /import Quickshell\.Services\.Pipewire/);
  for (const kind of ['Sink', 'Source']) {
    const handler = serviceSource.split(`function onDefaultAudio${kind}Changed() {`)[1].split('}')[0];
    assert.match(handler, /if \(!service\.rust && \(service\.activePanels > 0 \|\| service\.mixerSettingsActive\)\)\s+service\.refresh\(true\)/);
  }
  const requests = [];
  const service = { rust: true, mixerSettingsActive: false };
  const refresh = loadFunction('refresh', { service, channel: { request(data) { requests.push(data); return true; } } });
  refresh();
  service.mixerSettingsActive = true;
  refresh();
  assert.deepEqual(requests.map(r => [r.op, r.mixer]), [['refresh', false], ['refresh', true]]);
});

test('only a switch response can confirm the pending target and report partial migration', () => {
  const service = serviceState({ pendingSink: 'usb', _switchKind: 'sink', outputSelectionTimeout: { stop() {} } });
  const globals = { service, setOutputProcess: { running: false } };
  service.finishSwitch = loadFunction('finishSwitch', globals);
  service._accept = loadFunction('_accept', globals);
  const receive = loadFunction('receive', globals);
  const devices = JSON.parse(audioPayload([{ name: 'usb' }], 'usb'));
  receive({ devices });
  assert.equal(service.pendingSink, 'usb');
  receive({ devices, switch: 2 });
  assert.equal(service.pendingSink, '');
  assert.match(service.error, /some applications could not be moved/);
});

test('subscription snapshots cannot acknowledge a pending mixer edit', () => {
  const replies = [];
  const mixer = { active: true, pendingTarget: 'a', finishAction(...args) { replies.push(args); } };
  const receive = loadFunction('receive', { service: { mixer } });
  receive({ mixer: {} });
  assert.equal(replies.length, 0);
  receive({ changed: false, error: 'stale target' });
  assert.deepEqual(replies, [[undefined, true, 'stale target']]);
});

function serviceState(overrides = {}) {
  const service = {
    outputs: [],
    inputs: [],
    defaultSink: '',
    defaultSource: '',
    pendingSink: '',
    pendingSource: '',
    error: '',
    loaded: false,
    _readSucceeded: false,
    _selectionWarning: '',
    microphoneNodes: [],
    outputSelectionTimeout: { stop() {}, restart() {} },
    inputSelectionTimeout: { stop() {}, restart() {} },
    outputIcon: loadFunction('outputIcon', {}),
    inputIcon: loadFunction('inputIcon', {}),
    get busy() { return this.pendingSink !== '' || this.pendingSource !== ''; },
    ...overrides,
  };
  service.friendlyDescription = loadFunction('friendlyDescription', {});
  service.inputDescription = loadFunction('inputDescription', { service });
  service.outputDescription = loadFunction('outputDescription', { service });
  return service;
}

function audioPayload(sinks, defaultSink, sources = [], defaultSource = '') {
  return JSON.stringify({ outputs: sinks, inputs: sources,
    defaults: { default_sink_name: defaultSink, default_source_name: defaultSource } });
}

test('output discovery parses every sink and confirms the selected default', () => {
  let timeoutStopped = false;
  const service = serviceState({
    pendingSink: 'sink-b',
    outputSelectionTimeout: { stop() { timeoutStopped = true; }, restart() {} },
  });
  const accept = loadFunction('_accept', {
    service,
    setOutputProcess: { running: false },
    setInputProcess: { running: false },
  });

  accept(audioPayload([
    { name: 'sink-b', description: 'USB Headphones' },
    { name: 'sink-a', description: 'Built-in Audio' },
  ], 'sink-b'));

  assert.deepEqual([...service.outputs.map(output => output.name)], ['sink-a', 'sink-b']);
  assert.equal(service.defaultSink, 'sink-b');
  assert.equal(service.pendingSink, '');
  assert.equal(service.loaded, true);
  assert.equal(service._readSucceeded, true);
  assert.equal(timeoutStopped, true);
});

test('output discovery leaves existing devices intact when the response is malformed', () => {
  const oldOutputs = [{ name: 'sink-a', description: 'Built-in Audio' }];
  const service = serviceState({ outputs: oldOutputs });
  loadFunction('_accept', {
    service,
    setOutputProcess: { running: false },
    setInputProcess: { running: false },
  })('not-json');

  assert.equal(service.outputs, oldOutputs);
  assert.equal(service._readSucceeded, false);
  assert.equal(service.error, 'Audio devices are unavailable.');
});

test('default confirmation preserves a partial stream migration warning', () => {
  const service = serviceState({
    pendingSink: 'sink-b',
    _selectionWarning: 'Some applications could not be moved.',
  });
  loadFunction('_accept', {
    service,
    setOutputProcess: { running: false },
    setInputProcess: { running: false },
  })(audioPayload([{ name: 'sink-b', description: 'Speakers' }], 'sink-b'));
  assert.equal(service.pendingSink, '');
  assert.equal(service.error, service._selectionWarning);
  assert.equal(service.errorTarget, 'sink');
});

test('failed input and output switches identify the affected picker', () => {
  for (const kind of ['source', 'sink']) {
    const service = serviceState({ _switchKind: kind });
    loadFunction('finishSwitch', { service })(1);
    assert.equal(service.errorTarget, kind);
    assert.match(service.error, /Could not switch/);
  }
});

test('an absent microphone does not hide outputs, but incomplete defaults cannot confirm a switch', () => {
  const service = serviceState();
  const accept = loadFunction('_accept', { service, setOutputProcess: { running: false } });
  const outputs = [{ name: 'speaker' }, { name: 'headphones' }];
  accept(audioPayload(outputs, 'speaker', [], null));
  assert.equal(service.defaultSink, 'speaker');
  assert.equal(service.defaultSource, '');
  service.pendingSink = 'headphones';
  accept(audioPayload(outputs, 'headphones', [], {}));
  assert.equal(service.defaultSink, 'speaker');
  assert.equal(service.pendingSink, 'headphones');
  assert.ok(service.error);
});

test('stale default names cannot confirm disconnected devices or system audio as a microphone', () => {
  for (const pending of ['pendingSink', 'pendingSource']) {
    const service = serviceState({ [pending]: 'gone' });
    const accept = loadFunction('_accept', {
      service, setOutputProcess: { running: false }, setInputProcess: { running: false },
    });
    accept(audioPayload([], 'gone', [{ name: 'gone', monitor_of_sink: 0 },
      { name: 'mic', monitor_of_sink: 4294967295 }], 'gone'));
    assert.deepEqual([...service.inputs.map(input => input.name)], ['mic']);
    assert.equal(service[pending], '');
    assert.match(service.error, /no longer available/);
  }
});

test('input discovery excludes monitor sources and labels the active mic port', () => {
  const service = serviceState();
  loadFunction('_accept', {
    service,
    setOutputProcess: { running: false },
    setInputProcess: { running: false },
  })(audioPayload([], '', [
    {
      name: 'alsa_output.pci.monitor',
      description: 'Monitor of speakers',
      properties: { 'device.class': 'monitor', 'media.class': 'Audio/Sink' },
    },
    {
      name: 'alsa_input.internal',
      description: 'Built-in Audio Analog Stereo',
      properties: { 'media.class': 'Audio/Source' },
      ports: [{ name: 'mic', description: 'Internal Microphone', type: 'Mic' }],
      active_port: 'mic',
    },
  ], 'alsa_input.internal'));

  assert.deepEqual([...service.inputs.map(input => input.name)], ['alsa_input.internal']);
  assert.match(service.inputs[0].description, /Internal Microphone/);
  assert.equal(service.inputs[0].iconName, 'mic');
  assert.equal(service.defaultSource, 'alsa_input.internal');
});

test('a fresh device read absorbs older events but still follows up on changes during the read', () => {
  const queuedRefresh = { running: true, stop() { this.running = false; }, restart() { this.running = true; } };
  const service = serviceState({ queuedRefresh });
  const globals = { service, queuedRefresh, listOutputsProcess: { running: false } };
  const refresh = loadFunction('refresh', globals);
  const finish = loadFunction('_finishRefresh', globals);
  refresh(true);
  assert.equal(queuedRefresh.running, false);
  refresh(true);
  service._readSucceeded = true;
  finish(0);
  assert.equal(queuedRefresh.running, true);
  refresh(true);
  service._readSucceeded = true;
  finish(0);
  assert.equal(queuedRefresh.running, false);
});

test('output polling remains active only for open panels', () => {
  const service = serviceState({ activePanels: 0 });
  const panelOpened = loadFunction('panelOpened', { service });
  const panelClosed = loadFunction('panelClosed', { service });

  panelOpened();
  panelOpened();
  assert.equal(service.activePanels, 2);
  panelClosed();
  panelClosed();
  panelClosed();
  assert.equal(service.activePanels, 0);
});

test('output icons distinguish Bluetooth, display, headphones, USB, and built-in audio', () => {
  const outputIcon = loadFunction('outputIcon', {});

  assert.equal(outputIcon({ name: 'bluez_output.headphones', properties: { 'device.bus': 'bluetooth' } }), 'bluetooth');
  assert.equal(outputIcon({ name: 'alsa_output.hdmi-stereo', description: 'HDMI Stereo' }), 'monitor');
  assert.equal(outputIcon({ description: 'Wired Headphones' }), 'headphones');
  assert.equal(outputIcon({ name: 'alsa_output.usb-audio', properties: { 'device.bus': 'usb' } }), 'usb');
  assert.equal(outputIcon({ name: 'alsa_output.pci-analog-stereo' }), 'speaker');
});

test('input icons distinguish Bluetooth, headset, USB, and built-in microphones', () => {
  const inputIcon = loadFunction('inputIcon', {});

  assert.equal(inputIcon({ name: 'bluez_input.headset', properties: { 'device.bus': 'bluetooth' } }), 'bluetooth');
  assert.equal(inputIcon({ description: 'USB Gaming Headset' }), 'headphones');
  assert.equal(inputIcon({ name: 'alsa_input.usb-microphone', properties: { 'device.bus': 'usb' } }), 'usb');
  assert.equal(inputIcon({ name: 'alsa_input.pci-internal' }), 'mic');
});

test('sink selection rejects stale, current, and competing requests', () => {
  const service = serviceState({
    outputs: [{ name: 'sink-a' }, { name: 'sink-b' }],
    defaultSink: 'sink-a',
  });
  const process = { running: false };
  const timeout = { restart() { this.restarted = true; }, stop() {} };
  service.outputSelectionTimeout = timeout;
  const setDefaultSink = loadFunction('setDefaultSink', { service, setOutputProcess: process });

  setDefaultSink('missing');
  setDefaultSink('sink-a');
  assert.equal(service.pendingSink, '');

  setDefaultSink('sink-b');
  assert.equal(service.pendingSink, 'sink-b');
  assert.equal(service._requestedSink, 'sink-b');
  assert.equal(process.running, true);
  assert.equal(timeout.restarted, true);

  setDefaultSink('sink-a');
  assert.equal(service.pendingSink, 'sink-b');
});

test('source selection validates devices and tracks pending state', () => {
  const service = serviceState({
    inputs: [{ name: 'mic-internal' }, { name: 'mic-usb' }],
    defaultSource: 'mic-internal',
  });
  const process = { running: false };
  const timeout = { restart() { this.restarted = true; }, stop() {} };
  service.inputSelectionTimeout = timeout;
  const setDefaultSource = loadFunction('setDefaultSource', { service, setInputProcess: process, muteIntent: { initialized: false } });

  setDefaultSource('missing');
  setDefaultSource('mic-internal');
  assert.equal(service.pendingSource, '');

  setDefaultSource('mic-usb');
  assert.equal(service.pendingSource, 'mic-usb');
  assert.equal(service._requestedSource, 'mic-usb');
  assert.equal(process.running, true);
  assert.equal(timeout.restarted, true);
});

test('changing the output also migrates existing playback streams', () => {
  assert.match(serviceSource, /shellPath\("scripts\/audio-switch"\), "sink"/);
  assert.match(switchSource, /sink\) default=sink; streams=sink-inputs; move=sink-input/);
});

test('changing the input also migrates existing capture streams', () => {
  assert.match(serviceSource, /shellPath\("scripts\/audio-switch"\), "source"/);
  assert.match(switchSource, /source\) default=source; streams=source-outputs; move=source-output/);
});
