// What a guided set-up does (src/setup/setup.ts), with a stand-in for the checks, the files, the browser and
// the clipboard: steps, values, go back and redo, refusals, checks, the end and the result.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {Setup, type Answer, type Ports, type Saved} from '../src/setup/setup.js';
import type {Definition} from '../src/setup/definition.js';
import {screen, textOf} from '../src/setup/screen.js';
import {ID, ROOM, SECRET, definition, step} from './setup-fixture.js';

interface Rig {
  s: Setup;
  saved: Saved[];
  opened: string[];
  copied: string[];
  asked: {run: readonly string[]; values: Record<string, string>}[];
  ended: string[];
  /** What the next checks answer; without one: good. */
  answers: (Answer | Promise<Answer>)[];
  envs: {path: string; pairs: readonly (readonly [string, string])[]}[];
  ports: Ports;
}
function rig(def: Definition = definition(), start?: Saved, change?: (p: Ports) => Partial<Ports>): Rig {
  const r = {saved: [], opened: [], copied: [], asked: [], ended: [], answers: [], envs: []} as unknown as Rig;
  const base: Ports = {
    save: (x) => { r.saved.push(structuredClone(x)); return ''; },
    check: (c, values) => { r.asked.push({run: c.run, values}); return r.answers.shift() ?? {ok: true, say: 'Example Chat accepts it.'}; },
    open: async (u) => { r.opened.push(u); return ''; },
    copy: async (t) => { r.copied.push(t); return true; },
    hand: () => null,
    envFault: () => '',
    envAdd: (path, pairs) => { r.envs.push({path, pairs}); return {ok: true, say: ''}; },
    end: (how) => { r.ended.push(how); },
    valuesFile: '/state/values.json',
  };
  r.ports = {...base, ...change?.(base)};
  r.s = new Setup(def, r.ports, start);
  return r;
}
const key = (r: Rig, ...ks: ('up' | 'down' | 'left' | 'right' | 'enter' | 'backspace' | 'empty' | 'stop')[]): void => ks.forEach((k) => r.s.feed({type: 'key', key: k}));
const paste = (r: Rig, text: string, more = false): void => r.s.feed({type: 'paste', text, more});
const settle = (): Promise<void> => new Promise((res) => { setImmediate(res); });
const states = (r: Rig): string => r.s.def.steps.map((_, i) => r.s.stateOf(i)).join(' ');
const focus = (r: Rig): string => r.s.focused()?.id ?? '';
/** The first three steps, done. */
function three(r: Rig): void { paste(r, ID); key(r, 'enter', 'right'); paste(r, SECRET); key(r, 'enter', 'right'); paste(r, ROOM); key(r, 'enter', 'right'); }

test('the way through: paste, Enter, next, and the end', () => {
  const r = rig();
  assert.equal(states(r), 'open open open open');
  paste(r, ID);
  assert.equal(r.s.note.text, '');
  assert.equal(focus(r), 'field');
  key(r, 'enter');
  assert.equal(states(r), 'done open open open');
  assert.equal(focus(r), 'next');
  key(r, 'enter');
  assert.equal(r.s.at, 1);
  paste(r, SECRET);
  key(r, 'enter');
  assert.deepEqual(r.asked[0], {run: ['check-example', 'secret'], values: {app_id: ID, app_secret: SECRET}});
  key(r, 'enter');
  paste(r, ROOM);
  key(r, 'enter', 'enter');
  key(r, 'down', 'enter');
  assert.equal(states(r), 'done done done done');
  key(r, 'up', 'up', 'enter');
  assert.equal(r.saved.at(-1)?.answers['seen'], 'yes');
  key(r, 'right');
  assert.equal(r.s.at, 4);
  assert.equal(focus(r), 'finish');
  key(r, 'enter');
  assert.equal(r.s.page, 'end');
  assert.equal(r.s.result().state, 'done');
  key(r, 'enter');
  assert.deepEqual(r.ended, ['done']);
});

test('each value is saved when it is given, before its check answers', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right');
  r.answers.push(new Promise(() => {}));
  paste(r, SECRET);
  key(r, 'enter');
  assert.equal(r.saved.at(-1)?.values['app_secret'], SECRET);
  assert.equal(states(r), 'done saved open open');
});

test('a check that answers at once, and one that answers later, both draw', async () => {
  const r = rig();
  let draws = 0;
  r.s.subscribe(() => { draws++; });
  paste(r, ID); key(r, 'enter', 'right');
  paste(r, SECRET);
  draws = 0;
  key(r, 'enter');
  assert.ok(draws > 0);
  assert.equal(r.s.busy, null);
  assert.equal(r.s.point(1)?.say, 'Example Chat accepts it.');
  r.answers.push(Promise.resolve({ok: false, say: 'No.'}));
  key(r, 'down', 'up');
  key(r, 'up', 'enter');
  assert.equal(r.s.busy, 1);
  draws = 0;
  await settle();
  assert.ok(draws > 0);
  assert.equal(states(r), 'done correct open open');
});

test('spaces and line ends around a value go away; a paste in parts is one value', () => {
  const r = rig();
  paste(r, `  ${ID.slice(0, 9)}`);
  paste(r, `${ID.slice(9)}\r\n`, true);
  assert.equal(r.s.value, ID);
  key(r, 'enter');
  assert.equal(r.saved.at(-1)?.values['app_id'], ID);
});

test('a new paste replaces a refused value and never goes behind it', () => {
  const r = rig();
  paste(r, 'abc');
  key(r, 'enter');
  assert.equal(r.s.refused, true);
  assert.equal(states(r), 'open open open open');
  assert.equal(r.saved.length, 0);
  paste(r, ID);
  assert.equal(r.s.refused, false);
  assert.equal(r.s.value, ID);
  paste(r, 'xyz'); key(r, 'enter');
  r.s.feed({type: 'text', text: '1'});
  assert.equal(r.s.value, '1');
});

test('a paste goes into the field from any line, one key empties it, and letters are no commands', () => {
  const r = rig();
  key(r, 'up', 'up', 'up');
  assert.notEqual(focus(r), 'field');
  paste(r, ID);
  assert.equal(focus(r), 'field');
  key(r, 'backspace');
  assert.equal(r.s.value, ID.slice(0, -1));
  key(r, 'empty');
  assert.equal(r.s.value, '');
  for (const c of 'qynQ') r.s.feed({type: 'text', text: c});
  assert.equal(r.s.value, 'qynQ');
  assert.deepEqual(r.ended, []);
});

test('a refused value says what it looks like, and never the value', () => {
  const says = (at: number, text: string): string => {
    const r = rig(definition(), undefined);
    r.s.go(at);
    if (text) paste(r, text);
    key(r, 'enter');
    assert.equal(r.s.note.tone, 'bad');
    if (text) assert.ok(!r.s.note.text.includes(text), r.s.note.text);
    return r.s.note.text;
  };
  assert.match(says(1, ''), /The field is empty/);
  assert.match(says(1, 'https://chat.example.test/back'), /a web address.*in the browser, not here/);
  assert.match(says(1, '4242'), /only digits/);
  assert.match(says(1, 'some words here'), /a text with spaces/);
  assert.match(says(1, 'abcde'), /a text of 5 characters/);
  assert.match(says(1, 'Z'), /a text of 1 character\./);
  assert.match(says(0, SECRET), /looks like the Client Secret.*step 2/);
  assert.match(says(1, 'abcde'), /^It has 32 letters, digits, - and _\./);
});

test('a field with no pattern refuses an address and a text with spaces', () => {
  const def = definition((d) => { d.steps = [{name: 'Key', field: {id: 'k', label: 'Key'}}]; });
  const r = rig(def);
  paste(r, 'https://example.test'); key(r, 'enter');
  assert.equal(r.s.refused, true);
  paste(r, 'two words'); key(r, 'enter');
  assert.equal(r.s.refused, true);
  paste(r, 'good-key'); key(r, 'enter');
  assert.equal(states(r), 'done');
});

test('Enter keeps a saved value, and its check runs again', () => {
  const r = rig();
  three(r);
  key(r, 'left', 'left');
  assert.equal(r.s.at, 1);
  assert.equal(r.s.savedSize(1), SECRET.length);
  key(r, 'up', 'up');
  assert.equal(focus(r), 'field');
  const n = r.asked.length;
  key(r, 'enter');
  assert.equal(r.asked.length, n + 1);
  assert.equal(states(r), 'done done done open');
});

test('a changed value opens the steps that depend on it, and only those', () => {
  const r = rig();
  three(r);
  key(r, 'down', 'enter');
  key(r, 'up', 'up', 'enter');
  assert.equal(states(r), 'done done done done');
  // the Application ID is in the address and the check of step 2; step 3 uses only the secret
  r.s.go(0);
  paste(r, '222222222222222222'); key(r, 'enter');
  assert.equal(states(r), 'done saved done done');
  // the secret: step 3 uses it, and step 4 comes after step 3
  r.s.go(1);
  paste(r, SECRET.replace('invented', 'exchange')); key(r, 'enter');
  assert.equal(states(r), 'done done saved open');
  assert.equal(r.saved.at(-1)?.answers['seen'], undefined);
  // the same value again changes nothing
  r.s.go(2); key(r, 'enter');
  r.s.go(1);
  paste(r, SECRET.replace('invented', 'exchange')); key(r, 'enter');
  assert.equal(states(r), 'done done done open');
});

test('a check that names another step: the screen offers it', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right');
  r.answers.push({ok: false, say: 'The address is missing.', step: 'Application'});
  paste(r, SECRET); key(r, 'enter');
  assert.equal(states(r), 'done correct open open');
  assert.equal(focus(r), 'fix');
  assert.match(r.s.focused()?.label ?? '', /Go to step 1: Application/);
  key(r, 'enter');
  assert.equal(r.s.at, 0);
  // a number, its own step, and a step that is not there
  for (const [step, want] of [[1, 'fix'], [2, 'field'], ['Nope', 'field'], [99, 'field']] as const) {
    r.s.go(1);
    r.answers.push({ok: false, say: 'x', step});
    key(r, 'up', 'up', 'up'); while (focus(r) !== 'field') key(r, 'up');
    key(r, 'enter');
    assert.equal(focus(r), want, String(step));
  }
});

test('a step before is not done yet: the check does not run, and the screen goes there', () => {
  const r = rig();
  r.s.go(2);
  paste(r, ROOM); key(r, 'enter');
  assert.equal(r.asked.length, 0);
  assert.match(r.s.point(2)?.say ?? '', /Step 2 \(Sign-in\) is not done yet/);
  assert.equal(focus(r), 'fix');
  r.s.go(3);
  key(r, 'down', 'enter'); key(r, 'enter');
  assert.match(r.s.point(3)?.say ?? '', /Step 3 \(Room\) is not done yet/);
});

test('left and right work during a check; the answer goes to its own step', async () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right');
  let answer: (a: Answer) => void = () => {};
  r.answers.push(new Promise((res) => { answer = res; }));
  paste(r, SECRET); key(r, 'enter', 'right');
  assert.equal(r.s.at, 2);
  paste(r, ROOM); key(r, 'enter');
  assert.match(r.s.note.text, /check of step 2 still runs/);
  assert.equal(r.s.value, ROOM);
  answer({ok: true, say: 'Good.'});
  await settle();
  assert.equal(r.s.value, ROOM);
  assert.equal(states(r), 'done done open open');
});

test('an answer for a value that changed in the meantime does not count', async () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right');
  let answer: (a: Answer) => void = () => {};
  r.answers.push(new Promise((res) => { answer = res; }));
  paste(r, SECRET); key(r, 'enter', 'left');
  r.s.def.steps[0]?.field; // step 1 has no check, so its new value is saved during the check of step 2
  paste(r, '222222222222222222'); key(r, 'enter');
  answer({ok: true, say: 'Good.'});
  await settle();
  assert.equal(states(r), 'done saved open open');
});

test('a value that was pasted and not saved is named when the person leaves', () => {
  const r = rig();
  paste(r, ID); key(r, 'right');
  assert.match(r.s.note.text, /The value of step 1 was not saved/);
});

test('a restart goes on at the first open step; a step whose definition changed is open again', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right'); paste(r, SECRET); key(r, 'enter');
  const again = rig(definition(), r.saved.at(-1));
  assert.equal(again.s.at, 2);
  assert.equal(states(again), 'done done open open');
  const changed = rig(definition((d) => { step(d, 2).check.run = ['other']; }), r.saved.at(-1));
  assert.equal(changed.s.at, 1);
  assert.equal(states(changed), 'done saved open open');
});

test('a saved value that has not the form of a changed definition: Enter does not keep it', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right'); paste(r, SECRET); key(r, 'enter');
  const app = rig(definition((d) => { step(d, 1).field.pattern = '^[a-z]{4}$'; step(d, 1).field.form = 'It has 4 letters'; step(d, 1).field.example = 'wxyz'; }), r.saved.at(-1));
  assert.equal(app.s.at, 0);
  key(app, 'enter');
  assert.equal(app.s.stateOf(0), 'saved');
  assert.match(app.s.note.text, /^The saved value does not have the form of this field\. It has 4 letters\./);
  assert.ok(!app.s.note.text.includes(ID));
  assert.equal(focus(app), 'field');
  // a step that uses it does not get it
  key(app, 'right', 'up', 'enter');
  assert.equal(app.asked.length, 0);
  assert.match(app.s.point(1)?.say ?? '', /Step 1 \(Application\) is not done yet/);
  key(app, 'left'); paste(app, 'abcd'); key(app, 'enter');
  assert.equal(app.s.stateOf(0), 'done');
  // with a check of its own: the check does not run
  const sign = rig(definition((d) => { step(d, 2).field.pattern = '^[0-9]{4}$'; step(d, 2).field.example = '1234'; }), r.saved.at(-1));
  assert.equal(sign.s.at, 1);
  key(sign, 'enter');
  assert.equal(sign.asked.length, 0);
  assert.equal(sign.s.stateOf(1), 'saved');
});

test('actions: open and copy; where it is not possible, the text shows', async () => {
  const r = rig(definition(), undefined, () => ({}));
  key(r, 'up', 'up', 'enter');
  await settle();
  assert.deepEqual(r.opened, ['https://chat.example.test/apps']);
  assert.match(r.s.note.text, /Opened in the browser/);
  key(r, 'down', 'enter');
  await settle();
  assert.deepEqual(r.copied, ['Example Shop']);
  assert.match(r.s.note.text, /^Copied: Example Shop/);
  const no = rig(definition(), undefined, () => ({open: async () => 'the settings do not permit it', copy: async () => false}));
  key(no, 'up', 'up', 'enter');
  await settle();
  assert.match(no.s.note.text, /Not opened: the settings do not permit it\. Open this address yourself:\nhttps:\/\/chat\.example\.test\/apps/);
  key(no, 'down', 'enter');
  await settle();
  assert.match(no.s.note.text, /Copy this text yourself:\nExample Shop/);
});

test('an address with a value of an earlier step: first a sentence, then the button', () => {
  const r = rig();
  r.s.go(1);
  assert.deepEqual(r.s.items().map((x) => x.id), ['field', 'check']);
  assert.match(r.s.instructions()[0]?.actions[0]?.wait ?? '', /Do step 1 first/);
  r.s.go(0); paste(r, ID); key(r, 'enter', 'right');
  assert.equal(r.s.items()[0]?.id, 'a0-0');
  key(r, 'up', 'enter');
  assert.deepEqual(r.opened, [`https://chat.example.test/apps/${ID}/oauth`]);
});

test('the result and the sentences hold no value and no ID', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right');
  r.answers.push({ok: false, say: `Bad ${SECRET} for ${ID}, ${encodeURIComponent(SECRET)} ${Buffer.from(SECRET).toString('base64')}\u001b[2J`});
  paste(r, SECRET); key(r, 'enter');
  const text = JSON.stringify([r.s.result(), r.s.point(1)]);
  for (const v of [ID, SECRET, Buffer.from(SECRET).toString('base64'), '\\u001b']) assert.ok(!text.includes(v), text);
  assert.match(r.s.point(1)?.say ?? '', /the value of Client Secret/);
  assert.deepEqual(r.s.result().steps.map((x) => x.state), ['done', 'correct', 'open', 'open']);
});

test('Ctrl+C stops at any time and says where', () => {
  const r = rig();
  paste(r, ID); key(r, 'enter', 'right', 'stop');
  assert.deepEqual(r.ended, ['stopped']);
  assert.deepEqual([r.s.result().state, r.s.result().at], ['stopped', {step: 2, name: 'Sign-in'}]);
  key(r, 'stop');
  assert.deepEqual(r.ended, ['stopped']);
});

test('a value that cannot be saved stays in the field, and nothing is checked', () => {
  const r = rig(definition(), undefined, () => ({save: () => 'the disk is full'}));
  paste(r, ID); key(r, 'enter');
  assert.match(r.s.note.text, /could not be saved: the disk is full/);
  assert.equal(r.s.value, ID);
  assert.equal(states(r), 'open open open open');
});

const withEnv = (): Definition => definition((d) => { d.env_file = '/project/.env.production'; d.steps.length = 1; });
test('the env file: asked one time with the full path; the default is no', () => {
  const r = rig(withEnv());
  paste(r, ID); key(r, 'enter', 'enter', 'enter');
  assert.equal(r.s.page, 'env');
  assert.equal(focus(r), 'env-no');
  key(r, 'enter');
  assert.equal(r.envs.length, 0);
  assert.equal(r.s.page, 'end');
  assert.equal(r.s.result().env, undefined);
  // a later start asks again: the person can say yes now
  const again = rig(withEnv(), r.saved.at(-1));
  assert.equal(again.s.at, 1);
  key(again, 'enter');
  assert.equal(again.s.page, 'env');
});
test('the env file: an answer counts only for its own file and its own names', () => {
  const r = rig(withEnv());
  paste(r, ID); key(r, 'enter', 'enter', 'enter', 'down', 'enter');
  const same = rig(withEnv(), r.saved.at(-1));
  key(same, 'enter');
  assert.equal(same.s.page, 'end');
  assert.equal(same.s.result().env?.path, '/project/.env.production');
  for (const change of [(d: Definition): Definition => ({...d, env_file: '/project/.env.other'}), (d: Definition): Definition => ({...d, steps: d.steps.map((s) => (s.field ? {...s, field: {...s.field, env: 'EXAMPLE_OTHER'}} : s))})]) {
    const other = rig(change(withEnv()), r.saved.at(-1));
    assert.equal(other.s.result().env, undefined);
    key(other, 'enter');
    assert.equal(other.s.page, 'env');
    key(other, 'enter');
    assert.equal(other.s.envDone?.answer, 'no');
    assert.equal(other.s.result().env, undefined);
  }
});
test('the env file: written, but the answer could not be saved: the last page and the result still say it', () => {
  let full = false;
  const r = rig(withEnv(), undefined, (p) => ({save: (x) => (full ? 'the disk is full' : p.save(x))}));
  paste(r, ID); key(r, 'enter', 'enter', 'enter');
  full = true;
  key(r, 'down', 'enter');
  assert.equal(r.envs.length, 1);
  assert.equal(r.s.page, 'end');
  assert.deepEqual(r.s.result().env, {path: '/project/.env.production', names: ['EXAMPLE_APP_ID']});
  assert.equal(r.s.envDone?.answer, 'yes');
  assert.match(r.s.note.text, /answer could not be saved: the disk is full/);
  assert.match(screen(r.s, 100, 30).map(textOf).join('\n'), /answer could not be saved/);
});
test('an answer to a question that cannot be saved is said', () => {
  let full = false;
  const r = rig(definition((d) => { d.steps = [{...step(d, 4), after: [], check: undefined}]; }), undefined, (p) => ({save: (x) => (full ? 'the disk is full' : p.save(x))}));
  key(r, 'enter');
  full = true;
  key(r, 'up', 'up', 'enter');
  assert.match(r.s.note.text, /answer could not be saved: the disk is full/);
  assert.equal(r.s.answerOf('seen'), '');
  full = false;
  key(r, 'enter');
  assert.equal(r.s.note.text, '');
  assert.equal(r.s.answerOf('seen'), 'Yes');
});
test('the env file: yes adds each value; the result has the path and the names only', () => {
  const r = rig(withEnv());
  paste(r, ID); key(r, 'enter', 'enter', 'enter', 'down', 'enter');
  assert.deepEqual(r.envs, [{path: '/project/.env.production', pairs: [['EXAMPLE_APP_ID', ID]]}]);
  assert.deepEqual(r.s.result().env, {path: '/project/.env.production', names: ['EXAMPLE_APP_ID']});
  assert.ok(!JSON.stringify(r.s.result()).includes(ID));
  // a changed value is not in that file: the question comes again
  const again = rig(withEnv(), r.saved.at(-1));
  again.s.go(0);
  paste(again, '222222222222222222'); key(again, 'enter', 'enter', 'enter');
  assert.equal(again.s.page, 'env');
});
test('the env file: a refused one says why and writes nothing', () => {
  const r = rig(withEnv(), undefined, () => ({envFault: () => 'Git tracks this file'}));
  paste(r, ID); key(r, 'enter', 'enter', 'enter');
  assert.equal(r.s.page, 'env');
  assert.deepEqual(r.s.items().map((x) => x.id), ['env-no']);
  assert.match(r.s.envFault, /Git tracks this file/);
  key(r, 'enter');
  assert.equal(r.envs.length, 0);
  assert.equal(r.s.page, 'end');
});
