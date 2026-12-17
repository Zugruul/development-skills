// A burst of mouse reports in one write: Ink gives the panel one event for each report, and the panel
// must not work once for each. Counts (hover and wheel transitions, context builds), never a time.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {test} from 'node:test';
import {render as inkRender} from 'ink';
import {createMouseQueue} from '../src/input/mouse-queue.js';
import {FIXTURE} from '../src/model/fixture.js';
import {MockSource} from '../src/source/view-source.js';
import type {Intent} from '../src/state/intent.js';
import {contextBuilds} from '../src/state/context.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const turn = (): Promise<void> => new Promise((r) => setImmediate(r));
const wait = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const hover = (line: number): Intent => ({type: 'hover', line, col: 3});

test('the queue: the last motion of a turn counts, once', async () => {
  const got: Intent[] = [];
  const q = createMouseQueue((i) => got.push(i));
  for (let i = 0; i < 300; i++) q.push(hover(i));
  assert.deepEqual(got, [], 'nothing runs before the turn ends');
  await turn();
  assert.deepEqual(got, [hover(299)]);
  q.push(hover(5));
  await turn();
  assert.deepEqual(got, [hover(299), hover(5)], 'the next turn has its own');
});

test('the queue: wheel notches add up; a click and a key come after the notches before them', async () => {
  const got: Intent[] = [];
  const q = createMouseQueue((i) => got.push(i));
  const click: Intent = {type: 'click', line: 4, col: 2};
  q.push(hover(1));
  for (let i = 0; i < 5; i++) q.push({type: 'wheel', lines: 1});
  q.push(click);
  assert.deepEqual(got, [{type: 'wheel', lines: 5}, click], 'a click never waits, and the scroll before it is done first');
  q.push({type: 'wheel', lines: -2});
  q.flushWheel();
  assert.deepEqual(got.slice(2), [{type: 'wheel', lines: -2}], 'a key asks for the scroll before it');
  q.push({type: 'wheel', lines: 1});
  q.push({type: 'wheel', lines: -1});
  await turn();
  assert.deepEqual(got.slice(3), [hover(1)], 'notches that cancel are no scroll; the motion runs last');
  q.push(hover(9));
  q.stop();
  await turn();
  assert.equal(got.length, 4, 'a stopped queue runs nothing');
});

/** A terminal pair for Ink: what is written to `send` arrives as one chunk. */
function terminal() {
  const out = Object.assign(new EventEmitter(), {columns: 130, rows: 40, isTTY: true, write: () => true});
  const pending: string[] = [];
  const stdin = Object.assign(new EventEmitter(), {isTTY: true, setEncoding() {}, setRawMode() {}, ref() {}, unref() {}, read: () => pending.shift() ?? null});
  return {out, stdin, send: (s: string) => { pending.push(s); stdin.emit('readable'); }};
}

test('300 mouse reports in one write, then a key: at most 2 context builds for the reports', async () => {
  const t = terminal();
  const app = inkRender(<App source={new MockSource(FIXTURE)} effects={{run: async () => OK}} />,
    {stdout: t.out as unknown as NodeJS.WriteStream, stdin: t.stdin as unknown as NodeJS.ReadStream, debug: true, patchConsole: false, exitOnCtrlC: false});
  try {
    await wait(50);
    const before = contextBuilds();
    t.send(Array.from({length: 300}, (_, j) => `\x1b[<35;${5 + (j % 60)};${12 + (j % 20)}M`).join(''));
    await wait(50);
    const built = contextBuilds() - before;
    assert.ok(built <= 2, `${built} context builds for 300 reports`);
  } finally { app.unmount(); }
});
