// The mouse pointer shape (OSC 22): 'pointer' over a cell a click acts on, 'default'
// elsewhere, decided by the click's own hit test; sent only on change; 'default'
// again on exit. And the keyboard path of a click on a report file (↑↓ Enter).
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {lineText} from '../src/model/lines.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows, groupButtons, type Row} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {createPointer, pointerEnabled, pointerSeq} from '../src/input/pointer.js';
import {INITIAL as INITIAL_FOLDED, interactiveAt, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {PTY_STATE} from './pty-state.js';

const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const withRefs: Lane = {...lane('rate-limit'), nodes: lane('rate-limit').nodes.map((n, i) =>
  i === 0 ? {...n, ref: 'reports/impl.md'} : i === 1 ? {...n, ref: '/abs/tests.md'} : n)};

function ctxFor(state: PanelState, columns = 60, height = 40): Context {
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'rate-limit' ? withRefs : l))};
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: {total: 4, rows: 10}, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0)};
}

test('OSC 22 sequence: ESC ] 22 ; shape ESC \\', () => {
  assert.equal(pointerSeq('pointer'), '\x1b]22;pointer\x1b\\');
  assert.equal(pointerSeq('default'), '\x1b]22;default\x1b\\');
});

test('the pointer writes only on change, and reset gives default back once', () => {
  const out: string[] = [];
  const p = createPointer((s) => out.push(s));
  p.set('default');
  assert.deepEqual(out, [], 'the terminal starts at default: nothing to send');
  p.set('pointer'); p.set('pointer'); p.set('pointer');
  assert.deepEqual(out, [pointerSeq('pointer')], 'one write for many moves over targets');
  p.set('default'); p.set('default');
  p.reset();
  assert.deepEqual(out, [pointerSeq('pointer'), pointerSeq('default')]);
  p.set('pointer'); p.reset(); p.reset();
  assert.deepEqual(out.slice(2), [pointerSeq('pointer'), pointerSeq('default')], 'exit after a target: default once');
});

test('HERDR_GRAPH_PANEL_POINTER=off turns the pointer shape off', () => {
  assert.equal(pointerEnabled({}), true);
  for (const v of ['off', 'OFF', '0', 'false', 'no']) assert.equal(pointerEnabled({HERDR_GRAPH_PANEL_POINTER: v}), false, v);
  assert.equal(pointerEnabled({HERDR_GRAPH_PANEL_POINTER: 'on'}), true);
});

test('shape decision: caret, [collapse], a lane row and a chip are interactive; a blank cell is not', () => {
  // a pane tall enough that line 60 is the footer, under every list row
  const ctx = {...ctxFor(INITIAL, 60, 61), chips: [{line: 60, from: 40, to: 48, intent: {type: 'help' as const}}]};
  const lanes = ctx.rows.findIndex((r) => r.kind === 'lane');
  assert.ok(interactiveAt(INITIAL, lanes, 0, ctx), 'a lane caret');
  const h = ctx.rows.findIndex((r) => r.kind === 'header' && groupButtons(r, ctx.layout.listWidth).length > 0);
  const b = groupButtons(ctx.rows[h] as Extract<Row, {kind: 'header'}>, ctx.layout.listWidth)[0];
  assert.ok(b && interactiveAt(INITIAL, h, b.from, ctx), 'a group button');
  assert.equal(ctx.rows[h]?.kind === 'header' && ctx.rows[h].section, 'needs', 'the first header with buttons: NEEDS YOU');
  assert.ok(interactiveAt(INITIAL, h, 0, ctx), 'the NEEDS YOU header\'s title folds the section: a target');
  const other = ctx.rows.findIndex((r) => r.kind === 'header' && r.section !== 'needs');
  assert.equal(interactiveAt(INITIAL, other, 0, ctx), false, 'another header\'s title is no target');
  assert.ok(interactiveAt(INITIAL, 60, 41, ctx), 'a footer chip');
  assert.equal(interactiveAt(INITIAL, 60, 10, ctx), false, 'the status text left of the chips');
  assert.equal(interactiveAt(INITIAL, ctx.rows.length + 1, 4, ctx), false, 'blank room under the last row');
  // the hover intent stores the shape, with no new state while it stays the same
  const [over] = update(INITIAL, {type: 'hover', line: lanes, col: 0}, ctx);
  assert.equal(over.pointer, 'pointer');
  const [still] = update(over, {type: 'hover', line: lanes, col: 1}, ctx);
  assert.equal(still, over, 'same shape, same row: the same state, no redraw');
  const [off] = update(over, {type: 'hover', line: ctx.rows.length + 1, col: 4}, ctx);
  assert.equal(off.pointer, 'default');
});

test('shape and click agree on every list cell: pointer exactly where a click changes something', () => {
  const ctx = ctxFor(INITIAL);
  for (let line = 0; line < ctx.rows.length + 2; line++) {
    for (let col = 0; col < ctx.layout.listWidth; col++) {
      const [next, effect] = update(INITIAL, {type: 'click', line, col}, ctx);
      const acts = next !== INITIAL || effect !== null;
      assert.equal(interactiveAt(INITIAL, line, col, ctx), acts, `line ${line} col ${col}`);
    }
  }
});

test('popup: its buttons are interactive; the box body and the outside are not', () => {
  const s: PanelState = {...INITIAL, popup: {kind: 'confirm', key: laneKey(withRefs), verb: 'close'}};
  const ctx = {...ctxFor(s), columns: 60};
  let found = false;
  for (let line = 0; line < 20; line++) {
    for (let col = 0; col < 60; col++) {
      if (!interactiveAt(s, line, col, ctx)) continue;
      found = true;
      const [next, effect] = update(s, {type: 'click', line, col}, ctx);
      assert.ok(next !== s || effect !== null, `a pointer cell acts (line ${line} col ${col})`);
    }
  }
  assert.ok(found, '[Enter yes] [Esc no] show the pointer');
  assert.equal(interactiveAt(s, 30, 5, ctx), false, 'outside the box');
});

test('report tab keyboard path: . moves the file cursor, Enter opens that file, the file line shows it', () => {
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'report'};
  const ctx = ctxFor(s, 80);
  const [first, e0] = update(s, {type: 'activate'}, ctx);
  assert.deepEqual(e0, {type: 'openUrl', url: '/work/example-app/reports/impl.md'}, 'Enter opens the first file');
  assert.equal(first, s);
  const [next] = update(s, {type: 'reportFile', delta: 1}, ctx);
  assert.equal(next.fileCursor, 1);
  const [, e1] = update(next, {type: 'activate'}, ctx);
  assert.deepEqual(e1, {type: 'openUrl', url: '/abs/tests.md'});
  const head = lineText(detailLines(withRefs, 'report', FIXTURE.now, 80, 1)[0] ?? []);
  assert.match(head, /^‹ 2\/2 › +tests +\/abs\/tests\.md$/, 'the file line names the selected file and its place');
  const [tab] = update(next, {type: 'tab', delta: 1}, ctx);
  assert.equal(tab.fileCursor, 0, 'a new tab starts at the first file');
});

// ---- PTY: the bundle writes the sequence once on enter, default on leave and on exit ----

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const count = (s: string, sub: string): number => s.split(sub).length - 1;

async function pty(env: NodeJS.ProcessEnv, steps: (send: (s: string) => Promise<void>, out: () => string) => Promise<void>): Promise<string> {
  const child = spawn('script', ['-qfc', `stty cols 60 rows 30; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore'], env: {...process.env, ...env}});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const exited = new Promise<void>((r) => child.on('exit', () => r()));
  try {
    await sleep(1200);
    assert.match(out, /NEEDS YOU/, 'the panel drew its first frame');
    await steps(async (s) => { child.stdin.write(s); await sleep(250); }, () => out);
    child.stdin.write('\x03');
    await Promise.race([exited, sleep(2000)]);
  } finally {
    child.kill('SIGKILL');
  }
  return out;
}

// motion (button 35 = 3 + 32) at pane column x, line y (1-based); the list starts at line 1, column 2
const motion = (x: number, y: number): string => `\x1b[<35;${x};${y}M`;

test('PTY: pointer once on enter, default on leave, default on exit', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const rows = buildRows(FIXTURE, {flipped: new Set(), allClosed: false, filter: '', width: 58});
  const CARD = 7; // the next move card under the strip (30 rows: the full card, with a Reason of 3 lines beside its id and its also: line)
  const laneLine = rows.findIndex((r) => r.kind === 'lane') + 2 + CARD; // under the top tabs
  const blank = rows.findIndex((r) => r.kind === 'header' && r.section !== 'needs') + 2 + CARD; // a section header's title (not NEEDS YOU, which folds): no target
  let afterLeave = '';
  const out = await pty({}, async (send, cur) => {
    await send(motion(2, laneLine));
    await send(motion(3, laneLine));
    await send(motion(2, laneLine));
    assert.equal(count(cur(), pointerSeq('pointer')), 1, 'pointer once, for three moves over the caret');
    await send(motion(3, blank));
    await send(motion(4, blank));
    afterLeave = cur();
  });
  assert.equal(count(afterLeave, pointerSeq('default')), 1, 'default once on leave');
  assert.equal(count(out, pointerSeq('pointer')), 1);
  // a pointer before exit comes back as default
  const out2 = await pty({}, async (send) => { await send(motion(2, laneLine)); });
  assert.ok(out2.lastIndexOf(pointerSeq('default')) > out2.lastIndexOf(pointerSeq('pointer')), 'default after the last pointer, on exit');
  const off = await pty({HERDR_GRAPH_PANEL_POINTER: 'off'}, async (send) => { await send(motion(2, laneLine)); });
  assert.equal(count(off, '\x1b]22;'), 0, 'HERDR_GRAPH_PANEL_POINTER=off sends no OSC 22');
});
