// The definition of a guided set-up (src/setup/definition.ts): what is good, and what is wrong in words.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {readDefinition} from '../src/setup/definition.js';
import {example, step} from './setup-fixture.js';

const faults = (d: unknown): string[] => {
  const r = readDefinition(d);
  return r.ok ? [] : r.faults.map((f) => `${f.at} | ${f.say}`);
};

test('the example definition is good, and gets its defaults', () => {
  const r = readDefinition(example());
  assert.ok(r.ok);
  assert.equal(r.def.steps.length, 4);
  assert.equal(r.def.steps[0]?.field?.secret, false);
  assert.equal(r.def.steps[1]?.field?.secret, true);
  assert.equal(r.def.steps[1]?.check?.give, 'stdin');
});

test('a field is a secret when the definition does not say it', () => {
  const d = example();
  delete step(d, 1).field.secret;
  delete step(d, 1).do[1];
  d.steps = [step(d, 1)];
  d.steps[0].do = [{text: 'Copy it.'}];
  const r = readDefinition(d);
  assert.ok(r.ok, JSON.stringify(r));
  assert.equal(r.def.steps[0]?.field?.secret, true);
});

test('each fault names its place and says what is wrong', () => {
  const cases: [string, (d: any) => void, RegExp][] = [
    ['no title', (d) => { delete d.title; }, /^\. \| "title" is missing/],
    ['no steps', (d) => { d.steps = []; }, /^\.steps \| a set-up needs at least one step/],
    ['an unknown word', (d) => { step(d, 1).filed = {}; }, /^\.steps\[0\]\.filed \| step 1 \(Application\): "filed" is not known/],
    ['a script address', (d) => { step(d, 1).do[0].open.url = 'javascript:alert(1)'; }, /step 1 \(Application\), instruction 1: the address must start with https:\/\/ or http:\/\//],
    ['a file address', (d) => { step(d, 1).do[0].open.url = 'file:///etc/passwd'; }, /must start with https/],
    ['an address with a password', (d) => { step(d, 1).do[0].open.url = 'https://a:b@example.test/'; }, /name or a password/],
    ['a value in the host', (d) => { step(d, 2).do[0].open.url = 'https://{app_id}.example.test/'; }, /only in the path/],
    ['a secret in an address', (d) => { step(d, 3).do[0].open = {label: 'x', url: 'https://example.test/{app_secret}'}; }, /"app_secret" is a secret/],
    ['a secret in a copy', (d) => { step(d, 3).do[0].copy = {label: 'x', text: '{app_secret}'}; }, /"app_secret" is a secret/],
    ['a field that is not there', (d) => { step(d, 2).do[0].open.url = 'https://example.test/{nope}'; }, /no field has the id "nope"/],
    ['a field of a later step', (d) => { step(d, 1).do[0].open.url = 'https://example.test/{room_id}'; }, /comes later/],
    ['a value as an argument', (d) => { step(d, 2).check.run.push('{app_secret}'); }, /never as arguments/],
    ['a check as one text', (d) => { step(d, 2).check.run = 'curl x'; }, /a list of words/],
    ['a check with sudo', (d) => { step(d, 2).check.run = ['sudo', 'true']; }, /password of this computer/],
    ['a check with sudo in a shell text', (d) => { step(d, 2).check.run = ['bash', '-c', 'x && sudo true']; }, /password of this computer/],
    ['a command step', (d) => { d.steps[2] = {name: 'Driver', command: 'sudo make install'}; }, /step 3 \(Driver\) is a command step.*in a terminal of their own/],
    ['a bad pattern', (d) => { step(d, 1).field.pattern = '('; }, /the pattern cannot be read/],
    ['a pattern with no words', (d) => { delete step(d, 1).field.form; }, /"form"/],
    ['a pattern with no example', (d) => { delete step(d, 1).field.example; }, /"example"/],
    ['an example with another form', (d) => { step(d, 1).field.example = 'abc'; }, /the example does not have the form/],
    ['two fields with one id', (d) => { step(d, 2).field.id = 'app_id'; }, /two fields have the id "app_id"/],
    ['two steps with one name', (d) => { step(d, 2).name = 'Application'; }, /two steps have the name/],
    ['after a step that is not there', (d) => { step(d, 3).after = ['Nope']; }, /no earlier step has the name "Nope"/],
    ['a number for a text', (d) => { step(d, 1).why = 4; }, /must be a text/],
    ['an env file with no name for a value', (d) => { d.env_file = '/x/.env.production'; delete step(d, 1).field.env; }, /"env"/],
    ['an env name with a space', (d) => { step(d, 1).field.env = 'A B'; }, /letters, digits and _/],
    ['an env file that is not a full path', (d) => { d.env_file = '.env.production'; }, /full path/],
    ['an id with a path in it', (d) => { d.id = '../x'; }, /"id"/],
    ['an empty step', (d) => { d.steps[3] = {name: 'Empty'}; }, /has nothing to do/],
  ];
  for (const [name, change, want] of cases) {
    const d = example();
    change(d);
    const all = faults(d);
    assert.ok(all.some((f) => want.test(f)), `${name}: ${JSON.stringify(all)}`);
  }
});

test('all faults come at one time', () => {
  const d = example();
  delete d.title;
  step(d, 2).check.run = [];
  assert.equal(faults(d).length, 2);
});

test('control characters of a web page never reach the screen', () => {
  const d = example();
  d.title = 'A\u001b[2J\u202eB';
  step(d, 1).do[0].text = 'Open\u001b]0;x\u0007 it\u0000';
  const r = readDefinition(d);
  assert.ok(r.ok);
  // eslint-disable-next-line no-control-regex
  assert.doesNotMatch(JSON.stringify(r.def), /\\u00[01]|\u202e/);
});

test('not an object', () => {
  assert.match(faults([])[0] ?? '', /must be an object/);
  assert.match(faults(null)[0] ?? '', /must be an object/);
});
