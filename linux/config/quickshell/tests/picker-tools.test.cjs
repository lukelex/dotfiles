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

test('Base64 round trips Unicode and rejects malformed and binary text', () => {
  const text = '你好\nhello!';
  const encoded = run('base64', 'encode ' + text).rows[0].name;
  assert.equal(run('base64', encoded).rows[0].name, text);
  assert.ok(run('base64', 'decode !!!').error);
  assert.ok(run('base64', 'decode /w==').error);
});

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

test('dictionary meanings and language pairs use bounded requests', () => {
  execFileSync('python3', ['-B', '-c', `
import runpy, sys
tools = runpy.run_path(sys.argv[1])
def fetch(url):
  if 'dictionaryapi.dev' in url:
    return [dict(word='test', meanings=[dict(partOfSpeech='noun', definitions=[dict(definition='Trial')])])]
  assert 'langpair=en%7Cpt' in url and 'q=a+%26+b' in url
  return dict(responseStatus=200, responseData=dict(translatedText='a e b'))
tools['definitions'].__globals__['fetch'] = fetch
assert tools['definitions']('test')[0]['name'] == 'Trial'
assert tools['translation']('en pt a & b')[0]['name'] == 'a e b'
`, helper]);
  assert.ok(run('tr', 'en pt ' + 'é'.repeat(251)).error);
});
