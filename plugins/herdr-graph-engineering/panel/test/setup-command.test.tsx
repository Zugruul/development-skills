// A command step of a guided set-up: the screen only opens it. The plain pane (scripts/terminal.sh) shows it, asks for
// the start and runs it; its end comes back here.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {readDefinition, type Definition} from '../src/setup/definition.js';
import {Setup, type Answer, type Ended, type Ports, type Saved} from '../src/setup/setup.js';
import {screen, textOf} from '../src/setup/screen.js';
import {trial} from '../src/setup/trial.js';
import {ID, ROOM, example} from './setup-fixture.js';

const COMMAND = {cmd: 'sudo make install', does: 'The driver is installed', types: 'your password'};
/* eslint-disable @typescript-eslint/no-explicit-any */
/** Application, Driver (a command), Room. */
function read(change?: (d: any) => void): ReturnType<typeof readDefinition> {
  const d = example();
  d.steps = [d.steps[0], {name: 'Driver', why: 'Only root can install it.', command: {...COMMAND}}, {...d.steps[2], check: undefined, after: ['Driver']}];
  delete d.steps[2].check;
  change?.(d);
  return readDefinition(d);
}
/* eslint-enable @typescript-eslint/no-explicit-any */
const definition = (change?: Parameters<typeof read>[0]): Definition => { const r = read(change); if (!r.ok) throw new Error(JSON.stringify(r.faults)); return r.def; };
function rig(def: Definition, start?: Saved, now: Ended | null = null) {
  const saved: Saved[] = [];
  const hands: number[] = [];
  const answers: Answer[] = [];
  const asked: string[][] = [];
  const ports: Ports = {
    save: (x) => { saved.push(structuredClone(x)); return ''; },
    check: (c) => { asked.push([...c.run]); return answers.shift() ?? {ok: true, say: 'The driver answers.'}; },
    open: async () => '', copy: async () => true, envFault: () => '', envAdd: () => ({ok: true, say: ''}), end: () => {}, valuesFile: '/v',
    hand: (n) => { hands.push(n); return now; },
  };
  return {s: new Setup(def, ports, start), saved, hands, answers, asked};
}
type Rig = ReturnType<typeof rig>;
const key = (r: Rig, ...ks: ('left' | 'right' | 'enter' | 'down')[]): void => ks.forEach((k) => r.s.feed({type: 'key', key: k}));
const text = (r: Rig): string => screen(r.s, 100, 30).map((l) => textOf(l).trimEnd()).join('\n');
const states = (r: Rig): string => r.s.def.steps.map((_, i) => r.s.stateOf(i)).join(' ');

test('the definition: a command step, and what it cannot have', () => {
  const r = read();
  assert.ok(r.ok);
  assert.deepEqual(r.def.steps[1]?.command, COMMAND);
  for (const [change, say] of [
    [{cmd: undefined}, /"cmd" or "script" is missing/],
    [{script: '/a/b.sh'}, /"cmd" or "script", not both/],
    [{does: undefined}, /"does" is missing/],
    [{cmd: 'echo {app_id}'}, /a value never goes into a command/],
    [{on: 'db 01'}, /"on" must be one ssh name/],
    [{on: '-oProxyCommand=x'}, /"on" must be one ssh name/],
    [{on: '-db'}, /"on" must be one ssh name/],
    [{confirm: 'quit'}, /"confirm" must be one word/],
    [{watch: 'a'}, /"watch" must be a list/],
    [{password: 'x'}, /"password" is not known here/],
  ] as const) {
    const b = read((d) => { Object.assign(d.steps[1].command, change); for (const k of Object.keys(change)) if (d.steps[1].command[k] === undefined) delete d.steps[1].command[k]; });
    assert.ok(!b.ok, JSON.stringify(change));
    assert.match(b.faults.map((f) => f.say).join('\n'), say);
  }
  const f = read((d) => { d.steps[1].field = {id: 'x', label: 'X'}; });
  assert.ok(!f.ok);
  assert.match(f.faults[0]?.say ?? '', /a command step has no "field"/);
  const s = read((d) => { d.steps[1].command = 'sudo make install'; });
  assert.ok(!s.ok);
  assert.match(s.faults[0]?.say ?? '', /"command" must be an object/);
});

test('the definition: the ssh names that terminal.sh --on takes are good', () => {
  for (const on of ['db-01', 'deploy@db-01', 'deploy@db01', 'db_01.example.test', 'db01']) {
    const r = read((d) => { d.steps[1].command.on = on; });
    assert.ok(r.ok, r.ok ? '' : `${on}: ${r.faults.map((f) => f.say).join(' ')}`);
    assert.equal(r.def.steps[1]?.command?.on, on);
  }
});

test('the step shows what will happen, and its button hands it over', () => {
  const r = rig(definition());
  key(r, 'right');
  assert.match(text(r), /The driver is installed/);
  assert.match(text(r), /▶ Open the command/);
  assert.doesNotMatch(text(r), /This is done/);
  key(r, 'enter');
  assert.deepEqual(r.hands, [2]);
  assert.deepEqual([r.s.result().state, r.s.result().run], ['running', 2]);
  // nothing counts between the hand-over and the end of this program
  key(r, 'right');
  assert.equal(r.s.at, 1);
});

test('its end: done, failed, declined, and a program that is gone', () => {
  const r = rig(definition());
  r.s.ran({step: 2, state: 'done', code: 0});
  assert.equal(r.s.at, 1);
  assert.equal(states(r), 'open done open');
  assert.match(text(r), /✓ The command ended well \(exit code 0\)/);
  assert.match(text(r), /▶ Next: Room/);
  assert.match(text(r), /Open the command again/);
  r.s.ran({step: 2, state: 'failed', code: 3});
  assert.equal(states(r), 'open correct open');
  assert.match(text(r), /! The command failed \(exit code 3\)/);
  assert.match(text(r), /▶ Open the command again/);
  r.s.ran({step: 2, state: 'lost', code: null});
  assert.match(text(r), /It can have run in part/);
  const d = rig(definition());
  d.s.ran({step: 2, state: 'declined', code: null});
  assert.equal(states(d), 'open open open');
  assert.match(text(d), /You did not start the command/);
  // a step that is no command, or not there, changes nothing
  d.s.ran({step: 1, state: 'done', code: 0});
  d.s.ran({step: 9, state: 'done', code: 0});
  assert.equal(states(d), 'open open open');
});

test('with a check: it runs by itself after the command, and never before it', () => {
  const def = definition((d) => { d.steps[1].check = {run: ['check-driver'], uses: []}; });
  const r = rig(def);
  key(r, 'right', 'enter');
  assert.deepEqual(r.asked, []);
  const n = rig(def);
  n.answers.push({ok: false, say: 'The driver does not answer.'});
  n.s.ran({step: 2, state: 'done', code: 0});
  assert.deepEqual(n.asked, [['check-driver']]);
  assert.equal(states(n), 'open correct open');
  assert.match(text(n), /! The driver does not answer/);
  // the check alone again: the command does not run two times
  while (n.s.focused()?.id !== 'check') key(n, 'down');
  key(n, 'enter');
  assert.equal(states(n), 'open done open');
  assert.deepEqual(n.hands, []);
  // a new start knows that the command ran
  const again = rig(def, {...(n.saved.at(-1) as Saved), points: {}});
  assert.equal(states(again), 'open saved open');
});

test('a command that ran again opens the steps after it, and only those', () => {
  const def = definition();
  const r = rig(def);
  r.s.feed({type: 'paste', text: ID, more: false});
  key(r, 'enter');
  r.s.ran({step: 2, state: 'done', code: 0});
  key(r, 'right');
  r.s.feed({type: 'paste', text: ROOM, more: false});
  key(r, 'enter');
  assert.equal(states(r), 'done done done');
  r.s.ran({step: 2, state: 'done', code: 0});
  assert.equal(states(r), 'done done saved');
});

test('what it needs comes first', () => {
  const r = rig(definition((d) => { d.steps[1].after = ['Application']; }));
  key(r, 'right', 'enter');
  assert.deepEqual(r.hands, []);
  assert.match(text(r), /Step 1 \(Application\) is not done yet/);
});

test('the trial runs no command, and tells it', async () => {
  const good = await trial(definition(), {columns: 100, rows: 30});
  assert.ok(good.ok, good.lines.at(-1));
  assert.match(good.lines.join('\n'), /WOULD OPEN THE COMMAND sudo make install/);
  const bad = await trial(definition(), {columns: 60, rows: 20, bad: {step: 2}});
  assert.ok(bad.ok, bad.lines.at(-1));
  assert.match(bad.lines.join('\n'), /The command failed/);
});
