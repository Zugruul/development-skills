// The Look popup (chart-styles plan, section 2, option A): V opens it on the control screen; one row per
// kind with ‹ style › and a sample; ↑↓ j k move, ←→ h l Enter Space step, 0 sets every kind to today,
// Esc or V closes; a click on ‹ or › steps that row. Each change redraws at once and writes panel-ui.json
// (the saveLook effect). The ? help names V.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {keyToIntent, KEY_HELP} from '../src/input/keys.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {popupTextWidth, splitWidth} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {LOOK_FIRST_ROW, lookLines, setDrawLook} from '../src/model/look-cells.js';
import {TODAY, type Look} from '../src/model/look.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {windowFor} from '../src/model/scroll.js';
import {popupBox, popupClick} from '../src/model/targets-cells.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {readLook, uiStatePath} from '../src/source/ui-state.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type Effect, type PanelState} from '../src/state/hit.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const COLS = 80;
const ROWS = 30;
const PICKED: Look = {line: 'area+axes', bars: 'eighths+pie', spark: 'marks', heatmap: 'today', diagrams: 'boxes', motion: 'spinner'};
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/', import.meta.url));

function golden(name: string, actual: string): void {
  const file = `${GOLDEN_DIR}${name}.txt`;
  if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, `${actual}\n`); return; }
  assert.ok(existsSync(file), `golden ${name} is missing: run the test with UPDATE_GOLDENS=1 and check the file`);
  assert.equal(actual, readFileSync(file, 'utf8').replace(/\n$/, ''), `golden ${name}`);
}

function ctxFor(state: PanelState, snap: ViewSnapshot = FIXTURE, paneRows = ROWS) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
}
const step = (s: PanelState, ...intents: Parameters<typeof update>[1][]): [PanelState, Effect | null] => {
  let out: [PanelState, Effect | null] = [s, null];
  for (const i of intents) out = update(out[0], i, ctxFor(out[0]));
  return out;
};
const key = (k: Partial<Key>): Key => k as Key;

test('look keys: V opens the popup from the list; inside it ↑↓ j k move, ←→ h l Enter Space step, 0 resets, V and Esc close', () => {
  assert.deepEqual(keyToIntent('V', key({}), 'list'), {type: 'look'});
  assert.deepEqual(keyToIntent('', key({upArrow: true}), 'look'), {type: 'move', delta: -1});
  assert.deepEqual(keyToIntent('j', key({}), 'look'), {type: 'move', delta: 1});
  assert.deepEqual(keyToIntent('k', key({}), 'look'), {type: 'move', delta: -1});
  for (const [input, k] of [['', {leftArrow: true}], ['h', {}]] as const) assert.deepEqual(keyToIntent(input, key(k), 'look'), {type: 'lookStep', delta: -1});
  for (const [input, k] of [['', {rightArrow: true}], ['l', {}], ['', {return: true}], [' ', {}]] as const) assert.deepEqual(keyToIntent(input, key(k), 'look'), {type: 'lookStep', delta: 1});
  assert.deepEqual(keyToIntent('0', key({}), 'look'), {type: 'lookReset'});
  assert.deepEqual(keyToIntent('V', key({}), 'look'), {type: 'look'});
  assert.deepEqual(keyToIntent('', key({escape: true}), 'look'), {type: 'back'});
  assert.equal(keyToIntent('l', key({}), 'list')?.type, 'rounds', 'l in the list stays the rounds key');
});

test('look popup: V opens it at the first kind; a step changes the look and saves it at once; 0 sets today; V closes', () => {
  let [s, e] = step(INITIAL, {type: 'look'});
  assert.deepEqual(s.popup, {kind: 'look', cursor: 0});
  assert.equal(e, null);
  [s, e] = step(s, {type: 'lookStep', delta: 1});
  assert.equal(s.look.line, 'axes');
  assert.deepEqual(e, {type: 'saveLook', look: {...TODAY, line: 'axes'}});
  [s, e] = step(s, {type: 'move', delta: 1}, {type: 'move', delta: 1}, {type: 'lookStep', delta: -1});
  assert.equal(s.popup?.kind === 'look' ? s.popup.cursor : -1, 2);
  assert.equal(s.look.spark, 'marks');
  [s] = step(s, {type: 'move', delta: 20});
  assert.equal(s.popup?.kind === 'look' ? s.popup.cursor : -1, 5, 'the cursor stops at the last kind');
  [s, e] = step(s, {type: 'lookReset'});
  assert.deepEqual(s.look, TODAY);
  assert.deepEqual(e, {type: 'saveLook', look: TODAY});
  [s] = step(s, {type: 'look'});
  assert.equal(s.popup, null, 'V closes');
  [s] = step(s, {type: 'look'}, {type: 'back'});
  assert.equal(s.popup, null, 'Esc closes');
});

test('look popup: a click on a row\'s ‹ or › steps that row', () => {
  const [s] = step(INITIAL, {type: 'look'});
  const ctx = ctxFor(s);
  const box = popupBox(s, ctx, COLS);
  assert.ok(box);
  const lines = lookLines(s.look, 0, popupTextWidth(COLS));
  const row = LOOK_FIRST_ROW + 4; // diagrams
  const l = lines[row] ?? [];
  let x = box.textLeft;
  let next = -1;
  for (const seg of l) { if (seg.text === '›') next = x; x += seg.text.length; }
  assert.ok(next > 0, 'the › of the diagrams row');
  const [after, e] = update(s, {type: 'click', line: box.top + 2 + row, col: next}, ctx);
  assert.equal(after.look.diagrams, 'boxes');
  assert.deepEqual(e, {type: 'saveLook', look: {...TODAY, diagrams: 'boxes'}});
});

test('look popup in a short pane: the window follows the cursor, so › motion shows after j ×5', async () => {
  for (const rows of [16, 17, 18]) {
    const app = render(<App source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: COLS, rows}} mouse={false} />);
    try {
      await sleep(20);
      app.stdin.write('V');
      await sleep(20);
      for (let i = 0; i < 5; i++) { app.stdin.write('j'); await sleep(10); }
      const frame = strip(app.lastFrame());
      assert.match(frame, /› motion/, `${rows} rows: the cursor's row is drawn`);
      assert.doesNotMatch(frame, /PgUp PgDn/, `${rows} rows: the hint names no keys that do nothing`);
    } finally {
      app.unmount();
      setDrawLook(TODAY, 3, 0);
    }
  }
});

test('look popup in a short pane: a click on the scroll hint does nothing; a click on a shown row\'s › steps that row', () => {
  const rows = 17;
  let s: PanelState = update(INITIAL, {type: 'look'}, ctxFor(INITIAL, FIXTURE, rows))[0];
  for (let i = 0; i < 5; i++) s = update(s, {type: 'move', delta: 1}, ctxFor(s, FIXTURE, rows))[0];
  const ctx = ctxFor(s, FIXTURE, rows);
  const box = popupBox(s, ctx, COLS);
  assert.ok(box);
  const lines = ctx.popup.lines ?? [];
  const win = windowFor(lines.length, ctx.popup.rows);
  assert.ok(win.scrollable, 'the pane is short enough to scroll the popup');
  const hintLine = box.top + 2 + win.rows;
  for (let col = box.left; col < box.left + box.width; col++) assert.equal(popupClick(s, ctx, COLS, hintLine, col), null, `hint column ${col}`);
  // the motion row (the cursor's) is drawn: find its › on screen
  let hit = false;
  for (let at = 0; at < win.rows && !hit; at++) {
    for (let col = box.textLeft; col < box.textLeft + popupTextWidth(COLS); col++) {
      const i = popupClick(s, ctx, COLS, box.top + 2 + at, col);
      if (i && typeof i === 'object' && i.type === 'lookStep' && i.kind === 'motion' && i.delta === 1) { hit = true; break; }
    }
  }
  assert.ok(hit, 'the shown motion row steps on a click');
});

test('look popup lines: hint, 6 rows with ‹ style › and a sample, footer; needs 256 colours at a low depth; goldens at 80 and 58 columns', () => {
  const t = text(lookLines(PICKED, 0, popupTextWidth(80), 3));
  assert.match(t, /↑↓ kind · ←→ style · 0 all today · Esc/);
  assert.match(t, /saved in panel-ui\.json · V opens/);
  for (const k of ['line', 'bars', 'spark', 'heatmap', 'diagrams', 'motion']) assert.match(t, new RegExp(`${k}\\s+‹ \\S`), k);
  assert.match(text(lookLines(PICKED, 0, popupTextWidth(80), 1)), /line\s+‹ area\+axes\s+›\s+needs 256 colours/);
  assert.match(t, /motion\s+‹ spinner\s+›\s+\S 2 a second/, 'the sample states the spinner rate the motion timer runs (2 frames a second)');
  for (const cols of [80, 58]) {
    const lines = lookLines(PICKED, 1, popupTextWidth(cols), 3);
    for (const l of lines) assert.ok(lineText(l).length <= popupTextWidth(cols), `${cols}: ${lineText(l)}`);
    golden(`look-popup-${cols}`, text(lines));
  }
});

test('look help: the ? popup has the V line', () => {
  const v = KEY_HELP.find(([k]) => k === 'V');
  assert.ok(v, 'a V line');
  assert.match(v[1], /the Look popup: a drawing style per chart kind \(line, bars, spark, heatmap, diagrams, motion\); 0 in it = today's look/);
});

test('look saved by the effect: saveLook writes panel-ui.json atomically and keeps the other keys', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-look-fx-'));
  const env = {...process.env, XDG_STATE_HOME: dir};
  const fx = realEffects({scriptsDir: dir, sessionDir: dir, env});
  assert.equal((await fx.run({type: 'saveView', view: 'time'})).ok, true);
  const r = await fx.run({type: 'saveLook', look: PICKED});
  assert.equal(r.ok, true, r.message);
  assert.deepEqual(readLook(uiStatePath(env)), PICKED);
  assert.equal(JSON.parse(readFileSync(uiStatePath(env), 'utf8'))['graph_view'], 'time');
});

test('look in the app: V draws the popup over the list, a step redraws the control screen at once and runs saveLook', async () => {
  const effects: Effect[] = [];
  const app = render(<App source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: 120, rows: 40}} mouse={false} onEffect={(e) => effects.push(e)} />);
  try {
    await sleep(20);
    app.stdin.write('V');
    await sleep(20);
    const open = strip(app.lastFrame());
    assert.match(open, /Look: a drawing style per chart kind/);
    assert.match(open, /diagrams\s+‹ today/);
    for (const k of ['j', 'j', 'j', 'j', 'l']) { app.stdin.write(k); await sleep(10); }
    assert.match(strip(app.lastFrame()), /diagrams\s+‹ boxes/);
    assert.deepEqual(effects.at(-1), {type: 'saveLook', look: {...TODAY, diagrams: 'boxes'}});
    app.stdin.write('V');
    await sleep(20);
    assert.doesNotMatch(strip(app.lastFrame()), /Look: a drawing style/);
  } finally {
    app.unmount();
    setDrawLook(TODAY, 3, 0);
  }
});

test('look in the app: a panel started on a saved look draws the saved styles', async () => {
  const app = render(<App source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: 120, rows: 40}} mouse={false} initial={{look: {...TODAY, bars: 'eighths+pie'}}} />);
  try {
    await sleep(20);
    assert.match(strip(app.lastFrame()), /[○◔◑◕●] \d+\/\d+/, 'the lane rows show the done count');
  } finally {
    app.unmount();
    setDrawLook(TODAY, 3, 0);
  }
});
