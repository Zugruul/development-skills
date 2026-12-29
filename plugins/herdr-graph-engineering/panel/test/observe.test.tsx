// The observability tab (5): a sub-tab row under the tab bar (metrics, timeline, audit, events,
// charts, costs), clickable and stepped with ← → , . ; every number with its source and coverage; the
// audit filterable with < > or a click; events.jsonl shown only as notifications; small charts.
import assert from 'node:assert/strict';
import {mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {auditEntry, laneEvents, OBS_TABS} from '../src/model/observe.js';
import {bar, obsSegments, spark} from '../src/model/observe-cells.js';
import {buildRows} from '../src/model/rows.js';
import {tabSegments, targetAt} from '../src/model/targets-cells.js';
import type {Lane} from '../src/model/types.js';
import {KEY_HELP, keyToIntent} from '../src/input/keys.js';
import {readTail} from '../src/source/bounded-read.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';

const text = (lines: readonly Line[]): string[] => lines.map(lineText);
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const obs = (l: Lane, tab: (typeof OBS_TABS)[number], extra: object = {}): string[] =>
  text(detailLines(l, 'observe', FIXTURE.now, 80, 0, {obsTab: tab, ...extra}));

function ctxFor(state: PanelState, columns = 100, height = 40): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(FIXTURE.lanes.map((x) => [laneKey(x), x])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0, state.zoom), columns, now: FIXTURE.now, peers: FIXTURE.lanes};
}

test('tab 5: key 5 opens it, the tab bar names it, Tab reaches it, the help names keys 1-7', () => {
  assert.deepEqual(keyToIntent('5', {} as Key, 'list'), {type: 'tabTo', tab: 'observe'});
  const l = lane('rate-limit');
  const segs = tabSegments(l, 'observe', 200);
  assert.ok(segs.some((s) => s.tab === 'observe' && s.text === ' 5 observability ' && s.active), segs.map((s) => s.text).join('|'));
  assert.ok(tabSegments(l, 'graph', 40).some((s) => s.tab === 'observe'), 'the tab stays on screen at 40 columns');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'info'};
  const [next] = update(at, {type: 'tab', delta: 1}, ctxFor(at));
  assert.equal(next.tab, 'observe');
  assert.ok(KEY_HELP.some(([k, v]) => k.includes('1-7') && v.includes('observability')));
});

test('sub-tab row: full names when they fit, shorter forms when narrow; a click on a name shows that sub-tab', () => {
  assert.deepEqual(obsSegments('metrics', 80).map((s) => s.text), [' metrics ', ' timeline ', ' audit ', ' events ', ' charts ', ' costs ']);
  const narrow = obsSegments('audit', 32);
  assert.ok(narrow.reduce((n, s) => n + s.text.length, 0) <= 32 && narrow.find((s) => s.active)?.text === ' audit ', narrow.map((s) => s.text).join('|'));
  const l = lane('rate-limit');
  const state: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'observe'};
  const ctx = ctxFor(state);
  const d = ctx.layout.detail;
  assert.ok(d);
  // " metrics " then " timeline ": a click on the second name
  const hit = targetAt(state, {layout: ctx.layout, lane: l, now: FIXTURE.now}, d.top + 2, d.left + 10);
  assert.deepEqual(hit?.intent, {type: 'obsTab', tab: 'timeline'});
  const [next] = update(state, {type: 'click', line: d.top + 2, col: d.left + 10}, ctx);
  assert.equal(next.obsTab, 'timeline');
});

test('keys: ← → and , . step the sub-tab (wrapping), t shows the timeline, < > step the audit filter', () => {
  const l = lane('rate-limit');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'observe'};
  const ctx = ctxFor(at);
  assert.equal(update(at, {type: 'fold', open: true}, ctx)[0].obsTab, 'timeline');
  assert.equal(update(at, {type: 'fold', open: false}, ctx)[0].obsTab, 'costs', 'wraps');
  assert.equal(update(at, {type: 'reportFile', delta: 1}, ctx)[0].obsTab, 'timeline');
  assert.equal(update(at, {type: 'timeView'}, ctx)[0].obsTab, 'timeline');
  assert.equal(update(at, {type: 'timeView'}, ctx)[0].tab, 'observe', 't stays in the tab');
  const audit = {...at, obsTab: 'audit' as const};
  assert.equal(update(audit, {type: 'nodeStep', delta: 1}, ctx)[0].auditFilter, 'state');
  assert.equal(update(audit, {type: 'nodeStep', delta: -1}, ctx)[0].auditFilter, 'merges');
  assert.match(update(at, {type: 'nodeStep', delta: 1}, ctx)[0].message, /audit sub-tab/);
});

test('metrics: each block names its source; coverage shows; an older view says engine too old', () => {
  const t = obs(lane('rate-limit'), 'metrics');
  for (const h of ['Node run times', 'Retries', 'Waits for you', 'Answers today', 'Gate times', 'Review rounds', 'Time in each lane state', 'Decisions without you']) {
    assert.ok(t.includes(h), `${h}:\n${t.join('\n')}`);
  }
  assert.ok(t.some((l) => /nodes\[\]\.runs: the last 10 runs/.test(l)), 'the run source');
  assert.ok(t.some((l) => /^ {2}impl +last 40m 00s .*1 run/.test(l)), t.join('\n'));
  assert.ok(t.some((l) => /^ {2}tests +212 ok, 3 fail · runs 45m 00s/.test(l)), 'the gate counts and time');
  assert.ok(t.some((l) => /^ {2}tests +↺0 · →impl on fail: 1/.test(l)), 'a taken retry edge');
  assert.ok(t.some((l) => /^ {2}by orchestrator +1/.test(l)), 'its decision');
  assert.ok(t.some((l) => /3 spans/.test(l)), 'the state spans coverage');
  const old: Lane = {...lane('rate-limit'), nodes: lane('rate-limit').nodes.map(({runs: _r, runs_total: _t, loops: _l, ...n}) => n), answer_stats: undefined, flow: undefined, decisions: undefined};
  const o = obs(old, 'metrics');
  assert.ok(o.filter((l) => /n\/a: engine too old/.test(l)).length >= 4, o.join('\n'));
});

test('timeline: the time view of the graph tab', () => {
  const t = obs(lane('rate-limit'), 'timeline');
  assert.match(t[0] ?? '', /time view of the graph tab/);
  assert.ok(t.some((l) => /span .*│ now/.test(l)), t.join('\n'));
});

test('audit: history and decide.sh records, newest first, who acted, the coverage, filters by chip and by kind', () => {
  const l = lane('rate-limit');
  const t = obs(l, 'audit');
  assert.match(t[0] ?? '', /filter \[all 12\] \[state 3\] \[nodes 5\] \[asks 2\] \[decisions 1\] \[merges 0\]/);
  assert.ok(t.some((x) => /the last 11 of 14 lines of the lane file/.test(x) && /decide\.sh records: 1/.test(x)), t.join('\n'));
  const first = t.findIndex((x) => /tests: 3 failing/.test(x));
  const oldest = t.findIndex((x) => /queued -> working/.test(x));
  assert.ok(first > 0 && oldest > first, 'newest first');
  assert.ok(t.some((x) => /orch +decided retry at tests: retry impl/.test(x)), 'a record of the orchestrator');
  assert.ok(t.some((x) => /user +answer by user: keep the limiter/.test(x)), 'the user answered');
  assert.ok(t.some((x) => /engine +state working -> reviewing/.test(x)), 'a state move is the engine');
  const st = obs(l, 'audit', {auditFilter: 'state'});
  assert.equal(st.filter((x) => /^\d\d-\d\d \d\d:\d\d /.test(x)).length, 3, st.join('\n'));
  // a click on a chip filters
  const lines = detailLines(l, 'observe', FIXTURE.now, 80, 0, {obsTab: 'audit'});
  assert.ok(lines[0]?.some((s) => s.filter === 'decisions'), 'the chips carry their filter');
  // an older view: the last lines of recent, and it says so
  const old: Lane = {...l, audit: undefined, history_total: undefined, decisions: undefined};
  assert.ok(obs(old, 'audit').some((x) => /n\/a: engine too old: only the last 2 lines/.test(x)));
});

test('audit: the record prefix decides the kind and who acted, never the words after it', () => {
  const nodes = ['impl', 'tests', 'review'];
  const at = (text: string): [string, string] => { const e = auditEntry(`2026-11-30T10:00:00Z ${text}`, nodes); return [e.kind, e.who]; };
  // answers: the author from "answer by user|afk" only; words like merge, user, AFK in the answer change nothing
  assert.deepEqual(at('answer by user: merge this now'), ['asks', 'user']);
  assert.deepEqual(at('answer by user: let AFK decide the rest'), ['asks', 'user']);
  assert.deepEqual(at('answer by afk: the user said merge'), ['asks', 'orch']);
  assert.deepEqual(at('answer by orchestrator: port 1'), ['asks', 'orch']);
  assert.deepEqual(at('answer: AFK decision by the orchestrator: option 1'), ['asks', ''], 'an older answer has no author');
  // questions and withdrawals
  assert.deepEqual(at('question from impl: merge or wait for the user?'), ['asks', '']);
  assert.deepEqual(at('question 2 put to the user'), ['asks', '']);
  assert.deepEqual(at('question 1 withdrawn: stale: the PR merged'), ['asks', '']);
  assert.deepEqual(at('cleanup question withdrawn'), ['asks', '']);
  // node results and retries
  assert.deepEqual(at('review asked for changes, retry impl 1/3'), ['nodes', 'engine']);
  assert.deepEqual(at('tests failed, retry impl 2/3'), ['nodes', 'engine']);
  assert.deepEqual(at('impl done pass merged the user config'), ['nodes', 'engine']);
  // a skip names who skipped it right after the status (lane.sh node --by)
  assert.deepEqual(at('review skipped by user - the user said ship it'), ['nodes', 'user']);
  assert.deepEqual(at('tests skipped by agent - no tests for docs'), ['nodes', 'agent']);
  for (const by of ['merge', 'when', 'blocked', 'setting']) assert.deepEqual(at(`review skipped by ${by}`), ['nodes', 'engine'], by);
  assert.deepEqual(at('tests done pass - asked by user and agent'), ['nodes', 'engine'], 'actor names in a note change nothing');
  assert.deepEqual(at('impl failed fail - skipped by user earlier'), ['nodes', 'engine']);
  // merges: only merge.sh and settle records
  assert.deepEqual(at('note: merged by the user\'s word, checks bypassed: ship it'), ['merges', 'user']);
  assert.deepEqual(at('note: auto-merged https://github.com/o/r/pull/3 at abc1234'), ['merges', 'engine']);
  assert.deepEqual(at('settled: the PR merged; nodes not done skipped by merge, open questions withdrawn'), ['merges', 'engine']);
  assert.deepEqual(at('note: the user wants a merge after AFK'), ['other', ''], 'a free note is no merge and names no actor');
  assert.deepEqual(at('state working -> merged: PR #3 merged'), ['state', 'engine']);
  assert.deepEqual(at('plan done pass'), ['other', ''], 'not a node of this lane');
});

test('metrics: an unknown latest run shows end unknown, not the time of an earlier run', () => {
  const l = lane('rate-limit');
  const impl = l.nodes.find((n) => n.node === 'impl');
  assert.ok(impl);
  const runs = [{s: '2026-11-30T20:00:00Z', e: null, result: 'unknown'}, {s: '2026-11-30T19:00:00Z', e: '2026-11-30T19:00:10Z', result: 'pass'}];
  const t = obs({...l, nodes: l.nodes.map((n) => (n.node === 'impl' ? {...n, runs, runs_total: 2} : n))}, 'metrics');
  const row = t.find((x) => /^ {2}impl +last/.test(x)) ?? '';
  assert.match(row, /last end unknown/, t.join('\n'));
  assert.match(row, /max 10s/, 'the known run still counts for the max');
});

test('events: only this lane\'s notifications, newest first, labelled as notifications; a missing log says so', () => {
  const l = lane('rate-limit');
  const log = [
    {at: 1, time: '2026-11-30T20:00:00Z', session: 's', kind: 'opened', repo: l.root, lane: 'rate-limit', node: 'tests', reason: 'awaiting-user', run: '', ref: '', reminders: 0},
    {at: 2, time: '2026-11-30T20:05:00Z', session: 's', kind: 'opened', repo: l.root, lane: 'other', node: '', reason: 'x', run: '', ref: '', reminders: 0},
    {at: 3, time: '2026-11-30T20:06:00Z', session: 's', kind: 'opened', repo: '/elsewhere', lane: 'rate-limit', node: '', reason: 'y', run: '', ref: '', reminders: 0},
    {at: 4, time: '2026-11-30T20:10:00Z', session: 's', kind: 'acked', repo: l.root, lane: 'rate-limit', node: 'tests', reason: 'awaiting-user', run: '', ref: 'r.md', reminders: 1},
  ].map((e) => JSON.stringify(e)).join('\n') + '\nnot json\n';
  const evs = laneEvents(log, l);
  assert.deepEqual(evs.map((e) => e.kind), ['acked', 'opened']);
  const t = obs(l, 'events', {events: {path: '/x/events.jsonl', state: 'ok', text: log, cut: false, size: log.length}});
  assert.match(t[0] ?? '', /^Notifications \(events\.jsonl\)/);
  assert.ok(t.some((x) => /not lane facts/.test(x)) && t.some((x) => /2 notifications of this lane/.test(x)), t.join('\n'));
  assert.ok(t.some((x) => /acked +tests · awaiting-user · reminder 1 · r\.md/.test(x)), t.join('\n'));
  assert.ok(obs(l, 'events', {events: {path: '/x', state: 'error', reason: 'no such file'}}).some((x) => /no event log yet/.test(x)));
  assert.match(obs(l, 'events', {events: {path: '/x', state: 'ok', text: log, cut: true, size: 9e6}}).join(' '), /older lines and\s+events\.jsonl\.1 not\s+read/);
});

test('readTail: the last bytes from a whole line, cut says so', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'obs-'));
  try {
    const f = join(dir, 'events.jsonl');
    writeFileSync(f, Array.from({length: 100}, (_, i) => `line ${i}`).join('\n') + '\n');
    const r = await readTail(f, 40);
    assert.ok(r.ok && r.cut && r.text.startsWith('line ') && r.text.endsWith('line 99\n'), JSON.stringify(r));
    assert.ok(r.ok && !r.text.split('\n')[0]?.match(/^\d/), 'no partial first line');
    const whole = await readTail(f, 1 << 20);
    assert.ok(whole.ok && !whole.cut && whole.text.startsWith('line 0\n'));
    assert.deepEqual(await readTail(join(dir, 'missing'), 10), {ok: false, reason: 'no such file'});
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('charts: bars per node, a sparkline per round, the hourly runs, the state times; each with its source', () => {
  assert.equal(spark([0, 1, null, 8]), '▁▂▒█');
  assert.equal(bar(5, 10, 10), '█████');
  assert.equal(bar(1, 1000, 10), '█', 'any value shows one cell');
  const t = obs(lane('rate-limit'), 'charts');
  for (const h of ['Run time per node (its last run)', 'Run time per round (oldest to newest)', 'Node runs started an hour, last 12 h', 'Time in each lane state']) assert.ok(t.includes(h), `${h}:\n${t.join('\n')}`);
  assert.ok(t.some((l) => /^ {2}tests +█+ 45m 00s/.test(l)), t.join('\n'));
  assert.ok(t.some((l) => /^ {2}land +· no run/.test(l)), 'a node with no run');
  assert.ok(t.some((l) => /runs_hourly: every run in the lane history/.test(l)));
  assert.ok(t.some((l) => /^ {2}▁+.*6 runs/.test(l)), 'the hourly sparkline');
});

test('every sub-tab fits 40 columns', () => {
  for (const tab of OBS_TABS) {
    for (const l of text(detailLines(lane('rate-limit'), 'observe', FIXTURE.now, 40, 0, {obsTab: tab}))) assert.ok(l.length <= 40, `${tab}: ${l}`);
  }
});
