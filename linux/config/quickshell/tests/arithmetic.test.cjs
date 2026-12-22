const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const math = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../plugins/Arithmetic.js'), 'utf8')
  .replace(/^\.pragma library\s*/, ''), math);

test('calculator respects precedence, signs and right-associative powers', () => {
  for (const [input, expected] of [
    ['2 + 3 * 4', '14'], ['(125 + 75) * 1.15', '230'], ['2^3^2', '512'],
    ['-2^2', '-4'], ['(-2)^2', '4'], ['2^-2', '0.25'], ['8/2/2', '2'],
    ['1 - -3', '4'], ['.5 × 6 ÷ 3', '1'], ['0.1 + 0.2', '0.3'], ['4−4', '0'],
    ['1e-7 * 1e7', '1'], ['9007199254740991', '9007199254740991'],
    ['sqrt(abs(-16))', '4'], ['round(pi) + floor(e) + ceil(.2)', '6'],
  ]) assert.equal(math.evaluate(input).value, expected, input);
});

test('partial input has no actionable value or error', () => {
  for (const input of ['', '(', '.', '1 *', '(2 + 3', '1e-', 'sqr', 'sqrt', 'sqrt(', 'p', '-'])
    assert.equal(Object.keys(math.evaluate(input)).length, 0, input);
});

test('invalid, non-finite and expensive expressions are rejected', () => {
  for (const input of ['1/0', 'sqrt(-1)', '(-1)^.5', '2^1024', '1e999', '2 3', '()', '2)', '1..2',
    'constructor(1)', 'Math.random()', '1; true', 'foo = 4', '('.repeat(70), '1'.repeat(513)]) {
    const result = math.evaluate(input);
    assert.ok(result.error, input);
    assert.equal(result.value, undefined);
  }
});
