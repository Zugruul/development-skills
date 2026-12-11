// [send] on a NEEDS YOU item whose action is a prompt the user sends (a session need with a
// prompt, e.g. /reload-plugins): it types the prompt into the orchestrator's pane and submits it with one Enter,
// as the prompt line's Enter does, and never sends "Start NEEDS YOU item". Other items keep [start].
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {itemButtons} from '../src/model/targets.js';
import type {OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {effectTarget, INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';
import {Screen} from './vt.js';
import {PTY_STATE} from './pty-state.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const RELOAD: OrchestratorNeed = {session: 'graph', id: 4, title: 'reload plugins (1.2.3)', text: 'Run /reload-plugins so the new version runs', prompts: ['/reload-plugins'], orchestrator: 'graph-main'};
const PLAIN: OrchestratorNeed = {session: 'graph', id: 5, title: 'Pick a release day', text: 'Pick a release day', prompts: []};
const SNAP: ViewSnapshot = {...FIXTURE, needs: [RELOAD, PLAIN]};

function ctxFor(state: PanelState, columns = 80): Context {
  const rows = buildRows(SNAP, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(SNAP.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, 40, state.mode), needs: SNAP.needs, now: SNAP.now};
}
const title = (rows: readonly Row[], id: number) => rows.find((r): r is Extract<Row, {kind: 'title'}> => r.kind === 'title' && r.dismiss.kind === 'orch' && r.dismiss.id === id);
const TYPE = {type: 'typePrompt', session: 'graph', entry: 4, index: 0, text: '/reload-plugins'};

test('label: a session need with a prompt shows [send]; every other NEEDS YOU item keeps [start]', () => {
  const rows = ctxFor(INITIAL).rows;
  const send = title(rows, 4);
  assert.ok(send);
  assert.deepEqual(itemButtons(send, new Map(), new Map()).map((b) => b.text), ['[send]', '[x]']);
  for (const r of rows) {
    if (r.kind !== 'title' || r === send) continue;
    assert.equal(itemButtons(r, new Map(), new Map())[0]?.text, '[start]', r.title);
  }
});

test('intent: a click on [send] and key s type the prompt (no startItem); [start] still starts', () => {
  const ctx = ctxFor(INITIAL);
  const w = ctx.layout.listWidth;
  const send = title(ctx.rows, 4);
  const plain = title(ctx.rows, 5);
  assert.ok(send && plain);
  const [, click] = update(INITIAL, {type: 'click', line: ctx.rows.indexOf(send), col: w - '[x]'.length - 1 - 3}, ctx);
  assert.deepEqual(click, TYPE);
  const [, key] = update({...INITIAL, cursorId: send.id}, {type: 'start'}, ctx);
  assert.deepEqual(key, TYPE);
  const [, start] = update({...INITIAL, cursorId: plain.id}, {type: 'start'}, ctx);
  assert.equal(start?.type, 'startItem');
});

test('marks: [send] shows … while its typePrompt runs, then ✓', async () => {
  assert.equal(effectTarget(TYPE as Parameters<typeof effectTarget>[0]), 'prompt:graph:4:0');
  let release: () => void = () => undefined;
  const app = render(<App source={new MockSource(SNAP)} effects={{run: () => new Promise((r) => { release = () => r(OK); })}} size={{columns: 80, rows: 30}} mouse={false}
    initial={{needsOpen: true, cursorId: title(ctxFor(INITIAL).rows, 4)?.id ?? null}} />);
  assert.match(strip(app.lastFrame()), /reload plugins \(1\.2\.3\)\s+\[send\] \[x\]/);
  app.stdin.write('s');
  await new Promise((r) => setTimeout(r, 5));
  assert.match(strip(app.lastFrame()), /\[send …\] \[x\]/);
  release();
  await new Promise((r) => setTimeout(r, 10));
  assert.match(strip(app.lastFrame()), /\[send ✓\] \[x\]/);
  app.unmount();
});

test('waiting: a queued prompt shows [waiting] with its reason; the next press cancels it; the end of the wait clears it', async () => {
  const WAIT = 'waiting: the orchestrator is busy; it is typed when the orchestrator is idle (press [send] again to cancel)';
  const CANCEL = 'cancelled: you pressed [send] again while it waited for the busy orchestrator; press [send] to queue it again';
  const send = title(ctxFor(INITIAL).rows, 4);
  assert.ok(send);
  assert.equal(itemButtons(send, new Map(), new Map([['prompt:graph:4:0', {ok: false, message: WAIT}]]))[0]?.text, '[waiting]');
  assert.equal(itemButtons(send, new Map(), new Map([['prompt:graph:4:0', {ok: false, message: 'not typed: x'}]]))[0]?.text, '[send ✗]');
  let report: (message: string, session?: string) => void = () => undefined;
  const answers = [{ok: false, message: WAIT}, {ok: true, message: CANCEL}, {ok: false, message: WAIT}];
  const app = render(<App source={new MockSource(SNAP)} effects={{run: async () => answers.shift() ?? OK, listen: (r) => { report = r; return () => undefined; }}}
    size={{columns: 140, rows: 30}} mouse={false} initial={{needsOpen: true, cursorId: send.id}} />);
  app.stdin.write('s');
  await new Promise((r) => setTimeout(r, 10));
  assert.match(strip(app.lastFrame()), /\[waiting\] \[x\]/);
  assert.ok(strip(app.lastFrame()).includes('waiting: the orchestrator is busy; it is typed when'));
  app.stdin.write('s');
  await new Promise((r) => setTimeout(r, 10));
  assert.ok(strip(app.lastFrame()).includes('cancelled: you pressed [send] again'));
  assert.match(strip(app.lastFrame()), /\[send ✓\] \[x\]/);
  app.stdin.write('s');
  await new Promise((r) => setTimeout(r, 10));
  assert.match(strip(app.lastFrame()), /\[waiting\] \[x\]/);
  report('not typed: it waited more than 60 s for the busy orchestrator; press [send] again', 'graph');
  await new Promise((r) => setTimeout(r, 10));
  assert.match(strip(app.lastFrame()), /reload plugins \(1\.2\.3\)\s+\[send\] \[x\]/);
  assert.ok(strip(app.lastFrame()).includes('not typed: it waited more than 60 s'));
  app.unmount();
});

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

test('PTY 80 columns: the reload-plugins row shows [send], no [start], and no ghost lines', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const COLS = 80;
  const ROWS = 24;
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec env XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screen = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  try {
    let lines: string[] = [];
    for (let i = 0; i < 50; i++) {
      lines = screen();
      if (lines.some((l) => /\[send\]/.test(l))) break;
      await sleep(100);
    }
    // the next move card shows the same need with its own [send] [x]: the list is under its dashed rule
    const rule = lines.findIndex((l) => /^\s*╌+\s*$/.test(l));
    assert.equal(lines.slice(0, rule).filter((l) => /\[send\] \[x\]/.test(l)).length, 1, `the card: one [send] [x]:\n${lines.join('\n')}`);
    const list = lines.slice(rule + 1);
    const row = list.find((l) => /reload/i.test(l) && /\[x\]/.test(l)) ?? '';
    assert.match(row, /\[send\] \[x\]\s*$/, `the reload-plugins title ends with [send] [x]:\n${lines.join('\n')}`);
    assert.doesNotMatch(row, /\[start/, 'no [start] on that row');
    assert.equal(list.filter((l) => /\[send/.test(l)).length, 1, `one [send] in the list:\n${lines.join('\n')}`);
    assert.equal(list.filter((l) => /▶ \/reload-plugins/.test(l)).length, 1, 'the prompt line shows once');
    assert.equal(list.filter((l) => /NEEDS YOU \(/.test(l)).length, 1, 'one NEEDS YOU header under the card: no ghost frame');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
  }
});
