// Panel-ux PR 4: the time view of the graph tab (t), the overview strip (m) and the stats
// popup (M). Every number comes from view.json, as the engine counted it over the whole
// lane file (src/view.sh); a number that may miss records says so, and an old view.json
// without the new fields shows "n/a: engine too old", never 0.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText, type Line} from '../src/model/lines.js';
import {hourlyBuckets, median, slowNode, statItems} from '../src/model/stats.js';
import {overviewLine, statsLines} from '../src/model/stats-cells.js';
import {timeLines} from '../src/model/time-lines.js';
import type {GraphNode, Lane, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {App} from '../src/ui/App.js';
import {typed} from './typed.js';
import {OK} from './ok.js';

process.env.TZ = 'UTC';
const NOW = '2026-06-15T14:30:00Z';
const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const WIN = {day_start: 1781481600, hour_start: 1781532000, hours: 12};

// a view.json entry as the engine writes it (src/view.sh), with the PR 4 fields
function entry(lane: string, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    view_version: 1, lane, repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', branch: `feat/${lane}`, idea: 'x',
    owner: 'orch', question: '', questions: [], attention: [], recent: [], prs: [],
    nodes: [
      {node: 'impl', status: 'done', result: 'pass', retries: 1, started_at: '2026-06-15T12:00:00Z', ended_at: '2026-06-15T13:00:00Z',
        runs: [{s: '2026-06-15T12:00:00Z', e: '2026-06-15T13:00:00Z', result: 'pass'}, {s: '2026-06-15T10:00:00Z', e: '2026-06-15T11:00:00Z', result: 'fail'}], runs_total: 2},
      {node: 'tests', status: 'running', started_at: '2026-06-15T13:10:00Z', ended_at: null,
        runs: [{s: '2026-06-15T13:10:00Z', e: null, result: 'running'}], runs_total: 1,
        gate: {ok: 212, fail: 3, elapsed: 1200, finished: false, exit: null, last: 'test x', failed: ['a'], busy: false}},
      {node: 'review', status: 'waiting', started_at: null, ended_at: null, runs: [], runs_total: 0},
    ],
    stats_window: WIN, runs_hourly: [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 1],
    answer_stats: {answered_user: 4, answered_afk: 1, answered_unknown: 0, withdrawn: 2, wait_s_user: [60, 120, 600, 900]},
    entered_today: [],
    ...extra,
  };
}
const snapOf = (entries: readonly Record<string, unknown>[], now = NOW): ViewSnapshot =>
  ({lanes: parseView(JSON.stringify(entries)).lanes, needs: [], writtenAt: now, now});
const one = (e: Record<string, unknown>): Lane => parseView(JSON.stringify([e])).lanes[0] as Lane;

test('time view: one row a node, bars scaled to the lane span, a │ at now; every line fits at 40 and 100 columns', () => {
  const lane = one(entry('bars'));
  for (const width of [40, 100]) {
    const lines = timeLines(lane, NOW, width).map(lineText);
    for (const l of lines) assert.ok(l.length <= width, `fits ${width}: "${l}"`);
    const impl = lines.find((l) => l.includes('impl')) ?? '';
    const tests = lines.find((l) => /tests/.test(l)) ?? '';
    assert.match(impl, /█/, 'impl has run bars');
    assert.match(impl, /↺1/, 'its retries');
    assert.match(tests, /█.*│|│/, 'the open lane has a │ at now');
    assert.match(lines.join('\n'), /212 ok · 3 fail/, 'the gate counts of the running gate');
    assert.match(lines.find((l) => l.includes('review')) ?? '', /·/, 'a waiting node shows ·');
  }
  // at 100 columns impl's two runs are two bars with a gap between them
  const wide = timeLines(lane, NOW, 100).map(lineText).find((l) => l.includes('impl')) ?? '';
  assert.match(wide, /█+ +█+/);
});

test('time view: +n earlier runs when the engine kept 10 of more', () => {
  const runs = Array.from({length: 10}, (_, i) => ({s: `2026-06-15T13:${String(i * 5).padStart(2, '0')}:00Z`, e: `2026-06-15T13:${String(i * 5 + 2).padStart(2, '0')}:00Z`, result: 'fail'})).reverse();
  const lane = one(entry('many', {nodes: [{node: 'impl', status: 'failed', retries: 13, runs, runs_total: 14, started_at: runs[0]?.s, ended_at: runs[0]?.e}]}));
  assert.match(text(timeLines(lane, NOW, 80)), /\+4 earlier runs/);
});

test('time view: an old view.json without runs draws the last run only and says the engine is too old', () => {
  const old = one({...entry('old'), nodes: [{node: 'impl', status: 'done', result: 'pass', started_at: '2026-06-15T12:00:00Z', ended_at: '2026-06-15T13:00:00Z'}]});
  const t = text(timeLines(old, NOW, 80));
  assert.match(t, /n\/a: engine too old/);
  assert.match(t, /█/, 'the last run still has its bar');
});

test('time view: a queued lane shows its start condition', () => {
  const q = one(entry('q', {section: 'queued', start: {after: 'merged:auth', text: 'starts after lane auth merges', brief: '', error: ''}}));
  assert.match(text(timeLines(q, NOW, 60)), /waits for: starts after lane auth merges/);
});

test('t switches the graph tab between its map (PR 6) and the time view; detailLines draws the chosen one', () => {
  assert.deepEqual(keyToIntent('t', {} as Key, 'list'), {type: 'timeView'});
  assert.deepEqual(keyToIntent('m', {} as Key, 'list'), {type: 'strip'});
  assert.deepEqual(keyToIntent('M', {} as Key, 'list'), {type: 'stats'});
  assert.deepEqual(typed('t'), [{type: 'text', text: 't'}], 'a text field keeps t as text');
  const lane = one(entry('sw'));
  assert.doesNotMatch(text(detailLines(lane, 'graph', NOW, 80)), /span/, 'the map by default');
  assert.match(text(detailLines(lane, 'graph', NOW, 80, -1, {graphView: 'time'})), /span/);
  const snap = snapOf([entry('sw')]);
  const inputs = {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: 80, paneRows: 30, listWidth: 78, rowsFor: createRowsCache()};
  let s: PanelState = {...INITIAL, cursorId: `L${laneKey(lane)}`, mode: 'detail', tab: 'info'};
  [s] = update(s, {type: 'timeView'}, contextFor(s, inputs));
  assert.equal(s.tab, 'graph', 't from another tab shows the graph tab');
  assert.equal(s.graphView, 'time');
  [s] = update(s, {type: 'timeView'}, contextFor(s, inputs));
  assert.equal(s.graphView, 'map', 't again gives the map back');
});

test('slow-node mark: over twice the median of 3 or more earlier runs of the same node name; the median of the last 10 runs is said', () => {
  const done = (lane: string, mins: number, total = 1): Record<string, unknown> => entry(lane, {nodes: [{node: 'tests', status: 'done', result: 'pass',
    runs: [{s: '2026-06-15T10:00:00Z', e: new Date(Date.parse('2026-06-15T10:00:00Z') + mins * 60_000).toISOString().replace('.000', ''), result: 'pass'}], runs_total: total}]});
  const slow = entry('slow', {nodes: [{node: 'tests', status: 'running', started_at: '2026-06-15T14:00:00Z', runs: [{s: '2026-06-15T14:00:00Z', e: null, result: 'running'}], runs_total: 1}]});
  const snap = snapOf([done('a', 10), done('b', 12), done('c', 14), slow]);
  const lane = snap.lanes.find((l) => l.lane === 'slow') as Lane;
  const node = lane.nodes[0] as GraphNode;
  const s = slowNode(lane, node, snap.lanes, NOW);
  assert.ok(s, '30m against a median of 12m is slow');
  assert.equal(s?.medianS, 720);
  assert.equal(s?.limited, false);
  assert.match(text(timeLines(lane, NOW, 80, snap.lanes)), /⏱/);
  assert.equal(slowNode(lane, node, snapOf([done('a', 10), done('b', 12), slow]).lanes, NOW), null, 'two earlier runs are not enough');
  const limited = snapOf([done('a', 10, 14), done('b', 12), done('c', 14), slow]);
  assert.equal(slowNode(limited.lanes[3] as Lane, node, limited.lanes, NOW)?.limited, true);
  assert.match(text(timeLines(limited.lanes[3] as Lane, NOW, 80, limited.lanes)), /median of the last 10 runs/);
});

test('median: n/a under 3 values', () => {
  assert.equal(median([1, 2]), null);
  assert.equal(median([3, 1, 2]), 2);
  assert.equal(median([4, 1, 2, 3]), 2.5);
});

test('stats popup: the numbers equal the engine sums, each line names its source and coverage', () => {
  const snap = snapOf([
    entry('a', {entered_today: [{to: 'done', at: '2026-06-15T09:00:00Z'}, {to: 'closed', at: '2026-06-15T10:00:00Z'}], section: 'closed'}),
    entry('b', {answer_stats: {answered_user: 3, answered_afk: 2, answered_unknown: 2, withdrawn: 1, wait_s_user: [30, 3000, 9000]},
      prs: [{number: 7, url: 'https://github.com/o/r/pull/7', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null,
        checks: [{name: 'lint', status: 'COMPLETED', conclusion: 'FAILURE'}, {context: 'ci/x', state: 'ERROR'}, {name: 'ok', status: 'COMPLETED', conclusion: 'SUCCESS'}]}]}),
  ]);
  const t = text(statsLines(snap, 80));
  assert.match(t, /entered DONE, MERGED or CLOSED today\s+1 lane/, 'one lane counts once');
  assert.match(t, /a → done 09:00, closed 10:00/, 'its transitions are listed');
  assert.match(t, /your answers today\s+7/);
  assert.match(t, /\+ 2 with no author recorded \(before --by\)/);
  assert.match(t, /median time to your answer\s+10m 00s/, 'the median of all 7 waits (600 s)');
  assert.match(t, /orchestrator answers today\s+3/);
  assert.match(t, /withdrawn or dismissed today\s+3/);
  assert.match(t, /longest-running node now\s+a · tests 1h 20m|longest-running node now\s+b · tests 1h 20m/);
  assert.match(t, /open retries\s+1 node/, 'the closed lane a is not counted');
  assert.match(t, /failed checks\s+2/);
  assert.match(t, /node runs started an hour, last 12 h/);
  assert.match(t, /lanes in view; a cleared lane is gone/);
  for (const l of statsLines(snap, 60)) assert.ok(lineText(l).length <= 60, 'fits');
});

test('stats popup: the median says n/a under 3 values and n/a (incomplete) when a lane sent fewer waits than its total', () => {
  const few = snapOf([entry('a', {answer_stats: {answered_user: 2, answered_afk: 0, answered_unknown: 0, withdrawn: 0, wait_s_user: [60, 120]}})]);
  assert.match(text(statsLines(few, 80)), /median time to your answer\s+n\/a \(under 3 values\)/);
  const capped = snapOf([entry('a', {answer_stats: {answered_user: 520, answered_afk: 0, answered_unknown: 0, withdrawn: 0, wait_s_user: Array(500).fill(60), wait_total: 520}})]);
  assert.match(text(statsLines(capped, 80)), /median time to your answer\s+n\/a \(incomplete\)/);
});

test('stats popup: an old view.json without the new fields shows n/a: engine too old, never 0', () => {
  const bare = (l: string): Record<string, unknown> => {
    const e = entry(l);
    delete e['stats_window']; delete e['runs_hourly']; delete e['answer_stats']; delete e['entered_today'];
    return e;
  };
  const t = text(statsLines(snapOf([bare('a'), bare('b')]), 80));
  for (const label of ['entered DONE, MERGED or CLOSED today', 'your answers today', 'median time to your answer', 'orchestrator answers today', 'withdrawn or dismissed today', 'node runs started an hour, last 12 h']) {
    assert.match(t, new RegExp(`${label.replace(/[()]/g, '\\$&')}\\s+n/a: engine too old`), label);
  }
  // a mix: the lanes that report count, and the line says how many do
  assert.match(text(statsLines(snapOf([bare('a'), entry('b')]), 80)), /your answers today\s+4 \(1 of 2 lanes\)/);
});

test('stats popup: the sparkline aligns lanes by their hour; a lane whose view is an hour older leaves ▒ in the hour it lacks; an old view says as of', () => {
  const older = {...WIN, hour_start: WIN.hour_start - 3600, day_start: WIN.day_start};
  const snap = snapOf([entry('a'), entry('b', {stats_window: older, runs_hourly: Array(12).fill(1)})]);
  const t = text(statsLines(snap, 80));
  assert.match(t, /▒/, 'the newest hour of the older lane is unknown');
  const stale = snapOf([entry('a')], '2026-06-15T16:10:00Z');
  assert.match(text(statsLines({...stale, writtenAt: NOW}, 80)), /as of 14:30/);
});

test('the hourly runs item is data: it carries the bucket counts, and its value holds no sparkline glyph', () => {
  const older = {...WIN, hour_start: WIN.hour_start - 3600, day_start: WIN.day_start};
  const snap = snapOf([entry('a'), entry('b', {stats_window: older, runs_hourly: Array(12).fill(1)})]);
  const it = statItems(snap).find((i) => i.label === 'node runs started an hour, last 12 h');
  assert.deepEqual(it?.counts, hourlyBuckets(snap.lanes)?.counts);
  assert.doesNotMatch(it?.value ?? '', /[▁▂▃▄▅▆▇█▒]/);
  assert.match(text(statsLines(snap, 80)), /[▁▂▃▄▅▆▇█]+▒ \d+/, 'the cells draw the sparkline before the total');
});

test('stats popup: views on both sides of a 30-minute clock change: a bucket that straddles two hours with runs leaves both hours unknown, never a guess', () => {
  // lane b's view was written before a 30-minute change (Lord Howe): its hours start 1,800 s before lane a's
  const half = {...WIN, hour_start: WIN.hour_start - 1800};
  const b7 = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7];
  const r = hourlyBuckets(snapOf([entry('a'), entry('b', {stats_window: half, runs_hourly: b7})]).lanes);
  assert.deepEqual(r?.counts, [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, null, null], 'b\'s 7 runs may be in either hour 10 or hour 11');
  // the newer view is the misaligned one: each of a's runs makes the two hours it straddles unknown
  const later = {...WIN, hour_start: WIN.hour_start + 1800};
  const r2 = hourlyBuckets(snapOf([entry('a'), entry('b', {stats_window: later, runs_hourly: Array(12).fill(0)})]).lanes);
  assert.deepEqual(r2?.counts, [0, 0, 0, 0, 0, 0, null, null, null, null, null, null]);
  // zero buckets carry no doubt: an empty misaligned lane adds nothing and hides nothing but the hour it lacks
  const r3 = hourlyBuckets(snapOf([entry('a'), entry('b', {stats_window: half, runs_hourly: Array(12).fill(0)})]).lanes);
  assert.deepEqual(r3?.counts, [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, null]);
  const t = text(statsLines(snapOf([entry('a'), entry('b', {stats_window: half, runs_hourly: b7})]), 80));
  assert.match(t, /▒ an hour that a lane's view does not cover, or splits at a clock change/);
});

test('overview strip: section counts and the oldest ask; fits 40 columns; a question never put to the user is marked *', () => {
  const asks = [{id: 1, node: 'impl', kind: 'human', at: '2026-06-15T14:00:00Z', asked_at: '2026-06-15T14:16:00Z', waits: true, text: 'q'},
    {id: 2, node: 'impl', kind: 'close', at: '2026-06-15T10:00:00Z', asked_at: null, waits: false, text: 'close?'}];
  const snap = snapOf([entry('a', {section: 'needs', questions: asks}), entry('b'), entry('c'), entry('d', {section: 'reviewing'}), entry('e', {section: 'landable'})]);
  const wide = lineText(overviewLine(snap, 100));
  assert.match(wide, /● 1 needs\s+● 2 work\s+● 1 review\s+● 1 land/);
  assert.match(wide, /oldest ask 14m/, 'from asked_at; the close question does not count');
  for (const w of [40, 30]) assert.ok(lineText(overviewLine(snap, w)).length <= w, `fits ${w}`);
  assert.match(lineText(overviewLine(snap, 40)), /ask 14m/, 'the oldest ask stays at 40 columns');
  const never = snapOf([entry('a', {section: 'needs', questions: [{...asks[0], asked_at: null}]})]);
  assert.match(lineText(overviewLine(never, 100)), /oldest ask 30m\*/);
});

test('overview strip: an open question of a closed or done lane is no oldest ask (Item 3)', () => {
  const old = [{id: 1, node: 'impl', kind: 'cleanup', at: '2026-06-12T10:00:00Z', asked_at: '2026-06-12T10:00:00Z', waits: true, text: 'Cleanup?'}];
  const ask = [{id: 2, node: 'impl', kind: 'human', at: '2026-06-15T14:00:00Z', asked_at: '2026-06-15T14:16:00Z', waits: true, text: 'q'}];
  const snap = snapOf([entry('a', {section: 'closed', questions: old}), entry('b', {section: 'done', questions: old}), entry('c', {section: 'needs', questions: ask})]);
  assert.match(lineText(overviewLine(snap, 100)), /oldest ask 14m/, 'only the open lane counts');
  const none = snapOf([entry('a', {section: 'closed', questions: old}), entry('d')]);
  assert.doesNotMatch(lineText(overviewLine(none, 100)), /ask/, 'only finished lanes hold questions: no ask');
});

test('overview strip: only a question NEEDS YOU shows is an ask (a merged lane is not in NEEDS YOU)', () => {
  const ask = [{id: 5, node: '', kind: 'human', at: '2026-06-15T13:00:00Z', asked_at: null, waits: true, text: 'q'}];
  const merged = snapOf([entry('a', {section: 'merged', questions: ask}), entry('b')]);
  assert.doesNotMatch(lineText(overviewLine(merged, 100)), /ask/, 'the merged lane is not under NEEDS YOU: no ask');
  const needs = snapOf([entry('a', {section: 'needs', questions: ask}), entry('b')]);
  assert.match(lineText(overviewLine(needs, 100)), /oldest ask 1h 30m\*/);
});

test('App: the strip sits above the list, m hides it, M opens the stats popup; a restart gives the same numbers', async () => {
  const snap = snapOf([entry('a', {section: 'needs', questions: [{id: 1, node: 'impl', kind: 'human', at: NOW, asked_at: NOW, waits: true, text: 'q'}]}), entry('b')]);
  const frames: string[] = [];
  for (let run = 0; run < 2; run++) {
    const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 80, rows: 30}} mouse={false} />);
    await new Promise((r) => setTimeout(r, 30));
    const first = strip(app.lastFrame()).split('\n')[1] ?? '';
    assert.match(first, /● 1 needs/, 'the strip is the line under the top tabs');
    app.stdin.write('M');
    await new Promise((r) => setTimeout(r, 30));
    const popup = strip(app.lastFrame());
    assert.match(popup, /your answers today/);
    frames.push(popup);
    app.stdin.write('M'); // M closes it, as ? closes help
    await new Promise((r) => setTimeout(r, 30));
    app.stdin.write('m');
    await new Promise((r) => setTimeout(r, 30));
    assert.doesNotMatch(strip(app.lastFrame()).split('\n')[1] ?? '', /● 1 needs/, 'm hides it');
    app.unmount();
  }
  assert.equal(frames[0], frames[1], 'the same numbers after a restart');
});

test('parse-view: bad runs and stats fields are dropped, never thrown', () => {
  const lane = one(entry('bad', {runs_hourly: 'x', answer_stats: {answered_user: 'many'}, entered_today: [{to: 1}],
    nodes: [{node: 'impl', status: 'done', runs: [{s: 3}, 'x', {s: '2026-06-15T12:00:00Z', e: null, result: 'running'}], runs_total: -1}]}));
  assert.equal(lane.runs_hourly, undefined);
  assert.equal(lane.answer_stats, undefined);
  assert.deepEqual(lane.entered_today, []);
  assert.equal(lane.nodes[0]?.runs?.length, 1);
  assert.equal(lane.nodes[0]?.runs_total, undefined);
  assert.ok(FIXTURE.lanes.length > 0);
});

// review round 1: a run with no end record (result "unknown", e null) has an unknown end; only a
// run that still runs reaches now
test('time view: an unknown run a later run replaced does not reach now; its row says unknown, not a time', () => {
  const lane = one(entry('rep', {section: 'done', nodes: [{node: 'impl', status: 'done', result: 'pass', retries: 1,
    started_at: '2026-06-15T11:00:00Z', ended_at: '2026-06-15T12:00:00Z', runs_total: 2,
    runs: [{s: '2026-06-15T11:00:00Z', e: '2026-06-15T12:00:00Z', result: 'pass'}, {s: '2026-06-15T10:00:00Z', e: null, result: 'unknown'}]}]}));
  const lines = timeLines(lane, NOW, 100).map(lineText);
  assert.match(lines[0] ?? '', /^span 2h 00m · from 10:00$/, 'the span ends at the last known end, 12:00, not now');
  const impl = lines.find((l) => l.includes('impl')) ?? '';
  assert.match(impl, /\? +█+/, 'the unknown run is one ? cell at its start, the pass run a bar after it');
  assert.doesNotMatch(impl, /│/, 'a finished lane has no now mark');
});

test('time view: a finished lane whose last run has no end record: no growing span, the duration is unknown', () => {
  const lane = one(entry('fin', {section: 'done', nodes: [
    {node: 'impl', status: 'done', result: 'pass', started_at: '2026-06-15T10:00:00Z', ended_at: '2026-06-15T11:00:00Z', runs_total: 1,
      runs: [{s: '2026-06-15T10:00:00Z', e: '2026-06-15T11:00:00Z', result: 'pass'}]},
    {node: 'tests', status: 'done', result: 'pass', started_at: '2026-06-15T11:30:00Z', ended_at: null, runs_total: 1,
      runs: [{s: '2026-06-15T11:30:00Z', e: null, result: 'unknown'}]}]}));
  for (const now of [NOW, '2026-06-15T20:00:00Z']) {
    const lines = timeLines(lane, now, 100).map(lineText);
    assert.match(lines[0] ?? '', /^span 1h 30m · from 10:00$/, `the span stays 10:00 to 11:30 at ${now}`);
    const tests = lines.find((l) => l.includes('tests')) ?? '';
    assert.match(tests, /end unknown/, 'its duration is unknown, on its row');
    assert.doesNotMatch(tests, /\dh|\dm/, 'no duration to now');
  }
  // a run that still runs reaches now
  const open = one(entry('run'));
  assert.match(timeLines(open, NOW, 100).map(lineText).find((l) => /tests/.test(l)) ?? '', /1h 20m/);
});

test('stats popup: failed checks count every completed bad conclusion as ci.sh does; pending and good checks are not failed', () => {
  const checks = [
    {name: 'boot', status: 'COMPLETED', conclusion: 'STARTUP_FAILURE'},
    {name: 'slow', status: 'COMPLETED', conclusion: 'TIMED_OUT'},
    {name: 'stop', status: 'COMPLETED', conclusion: 'CANCELLED'},
    {name: 'act', status: 'COMPLETED', conclusion: 'ACTION_REQUIRED'},
    {name: 'ok', status: 'COMPLETED', conclusion: 'SUCCESS'},
    {name: 'neutral', status: 'COMPLETED', conclusion: 'NEUTRAL'},
    {name: 'skip', status: 'COMPLETED', conclusion: 'SKIPPED'},
    {name: 'wait', status: 'IN_PROGRESS', conclusion: null},
    {name: 'queued', status: 'QUEUED'},
    {context: 'ci/ok', state: 'SUCCESS'},
    {context: 'ci/pend', state: 'PENDING'},
    {context: 'ci/err', state: 'ERROR'},
  ];
  const snap = snapOf([entry('c', {prs: [{number: 9, url: 'https://github.com/o/r/pull/9', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks}]})]);
  const t = text(statsLines(snap, 100));
  assert.match(t, /failed checks\s+5/, 'startup failure, timeout, cancelled, action required and the error status');
  assert.match(t, /3 pending checks not counted/, 'pending checks stay distinct');
});
