const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');

const root = path.resolve(__dirname, '../../../..');
const config = path.join(root, 'linux/config');
const units = new Map();
for (const file of fs.readdirSync(config, { recursive: true })) {
  if (!/\.(service|timer|target)$/.test(file)) continue;
  const name = path.basename(file);
  assert(!units.has(name), `duplicate unit: ${name}`);
  units.set(name, { file, text: fs.readFileSync(path.join(config, file), 'utf8') });
}

test('desktop profile links user units at their canonical names', () => {
  const manifest = JSON.parse(execFileSync('linux/install/yq', ['-o=json', '.', 'linux/packages.yaml'], { cwd: root }));
  const links = new Set([
    ...manifest.resources.configs.filter(c => c.profiles?.includes('desktop')).map(c => `${c.source}:${c.target}`),
    ...Object.values(manifest.profiles.desktop.packages).flatMap(group =>
      Object.values(group).flatMap(pkg => pkg?.configs ?? [])),
  ]);
  for (const [name, { file }] of units) {
    // Settings links these only when the user opts into scheduled checks.
    if (/^system-settings\/quickshell-updates\.(service|timer)$/.test(file)) continue;
    assert(links.has(`linux/config/${file}:$XDG_CONFIG_HOME/systemd/user/${name}`), file);
  }
});

for (const [name, { text }] of units) {
  test(`${name} follows user service policy`, () => {
    assert.doesNotMatch(text, /^\s*(After|Before|Requires|Wants|BindsTo|PartOf|WantedBy)\s*=.*\b(graphical|multi-user|network-online|network)\.target\b/m);
    assert.doesNotMatch(text, /^\s*EnvironmentFile\s*=.*variables\.env/m);
    if (name.endsWith('.timer')) {
      assert(units.has(text.match(/^Unit=(.+)$/m)?.[1] ?? name.replace(/\.timer$/, '.service')));
      if (/^Persistent=(true|yes|1)$/m.test(text)) assert.match(text, /^OnCalendar=/m);
    }
    if (name.endsWith('.service') && !/^Type=oneshot$/m.test(text) && !/^RuntimeMaxSec=/m.test(text)) {
      assert.match(text, /^Restart=(no|always|on-failure|on-abnormal|on-watchdog|on-abort|on-success)$/m);
      if (!/^Restart=no$/m.test(text)) assert.match(text, /^RestartSec=/m);
    }
    for (const [, group] of text.matchAll(/^(?:PartOf|WantedBy)=(dotfiles-\S+\.target)$/gm)) {
      assert(units.has(group), group);
      const anchor = name === 'quickshell.service' && text.includes(`--no-block start ${group}`);
      assert(text.includes(`PartOf=${group}`) && (anchor || text.includes(`WantedBy=${group}`)), group);
    }
  });
}

test('the display group follows Quickshell and excludes lock and idle', () => {
  const desktop = units.get('dotfiles-desktop.target').text;
  const shell = units.get('quickshell.service').text;
  assert.match(shell, /^ExecCondition=.*quickshell --session-check$/m);
  assert.match(shell, /^ExecStartPost=-?\/usr\/bin\/systemctl --user --no-block start dotfiles-desktop\.target$/m);
  assert.doesNotMatch(shell, /^(Wants|Requires)=.*dotfiles-desktop\.target/m);
  assert.match(desktop, /^BindsTo=quickshell\.service$/m);
  assert.match(desktop, /^After=quickshell\.service$/m);
  assert.doesNotMatch(desktop, /WantedBy=|dotfiles-(idle|lock)/);
  for (const name of ['quickshell.service', 'gammastep.service', 'dotfiles-notifications.target']) {
    assert.match(units.get(name).text, /^PartOf=dotfiles-desktop\.target$/m);
    assert.doesNotMatch(units.get(name).text, /^WantedBy=default\.target$/m);
  }
  for (const name of ['dotfiles-idle.service', 'dotfiles-lock.service']) {
    assert.doesNotMatch(units.get(name).text, /dotfiles-desktop\.target/);
  }
});

test('systemd validates the complete user unit set without installing it', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'user-units-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const [name, { text }] of units) {
    fs.writeFileSync(path.join(dir, name), text.replaceAll('%h/dotfiles/', `${root}/`));
  }
  execFileSync('systemd-analyze', ['--user', 'verify', '--man=no', '--recursive-errors=no',
    ...Array.from(units.keys(), name => path.join(dir, name))], {
    env: { ...process.env, XDG_RUNTIME_DIR: dir, SYSTEMD_UNIT_PATH: `${dir}:/usr/lib/systemd/user` },
  });
});
