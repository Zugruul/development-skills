// The graph tab's "Node:" box lists the selected node's files (report, result, summary, posting,
// gate log; a plan node also its Markdown and HTML views), each with a key (P H R J U F T L) and its
// short path. A key or a click opens the file. A node picked in the wide preview opens the detail,
// so the box scrolls to its last line.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, rmSync, utimesSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText} from '../src/model/lines.js';
import type {NodeFile} from '../src/model/node-file.js';
import {buildRows} from '../src/model/rows.js';
import type {GraphNode, Lane} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import type {Effects} from '../src/source/effects.js';
import {nodeFiles} from '../src/source/node-files.js';
import type {ViewSource} from '../src/source/view-source.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\]8;;[^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const proto = base.nodes[0] as GraphNode;
const node = (name: string, ref = ''): GraphNode => ({...proto, node: name, ref, needs: [], retry: null});

/** A lane "L" in a temporary repository, with plan, impl, impl-review and tests nodes. */
function fixture(): {dir: string; lane: Lane; reports: string; gates: string} {
  const dir = mkdtempSync(join(tmpdir(), 'node-files-'));
  const reports = join(dir, '.git', 'herdr-graph', 'reports');
  const gates = join(dir, '.git', 'herdr-graph', 'gates', 'L');
  mkdirSync(reports, {recursive: true});
  mkdirSync(gates, {recursive: true});
  for (const f of ['L-plan-20261204T100000.md', 'L-plan-20261204T110000.md', 'L-plan-20261204T110000.md.result.json', 'L-plan-20261204T110000-preview.html',
    'L-impl-review-20261204T120000.md', 'L-impl-review-20261204T120000.md.summary.md', 'L-impl-review-20261204T120000.md.summary.json', 'L-impl-review-20261204T120000.md.posting.md']) writeFileSync(join(reports, f), 'x');
  writeFileSync(join(gates, 'tests.123.log'), 'ok');
  const lane: Lane = {...base, lane: 'L', repo: dir, root: dir, questions: [],
    nodes: [node('plan', join(reports, 'L-plan-20261204T110000.md')), node('impl'), node('impl-review'), node('tests')]};
  return {dir, lane, reports, gates};
}

test('nodeFiles: the newest report with its round count, its result, the plan HTML; review summary and posting; a gate log', () => {
  const {dir, lane, reports, gates} = fixture();
  try {
    const plan = nodeFiles(lane, 'plan');
    assert.deepEqual(plan.map((f) => f.key), ['R', 'H', 'J']);
    assert.equal(plan[0]?.path, join(reports, 'L-plan-20261204T110000.md'), 'the newest round');
    assert.equal(plan[0]?.note, 'newest of 2 rounds');
    assert.equal(plan[1]?.path, join(reports, 'L-plan-20261204T110000-preview.html'));
    assert.deepEqual(nodeFiles(lane, 'impl-review').map((f) => f.key), ['R', 'U', 'F', 'T']);
    assert.deepEqual(nodeFiles(lane, 'impl'), [], 'impl does not take the files of impl-review');
    assert.deepEqual(nodeFiles(lane, 'tests').map((f) => [f.key, f.path]), [['L', join(gates, 'tests.123.log')]]);
    // with a plan approval question: its plan file and the HTML beside it come first
    writeFileSync(join(dir, 'L-plan-r2.md'), '# plan');
    writeFileSync(join(dir, 'L-plan-r2.html'), '<p>plan</p>');
    const asked: Lane = {...lane, questions: [{...(FIXTURE.lanes.flatMap((l) => l.questions)[0] as Lane['questions'][number]), purpose: 'plan-approval', ref: join(dir, 'L-plan-r2.md')}]};
    assert.deepEqual(nodeFiles(asked, 'plan').map((f) => [f.key, f.path]),
      [['P', join(dir, 'L-plan-r2.md')], ['H', join(dir, 'L-plan-r2.html')], ['R', join(reports, 'L-plan-20261204T110000.md')], ['J', join(reports, 'L-plan-20261204T110000.md.result.json')]]);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('nodeFiles: the files that an earlier lane of the same name left are not shown', () => {
  const {dir, lane, reports, gates} = fixture();
  try {
    const again: Lane = {...lane, created: '2026-12-04T10:30:00Z', nodes: lane.nodes.map((n) => ({...n, ref: ''}))};
    utimesSync(join(gates, 'tests.123.log'), new Date('2026-12-04T09:00:00Z'), new Date('2026-12-04T09:00:00Z'));
    assert.equal(nodeFiles(again, 'plan')[0]?.path, join(reports, 'L-plan-20261204T110000.md'));
    assert.equal(nodeFiles(again, 'plan')[0]?.note, undefined, 'the older round is of the earlier lane');
    assert.deepEqual(nodeFiles(again, 'tests'), [], 'its gate log too');
    assert.deepEqual(nodeFiles({...again, created: '2026-12-05T00:00:00Z'}, 'plan'), []);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('Node box: a plan node with a report and an HTML view shows both keys and the short paths; a node without files shows none', () => {
  const {dir, lane} = fixture();
  try {
    const text = (n: string): string[] => detailLines(lane, 'graph', FIXTURE.now, 120, 0, {height: 40, graphNode: n, files: nodeFiles(lane, n)}).map(lineText);
    const plan = text('plan');
    const keys = plan.find((l) => l.startsWith('files'));
    assert.ok(keys && keys.includes('[R report]') && keys.includes('[H plan html]') && keys.includes('[J result]'), plan.join('\n'));
    assert.ok(plan.some((l) => l.includes('R .git/herdr-graph/reports/L-plan-20261204T110000.md  newest of 2 rounds')), plan.join('\n'));
    assert.ok(plan.some((l) => l.includes('H .git/herdr-graph/reports/L-plan-20261204T110000-preview.html')));
    // each key of the row is a link to its file: a click opens it
    const segs = detailLines(lane, 'graph', FIXTURE.now, 120, 0, {height: 40, graphNode: 'plan', files: nodeFiles(lane, 'plan')}).flat();
    assert.ok(segs.some((s) => s.text.startsWith('[H') && s.open?.endsWith('-preview.html')));
    const impl = text('impl');
    assert.ok(impl.some((l) => l === 'Node: impl'));
    assert.ok(!impl.some((l) => l.startsWith('files')), impl.join('\n'));
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

const FILES: readonly NodeFile[] = [{key: 'R', label: 'report', path: '/r/L-plan-1.md'}, {key: 'H', label: 'plan html', path: '/r/L-plan-1-preview.html'}];

function ctxFor(state: PanelState, nodeFilesOf: readonly NodeFile[] = FILES): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 98});
  return {rows, lanes: new Map(FIXTURE.lanes.map((x) => [laneKey(x), x])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(100, 40, state.mode, 0, state.zoom), columns: 100, now: FIXTURE.now, peers: FIXTURE.lanes, nodeFiles: nodeFilesOf};
}

test('keys: P H R J U F T L open the file with that key; a missing key says so; outside the graph tab they say where they act', () => {
  for (const k of ['P', 'H', 'R', 'J', 'U', 'F', 'T', 'L']) assert.deepEqual(keyToIntent(k, {} as Key, 'list'), {type: 'nodeFile', key: k});
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(base)}`, mode: 'detail', tab: 'graph'};
  const [, html] = update(at, {type: 'nodeFile', key: 'H'}, ctxFor(at));
  assert.deepEqual(html, {type: 'openUrl', url: '/r/L-plan-1-preview.html', missing: 'plan html: /r/L-plan-1-preview.html is gone'});
  const [none, no] = update(at, {type: 'nodeFile', key: 'T'}, ctxFor(at));
  assert.equal(no, null);
  assert.match(none.message, /no such file/);
  const rep: PanelState = {...at, tab: 'report'};
  const [r, re] = update(rep, {type: 'nodeFile', key: 'R'}, ctxFor(rep));
  assert.equal(re, null);
  assert.match(r.message, /graph tab/);
});

const NO_EFFECTS: Effects = {run: async () => ({ok: true, message: ''})};
const src: ViewSource = {current: () => FIXTURE, subscribe: () => () => {}};
const indicator = (frame: string | undefined): string => strip(frame).split('\n').find((l) => /lines \d+–\d+ of \d+/.test(l)) ?? '';

test('mounted: H in the graph tab opens the plan HTML through the opener (mocked)', async () => {
  const seen: Effect[] = [];
  const app = render(<App initial={{needsOpen: true}} source={src} effects={NO_EFFECTS} size={{columns: 140, rows: 44}} mouse={false} onEffect={(e) => seen.push(e)} filesOf={() => FILES} />);
  try {
    await sleep(40);
    for (const k of ['n', 'n', '\r', '1']) { app.stdin.write(k); await sleep(25); }
    assert.ok(strip(app.lastFrame()).includes('[H plan html]'), strip(app.lastFrame()));
    app.stdin.write('H');
    await sleep(40);
    assert.ok(seen.some((e) => e.type === 'openUrl' && e.url === '/r/L-plan-1-preview.html'), JSON.stringify(seen));
  } finally {
    app.unmount();
  }
});

test('scroll: a node picked in the wide preview opens the detail, and G reaches the last line of the Node box', async () => {
  const preview: PanelState = {...INITIAL, cursorId: `L${laneKey(base)}`, mode: 'list', tab: 'graph'};
  const [picked] = update(preview, {type: 'nodeSelect', node: 'impl'}, ctxFor(preview));
  assert.equal(picked.mode, 'detail', 'the preview never scrolls: the pick opens the detail');
  assert.equal(picked.detailScroll, 0);
  const app = render(<App initial={{needsOpen: true}} source={src} effects={NO_EFFECTS} size={{columns: 140, rows: 18}} mouse={false} filesOf={() => FILES} />);
  try {
    await sleep(40);
    for (const k of ['n', 'n', '>']) { app.stdin.write(k); await sleep(25); }
    assert.match(indicator(app.lastFrame()), /lines 1–\d+ of \d+/, strip(app.lastFrame()));
    app.stdin.write('G');
    await sleep(40);
    const m = /lines (\d+)–(\d+) of (\d+)/.exec(indicator(app.lastFrame()));
    assert.ok(m && m[2] === m[3], `the last line shows: ${indicator(app.lastFrame())}`);
    assert.ok(strip(app.lastFrame()).includes('map layout:'), 'the graph tab\'s last line is on screen');
  } finally {
    app.unmount();
  }
});

test('mounted: the node files are looked up once per snapshot and node, never on each key', async () => {
  const calls: string[] = [];
  const app = render(<App initial={{needsOpen: true}} source={src} effects={NO_EFFECTS} size={{columns: 140, rows: 40}} mouse={false} filesOf={(l, n) => { calls.push(`${l.lane}/${n}`); return FILES; }} />);
  try {
    await sleep(40);
    for (const k of ['n', '\r', '1']) { app.stdin.write(k); await sleep(25); }
    const before = calls.length;
    assert.ok(before > 0, 'the graph tab looked up its node files');
    for (let i = 0; i < 10; i++) { app.stdin.write(i % 2 ? 'k' : 'j'); await sleep(10); }
    app.stdin.write('G');
    await sleep(40);
    assert.equal(calls.length, before, `no lookup on a key: ${calls.slice(before).join(', ')}`);
    app.stdin.write('>');
    await sleep(40);
    assert.equal(calls.length, before + 1, `a new node: one lookup: ${calls.join(', ')}`);
    assert.equal(calls[calls.length - 1], 'checkout-retry/tests');
  } finally {
    app.unmount();
  }
});
