// The answer box and the filters as state: one editor (model/editor.ts), the text Esc keeps, the place a
// click gives, the rows the text takes; and new data that waits while the user types.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render as inkRender} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {popupBox} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import {FileSource} from '../src/source/file-source.js';
import {TYPING_REST_MS} from '../src/source/hold.js';
import {MockSource, type ViewSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {effectTarget, INITIAL, settle, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {App} from '../src/ui/App.js';
import {settle as rest} from './budget.js';
import {OK} from './ok.js';

const COLS = 80;
const ROWS = 30;
const asks = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\][^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const ctxFor = (state: PanelState) => contextFor(state, {snap: FIXTURE, lanes: new Map(FIXTURE.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS,
  listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
const run = (state: PanelState, ...intents: Intent[]): PanelState => intents.reduce((s, i) => update(s, i, ctxFor(s))[0], state);
const draft = (s: PanelState): string | null => (s.popup?.kind === 'answer' ? s.popup.draft : null);
const start: PanelState = {...INITIAL, needsOpen: true, cursorId: `L${laneKey(asks)}`};
const word: Intent = {type: 'edit', op: 'wordLeft', count: 1};

test('answer box: Esc keeps the text for the same question in this session; a sent answer forgets it', () => {
  const typed = run(start, {type: 'answer'}, {type: 'text', text: 'use queue'}, word, {type: 'text', text: 'the '});
  assert.equal(draft(typed), 'use the queue');
  const closed = run(typed, {type: 'back'});
  assert.equal(closed.popup, null);
  const again = run(closed, {type: 'answer'});
  assert.equal(draft(again), 'use the queue', 'the text is there again');
  const [sending, effect] = update(again, {type: 'submit'}, ctxFor(again));
  assert.equal(effect?.type, 'sendAnswer');
  if (!effect) return;
  assert.equal(draft(run(settle(sending, effect, OK), {type: 'answer'})), '', `after ${effectTarget(effect)} was sent`);
  assert.equal(draft(run(closed, {type: 'answer'}, {type: 'edit', op: 'killStart', count: 1}, {type: 'back'}, {type: 'answer'})), '', 'an emptied box stays empty');
  assert.equal(draft(run(start, {type: 'answer'}, {type: 'edit', op: 'delete', count: 1})), '', 'Ctrl+D in an empty box does nothing');
});

test('answer box: long text takes up to 5 rows, the box still ends above the footer, and a click sets the cursor', () => {
  const long = 'word '.repeat(80);
  const s = run(start, {type: 'answer'}, {type: 'text', text: long});
  const box = popupBox(s, ctxFor(s), COLS);
  assert.ok(box);
  assert.equal(box.draft?.rows.length, 5);
  assert.ok(box.top + box.height <= ctxFor(s).layout.listTop + ctxFor(s).listHeight, 'inside the list');
  const short = run(start, {type: 'answer'}, {type: 'text', text: 'use queue'});
  const b = popupBox(short, ctxFor(short), COLS);
  assert.ok(b);
  const clicked = run(short, {type: 'click', line: b.buttonLine - 1, col: b.textLeft + 2 + 4}, {type: 'text', text: 'the '});
  assert.equal(draft(clicked), 'use the queue');
});

test('filter: the same editor, one line', () => {
  const s = run(INITIAL, {type: 'filterStart'}, {type: 'text', text: 'a\nc'}, {type: 'edit', op: 'left', count: 1}, {type: 'text', text: 'b'});
  assert.equal(s.filter, 'a bc');
  assert.equal(run(s, {type: 'edit', op: 'backspace', count: 1}).filter, 'a c');
});

const quiet: Effects = {run: async () => OK};

test('mounted: new data waits while keys arrive, then shows; no key is lost; the keys of one read are all taken', async () => {
  const listeners = new Set<(s: ViewSnapshot) => void>();
  const source: ViewSource = {current: () => FIXTURE, subscribe: (on) => { listeners.add(on); return () => { listeners.delete(on); }; }};
  const app = render(<App source={source} effects={quiet} size={{columns: COLS, rows: ROWS}} mouse={false} initial={{needsOpen: true, cursorId: `L${laneKey(asks)}`}} />);
  await rest(20);
  app.stdin.write('ayes'); // the key that opens the box and the first text, in one read
  await rest(20);
  assert.match(strip(app.lastFrame()), /› yes/);
  const owner = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l === asks ? {...l, owner: 'someone-else'} : l))};
  for (const ch of ', please') {
    app.stdin.write(ch);
    for (const on of listeners) on(owner);
    await rest(10);
  }
  assert.match(strip(app.lastFrame()), /› yes, please/, 'every key');
  assert.doesNotMatch(strip(app.lastFrame()), /Goes to someone-else/, 'the new data waits');
  await rest(TYPING_REST_MS + 200);
  assert.match(strip(app.lastFrame()), /Goes to someone-else/, 'then it shows');
  assert.match(strip(app.lastFrame()), /› yes, please/, 'and the text stays');
  app.unmount();
});

test('file source: while the user types no view is read; the last one is read after it', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'answer-hold-'));
  const write = (idea: string): void => writeFileSync(join(dir, 'view.json'), JSON.stringify([{...asks, idea}]));
  write('one');
  const source = new FileSource([dir], {debounceMs: 5, pollMs: 20, watch: false});
  const seen: string[] = [];
  const off = source.subscribe((s) => seen.push(s.lanes[0]?.idea ?? ''));
  try {
    source.hold(300);
    write('two, changed');
    await rest(100);
    write('three, changed again');
    await rest(100);
    assert.deepEqual(seen, [], 'no read under the keys');
    await rest(400);
    assert.deepEqual(seen, ['three, changed again'], 'one read, of the last view');
  } finally {
    off();
    rmSync(dir, {recursive: true, force: true});
  }
});

/** A terminal pair for Ink with the mouse on: each `send` is one read; `box` is the answer line as last drawn. */
function terminal() {
  let frame = '';
  let box = '';
  const plain = (s: string): string => s.replace(/\x1b\[[0-9;?]*[A-Za-z]|\x1b[78]/g, '');
  const write = (s: string): boolean => {
    if (s.includes('\n')) { frame = strip(s); box = /› [^│]*/.exec(frame)?.[0] ?? ''; }
    else if (s.startsWith('\x1b7')) box = /› .*/.exec(plain(s))?.[0] ?? box; // the box redraws its text line in place
    return true;
  };
  const out = Object.assign(new EventEmitter(), {columns: 130, rows: 40, isTTY: true, write});
  const pending: string[] = [];
  const stdin = Object.assign(new EventEmitter(), {isTTY: true, setEncoding() {}, setRawMode() {}, ref() {}, unref() {}, read: () => pending.shift() ?? null});
  return {out, stdin, frame: () => frame, box: () => box.trimEnd(), send: (s: string) => { pending.push(s); stdin.emit('readable'); }};
}

test('mounted: the click that opens the answer box, and mouse reports after it, are never its text', async () => {
  const t = terminal();
  const app = inkRender(<App source={new MockSource(FIXTURE)} effects={quiet} size={{columns: 130, rows: 40}} initial={{needsOpen: true, cursorId: `L${laneKey(asks)}`}} />,
    {stdout: t.out as unknown as NodeJS.WriteStream, stdin: t.stdin as unknown as NodeJS.ReadStream, debug: true, patchConsole: false, exitOnCtrlC: false});
  try {
    await rest(50);
    t.send('j'); // a key, then one back: the panel draws again, as it does all the time
    await rest(30);
    t.send('k');
    await rest(30);
    const lines = t.frame().split('\n');
    const y = lines.findIndex((l) => l.includes('[a answer]'));
    assert.ok(y >= 0, `an answer button on screen:\n${t.frame()}`);
    const at = `${(lines[y] ?? '').indexOf('[a answer]') + 2};${y + 1}`;
    t.send(`\x1b[<0;${at}M`); // the press opens the box
    await rest(30);
    assert.match(t.frame(), /Answer checkout-retry/, 'the click opens the box');
    assert.equal(t.box(), '›', 'the click is no text');
    const reports: readonly string[] = [
      `\x1b[<0;${at}m`, // its release
      `\x1b[<35;${at}M\x1b[<64;${at}M\x1b[<65;${at}M`, // a move, the wheel
      '\x1b[<0;8', ';6M', // a report split over two reads
      '\x1b[M !!', // the old X10 form: ESC [ M and 3 bytes
      '\x1b[M', '#!!', // and split after its code
      '\x1b[M #', '!', // and inside its bytes
    ];
    for (const r of reports) { t.send(r); await rest(30); }
    assert.equal(t.box(), '›', 'no mouse report is text');
    t.send('ok');
    await rest(30);
    assert.equal(t.box(), '› ok', 'typing still works');
  } finally { app.unmount(); }
});
