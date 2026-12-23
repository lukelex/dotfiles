const { test } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const helper = path.resolve(__dirname, '../scripts/picker-tools.py');

function run(mode, text, env = process.env) {
  return JSON.parse(execFileSync('python3', ['-B', helper, mode], {input: JSON.stringify(text), env}));
}

test('file search encodes paths and skips hidden files', {skip: spawnSync('fd', ['--version']).status !== 0}, t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-files-'));
  t.after(() => fs.rmSync(home, {recursive: true, force: true}));
  fs.writeFileSync(path.join(home, 'Test #1.txt'), '');
  fs.writeFileSync(path.join(home, '.test.txt'), '');
  const {rows} = run('file', 'test', {...process.env, HOME: home});
  assert.equal(rows.length, 1);
  assert.equal(rows[0].url, `file://${home}/Test%20%231.txt`);
  assert.equal(rows[0].parentUrl, `file://${home}`);
  assert.equal(rows[0].icon, 'text-plain');
  fs.mkdirSync(path.join(home, 'test-folder.pdf'));
  fs.writeFileSync(path.join(home, 'test.PDF'), '');
  fs.writeFileSync(path.join(home, 'test.docx'), '');
  fs.writeFileSync(path.join(home, 'test.JPG'), '');
  fs.writeFileSync(path.join(home, 'test.mp3'), '');
  fs.writeFileSync(path.join(home, 'test.mp4'), '');
  const results = run('file', 'test', {...process.env, HOME: home}).rows;
  const icons = Object.fromEntries(results.map(r => [r.name, r.icon]));
  assert.equal(icons['test.JPG'], 'image-jpeg');
  assert.equal(icons['test.mp3'], 'audio-mpeg');
  assert.equal(icons['test.mp4'], 'video-mp4');
  assert.equal(results.find(r => r.name === 'test.JPG').fallbackIcon, 'image-x-generic');
  assert.equal(results.find(r => r.name === 'test.mp3').fallbackIcon, 'audio-x-generic');
  assert.equal(icons['test-folder.pdf'], 'folder');
  assert.equal(icons['test.PDF'], 'application-pdf');
  assert.equal(icons['test.docx'], 'application-vnd.openxmlformats-officedocument.wordprocessingml.document');
});
