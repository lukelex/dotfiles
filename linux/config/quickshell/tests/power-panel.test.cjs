const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const read = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
const service = read('PowerService.qml');
function method(name, context) {
  const source = service.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0];
  return vm.runInNewContext(`(${source})`, context);
}

test('firmware buttons select exactly the requested supported profile and wait for confirmation', () => {
  const state = {
    nativePowerProfilesAvailable: false, powerProfileAvailable: true, powerProfile: 'balanced',
    firmwareChoices: ['low-power', 'balanced', 'performance'], requestedProfile: '', firmwareSet: {},
  };
  const select = method('selectProfile', state);
  select('balanced');
  select('power-saver');
  assert.equal(state.firmwareSet.running, undefined);
  select('low-power');
  select('performance');
  assert.equal(state.firmwareSet.running, true);
  assert.equal(state.requestedProfile, 'low-power');
  assert.equal(state.powerProfile, 'balanced');
});

test('charging changes capture the device and ignore unsupported, unchanged or busy requests', () => {
  const state = { batteryAvailable: true, panelBusy: false, panelData: {}, panelProbe: {} };
  const change = method('setChargeLimit', state);
  change(true);
  state.panelData = { device: 'first', limited: false };
  change(false);
  assert.equal(state.panelProbe.running, undefined);
  change(true);
  state.panelBusy = true;
  state.panelData = { device: 'second', limited: true };
  change(false);
  assert.equal(state.limitRequest.device, 'first');
  assert.equal(state.limitRequest.limited, true);
});

test('Power settings and the panel share profile buttons, charging limits and history', () => {
  for (const file of ['SystemSettings.qml', 'PowerControls.qml']) {
    const source = read(file);
    for (const component of ['PowerProfilesEditor', 'ChargeLimitEditor', 'BatteryHistory'])
      assert.ok(source.includes(`${component} {`));
  }
  assert.doesNotMatch(read('PowerProfilesEditor.qml'), /cyclePowerProfile/);
  assert.doesNotMatch(read('PowerControls.qml'), /keepAwake/);
  assert.match(read('ControlCenter.qml'), /keepAwake/);
});
