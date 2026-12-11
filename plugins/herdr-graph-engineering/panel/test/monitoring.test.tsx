// The MONITORING group (a monitor lane's stored state monitoring): pinned right under NEEDS YOU,
// one line per monitor as a table (name, last check, open findings, until), S stops it and x
// closes it after a confirm; Enter unfolds what it watches and its last line. A monitor with an
// open request shows under NEEDS YOU with its requests, and its row facts.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {KEY_HELP, keyToIntent} from '../src/input/keys.js';
import {laneKey, SECTION_ORDER, SECTION_TITLE} from '../src/model/derive.js';
import {winFileUrl} from '../src/model/monitor.js';
import {monitorCols, monitorHead, monitorLine} from '../src/model/monitor-cells.js';
import {detailLines} from '../src/model/detail-lines.js';
import {linkUrl} from '../src/ui/LinesView.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {overviewLine} from '../src/model/stats-cells.js';
import {actionButtons, confirmLines} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';

const NOW = '2026-12-04T00:20:00Z';
const MON = {
  view_version: 1, lane: 'watch-staging', repo: '/r/app', root: '/r/app', pattern_name: 'monitor', section: 'monitoring',
  base_section: 'monitoring', state: 'monitoring', branch: 'look/watch', idea: 'watch staging', owner: 'graph',
  nodes: [{node: 'monitor', status: 'running', progress: 'watching: api-500, ci'}],
  recent: ['2026-12-04T00:10:00Z rollout 2/3 ready, 1 CrashLoop'],
  monitor: {targets: 'api-500, ci', last_check: '2026-12-04T00:12:00Z', findings_open: 1, stopped: false,
    until: {text: 'time 2026-12-04T23:20:00Z', ends_at: '2026-12-04T23:20:00Z', left_s: 82800}},
};
const WORK = {view_version: 1, lane: 'engine-hardening', repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', nodes: [{node: 'impl', status: 'running'}]};
const ASKING = {
  ...MON, lane: 'perf-monitor', section: 'needs', base_section: 'done', state: 'done',
  monitor: {...MON.monitor, targets: 'engine procs', findings_open: 2, until: {text: 'merged-or-closed', ends_at: null, left_s: null}},
  questions: [{id: 3, text: 'Finding F2 (monitor perf-monitor): panel RSS 300 MB', kind: 'finding', answer: null, at: NOW}],
  question: 'Finding F2 (monitor perf-monitor): panel RSS 300 MB',
};
const WIDTH = 60;

function snapOf(entries: readonly unknown[]): ViewSnapshot {
  const {lanes} = parseView(JSON.stringify(entries));
  return {lanes, needs: [], writtenAt: NOW, now: NOW};
}
function ctxFor(state: PanelState, snap: ViewSnapshot): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: WIDTH});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: WIDTH, detail: null}};
}
const texts = (rows: readonly Row[]): string => rows.map((r) => ('text' in r ? r.text : '')).join('\n');
const laneLine = (rows: readonly Row[], name: string): number => rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === name);
const select = (snap: ViewSnapshot, name: string): PanelState => {
  const rows = ctxFor(INITIAL, snap).rows;
  const r = rows[laneLine(rows, name)];
  return {...INITIAL, cursorId: r?.id ?? null};
};

test('a monitoring lane is parsed with its monitor facts', () => {
  const {lanes, skipped} = parseView(JSON.stringify([MON]));
  assert.equal(skipped, 0, 'the monitoring section is known');
  assert.equal(lanes[0]?.section, 'monitoring');
  assert.equal(lanes[0]?.monitor?.targets, 'api-500, ci');
  assert.equal(lanes[0]?.monitor?.findings_open, 1);
  assert.equal(lanes[0]?.monitor?.until.left_s, 82800);
});

test('MONITORING is pinned right under NEEDS YOU', () => {
  assert.equal(SECTION_ORDER.indexOf('monitoring'), SECTION_ORDER.indexOf('needs') + 1);
  assert.equal(SECTION_TITLE.monitoring, 'MONITORING');
  const rows = buildRows(snapOf([WORK, MON, ASKING]), {flipped: new Set(), allClosed: false, filter: '', width: WIDTH});
  const heads = rows.flatMap((r) => (r.kind === 'header' ? [r.section] : []));
  assert.deepEqual(heads, ['needs', 'monitoring', 'working']);
});

test('one line per monitor under column titles, the [stop] and x marks at the right end', () => {
  const rows = buildRows(snapOf([MON]), {flipped: new Set(), allClosed: false, filter: '', width: WIDTH});
  const cols = rows.find((r) => r.kind === 'cols');
  assert.ok(cols && cols.kind === 'cols', 'a column title row under the header');
  assert.match(cols.text, /name\s+check\s+find\s+until/);
  assert.equal(cols.text, monitorHead(WIDTH));
  const head = rows[laneLine(rows, 'watch-staging')];
  assert.ok(head?.kind === 'lane' && head.folded, 'a monitor starts folded: one line');
  const line = monitorLine(head.lane, true, WIDTH, NOW);
  assert.equal(line.text.length, WIDTH, 'the line fills the width');
  assert.match(line.text, /^▸ ◉ watch-staging\s+00:12\s+1\s+23h left\s+\[stop\] x$/);
  assert.equal(line.text.slice(line.stop, line.stopTo), '[stop]');
  assert.equal(line.text[line.close], 'x');
  // a narrow list keeps the marks; the name is cut first
  const narrow = monitorLine(head.lane, true, 36, NOW);
  assert.equal(narrow.text.length, 36);
  assert.equal(narrow.text.slice(narrow.stop, narrow.stopTo), '[stop]');
  assert.equal(narrow.text[narrow.close], 'x');
  assert.ok(monitorCols(36).name >= 4);
  // the until words when no time ends it
  const words = monitorLine({...head.lane, monitor: {...head.lane.monitor!, until: {text: 'merged-or-closed', ends_at: null, left_s: null}}}, true, WIDTH, NOW);
  assert.match(words.text, /merged-or/);
});

test('Enter unfolds what a monitor watches and its last line; again folds it', () => {
  const snap = snapOf([MON]);
  const s = select(snap, 'watch-staging');
  const [open] = update(s, {type: 'activate'}, ctxFor(s, snap));
  assert.equal(open.mode, 'list', 'Enter on a monitor row stays in the list');
  const rows = ctxFor(open, snap).rows;
  assert.match(texts(rows), /└ watching: api-500, ci/);
  assert.match(texts(rows), /└ last: rollout 2\/3 ready, 1 CrashLoop/);
  const [shut] = update(open, {type: 'activate'}, ctxFor(open, snap));
  assert.doesNotMatch(texts(ctxFor(shut, snap).rows), /└ watching/);
});

test('an unfolded monitor and its info tab name the file it is based on, as file links; none known: no line', () => {
  const src = '/opt/dev/plugins/monitors-extended/presets/plugin-perf.yaml';
  const win = 'F:\\Dev\\plugins\\monitors-extended\\presets\\plugin-perf.yaml';
  const based = {...MON, monitor: {...MON.monitor, source: src, source_win: win}};
  const snap = snapOf([based]);
  assert.equal(snap.lanes[0]?.monitor?.source, src, 'the source is parsed');
  const s = select(snap, 'watch-staging');
  const [open] = update(s, {type: 'activate'}, ctxFor(s, snap));
  const rows = ctxFor(open, snap).rows;
  const from = rows.find((r) => r.kind === 'last' && r.text.startsWith('└ from: '));
  assert.ok(from && from.kind === 'last', 'a from: row under watching:');
  assert.match(from.text, /^└ from: \/opt\/dev\/plugins\/monitors-extended/);
  assert.equal(from.open, src, 'it links the plain path');
  const w = rows.find((r) => r.kind === 'last' && r.text.startsWith('  win: '));
  assert.ok(w && w.kind === 'last', 'on WSL a win: row with the Windows form');
  assert.equal(w.open, 'file:///F:/Dev/plugins/monitors-extended/presets/plugin-perf.yaml');
  assert.equal(linkUrl(from.open ?? ''), `file://${src}`, 'the OSC 8 target is a file URL');
  assert.equal(winFileUrl('\\\\wsl.localhost\\Ubuntu\\a b\\x.yaml'), 'file://wsl.localhost/Ubuntu/a%20b/x.yaml');
  const info = detailLines(snap.lanes[0]!, 'info', NOW, 200).map((l) => l.map((g) => g.text).join(''));
  assert.ok(info.some((t) => t.startsWith('from    ') && t.includes(src)), 'the info tab has from');
  assert.ok(info.some((t) => t.startsWith('win     ') && t.includes(win)), 'the info tab has win');
  const linked = detailLines(snap.lanes[0]!, 'info', NOW, 200).flat().find((g) => g.text === src);
  assert.equal(linked?.open, src, 'the info tab path is a link');
  // a monitor with no known base: no from: line, here or in the info tab
  const plain = snapOf([MON]);
  const p = select(plain, 'watch-staging');
  const [po] = update(p, {type: 'activate'}, ctxFor(p, plain));
  assert.doesNotMatch(texts(ctxFor(po, plain).rows), /from:|win:/);
  assert.ok(!detailLines(plain.lanes[0]!, 'info', NOW, 200).some((l) => (l[0]?.text ?? '').startsWith('from ')));
});

test('the strip counts the monitors', () => {
  const line = overviewLine(snapOf([MON, WORK]), 80);
  assert.match(line.map((s) => s.text).join(''), /1 monitoring/);
});

test('S stops a MONITORING lane; x asks first, then closes it', () => {
  assert.deepEqual(keyToIntent('S', {} as Key, 'list'), {type: 'stopMonitor'});
  const snap = snapOf([MON]);
  const s = select(snap, 'watch-staging');
  const [, stop] = update(s, {type: 'stopMonitor'}, ctxFor(s, snap));
  assert.equal(stop?.type, 'stopMonitor');
  const [asked, none] = update(s, {type: 'close'}, ctxFor(s, snap));
  assert.equal(none, null, 'no close before the yes');
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'close-monitor');
  const [, close] = update(asked, {type: 'submit'}, ctxFor(asked, snap));
  assert.equal(close?.type, 'closeLane');
  const lines = confirmLines('close-monitor', 60, 2).join(' ');
  assert.match(lines, /Stops the monitor and closes the lane/);
  assert.match(lines, /2 open questions are withdrawn/);
  assert.match(lines, /the findings file stays/);
});

test('S on a lane that does not watch says so', () => {
  const snap = snapOf([WORK]);
  const s = select(snap, 'engine-hardening');
  const [next, effect] = update(s, {type: 'stopMonitor'}, ctxFor(s, snap));
  assert.equal(effect, null);
  assert.match(next.message, /S stops a MONITORING lane/);
});

test('a click on any column of [stop] stops the monitor; a click on x opens the close confirm', () => {
  const snap = snapOf([MON]);
  const rows = ctxFor(INITIAL, snap).rows;
  const line = laneLine(rows, 'watch-staging');
  const head = rows[line];
  assert.ok(head?.kind === 'lane');
  const marks = monitorLine(head.lane, true, WIDTH, NOW);
  assert.equal(marks.stopTo - marks.stop, 6, 'the click area is the six columns of [stop]');
  for (let col = marks.stop; col < marks.stopTo; col++) {
    const [, stop] = update(INITIAL, {type: 'click', line, col}, ctxFor(INITIAL, snap));
    assert.equal(stop?.type, 'stopMonitor', `a click at column ${col} of [stop]`);
  }
  const [, gap] = update(INITIAL, {type: 'click', line, col: marks.stopTo}, ctxFor(INITIAL, snap));
  assert.notEqual(gap?.type, 'stopMonitor', 'the space between [stop] and x does not stop');
  const [asked] = update(INITIAL, {type: 'click', line, col: marks.close}, ctxFor(INITIAL, snap));
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'close-monitor');
});

test('a monitor with an open request is under NEEDS YOU, with its request and its row facts', () => {
  const snap = snapOf([ASKING]);
  const rows = buildRows(snap, {flipped: new Set(), allClosed: false, filter: '', width: WIDTH});
  const head = rows[laneLine(rows, 'perf-monitor')];
  assert.ok(head?.kind === 'lane' && head.lane.section === 'needs');
  assert.ok(rows.some((r) => r.kind === 'title' && r.key === laneKey(head.lane)), 'its request has a NEEDS YOU title');
  assert.match(texts(rows), /◉ watching: engine procs · check 00:12 · 2 findings ·\s+until merged-or-closed/);
  // x on it asks to close the monitor too
  const s = select(snap, 'perf-monitor');
  const [asked] = update(s, {type: 'close'}, ctxFor(s, snap));
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'close-monitor');
});

test('the effects: monitor.sh stop and monitor.sh close --yes', async () => {
  const lane = snapOf([MON]).lanes[0] as Lane;
  assert.deepEqual(await mockEffects.run({type: 'stopMonitor', lane}), {ok: true, message: 'mock: monitor.sh stop --monitor watch-staging'});
  assert.deepEqual(await mockEffects.run({type: 'closeLane', lane}), {ok: true, message: 'mock: monitor.sh close --monitor watch-staging --yes'});
});

test('the detail buttons of a monitor never read like closing the view: [S stop → done] while it watches, [x move to closed] from MONITORING or DONE', () => {
  const none = new Map();
  const lanes = snapOf([MON, ASKING, {...MON, lane: 'watch-e2e', section: 'done', base_section: 'done', state: 'done', nodes: [{node: 'monitor', status: 'done'}]}]).lanes;
  const of = (name: string): string[] => actionButtons(lanes.find((l) => l.lane === name) as Lane, false, none, none).map((b) => b.text);
  assert.deepEqual(of('watch-staging').filter((t) => /^\[[Sx] /.test(t)), ['[S stop → done]', '[x move to closed]']);
  assert.deepEqual(of('watch-e2e').filter((t) => /^\[[Sx] /.test(t)), ['[x move to closed]'], 'a DONE monitor no longer watches: no stop');
  assert.deepEqual(of('perf-monitor').filter((t) => /^\[[Sx] /.test(t)), ['[x move to closed]'], 'under NEEDS YOU too');
  assert.ok(!of('watch-staging').some((t) => t.includes('close]')), 'no [close] or [x close]');
  const mon = lanes.find((l) => l.lane === 'watch-staging') as Lane;
  const intents = actionButtons(mon, false, none, none).filter((b) => /^\[[Sx] /.test(b.text)).map((b) => b.intent);
  assert.deepEqual(intents, [{type: 'stopMonitor'}, {type: 'close'}]);
  assert.deepEqual(actionButtons(mon, false, none, none, 20).map((b) => b.text), ['[S stop → done]'], 'a narrow bar keeps key and word and drops whole buttons');
});

test('the help says what the monitor buttons do: S stop → done, x move to closed', () => {
  const help = new Map(KEY_HELP);
  assert.match(help.get('S') ?? '', /stop → done/);
  assert.match(help.get('S') ?? '', /a click on its \[stop\]/);
  assert.match(help.get('x') ?? '', /move a monitor to closed/);
  assert.doesNotMatch(help.get('x') ?? '', /close a monitor/);
});

// data pane S2: D on a monitor row opens or closes the data pane; a monitor row counts its streams
test('D on a monitor row runs data-toggle; on another row it shows the hint', async () => {
  assert.deepEqual(keyToIntent('D', {} as Key, 'list'), {type: 'dataPane'});
  const snap = snapOf([MON, WORK]);
  const s = select(snap, 'watch-staging');
  const [, toggle] = update(s, {type: 'dataPane'}, ctxFor(s, snap));
  assert.equal(toggle?.type, 'dataToggle');
  assert.equal(toggle?.type === 'dataToggle' ? toggle.lane.lane : '', 'watch-staging');
  const w = select(snap, 'engine-hardening');
  const [hint, none] = update(w, {type: 'dataPane'}, ctxFor(w, snap));
  assert.equal(none, null);
  assert.match(hint.message, /D: select a monitor lane/);
  assert.ok(KEY_HELP.some(([k, what]) => k === 'D' && /data pane/.test(what)), 'the ? help names D');
  const out = await mockEffects.run({type: 'dataToggle', lane: snap.lanes[0] as Lane});
  assert.match(out.message, /panel-action\.sh data-toggle --lane watch-staging --repo \/r\/app/);
});

test('a monitor row shows its stream count (view.json monitor.streams)', () => {
  const {lanes} = parseView(JSON.stringify([{...MON, monitor: {...MON.monitor, streams: 3}}]));
  assert.equal(lanes[0]?.monitor?.streams, 3);
  const line = monitorLine(lanes[0] as Lane, true, 100, NOW);
  assert.match(line.text, /▤ 3 streams/);
  const none = monitorLine(parseView(JSON.stringify([MON])).lanes[0] as Lane, true, 100, NOW);
  assert.doesNotMatch(none.text, /▤/, 'no streams: no count');
});

// F5: a view whose row facts are missing (the engine's row-facts step failed) still has the status
// summary of the monitor's status file (open_findings, updated): the row shows those, never 0 and "-"
test('a monitor with only the status summary shows its open findings and last check', () => {
  const summaryOnly = {...MON, monitor: {ok: 14, fail: 0, error: 0, stages: {panel: 'ok'}, open_findings: 3, routed: 0, updated: '2026-12-04T00:13:20Z'}};
  const lane = parseView(JSON.stringify([summaryOnly])).lanes[0] as Lane;
  assert.equal(lane.monitor?.findings_open, 3);
  assert.equal(lane.monitor?.last_check, '2026-12-04T00:13:20Z');
  const line = monitorLine(lane, true, 90, NOW).text;
  const c = monitorCols(90);
  const at = 4 + c.name;
  assert.equal(line.slice(at, at + c.check).trim(), '00:13', line);
  assert.equal(line.slice(at + c.check, at + c.check + c.find).trim(), '3', line);
});

test('the row facts win over the status summary when both are there', () => {
  const both = {...MON, monitor: {...MON.monitor, open_findings: 5, updated: '2026-12-04T00:19:00Z'}};
  const lane = parseView(JSON.stringify([both])).lanes[0] as Lane;
  assert.equal(lane.monitor?.findings_open, 1);
  assert.equal(lane.monitor?.last_check, '2026-12-04T00:12:00Z');
});

// F7: a monitor whose agent failed carries it in attention; its row in MONITORING shows it, folded
// or not, as an ingest lane shows its error (a folded row with no mark hid three failed monitors)
test('a folded monitor row shows its attention (an agent that failed)', () => {
  const failed = {...MON, attention: ['monitor: claude-watch-monitor failed: server_error']};
  const rows = ctxFor(INITIAL, snapOf([failed])).rows;
  const at = laneLine(rows, 'watch-staging');
  assert.equal((rows[at] as Extract<Row, {kind: 'lane'}>).folded, true, 'MONITORING starts folded');
  const next = rows[at + 1];
  assert.equal(next?.kind, 'attention', texts(rows));
  assert.match('text' in (next ?? {}) ? (next as {text: string}).text : '', /claude-watch-monitor failed: server_error/);
});

test('a monitor with no attention has no attention row', () => {
  const rows = ctxFor(INITIAL, snapOf([MON])).rows;
  assert.equal(rows.some((r) => r.kind === 'attention'), false);
});
