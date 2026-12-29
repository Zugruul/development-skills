// The INGESTION group (an ingest lane: view.json section monitoring, pattern ingest; references/ingest.md):
// right under MONITORING, rows ordered by source (github, jira, clickup, then custom slugs), the two column
// titles (buf, fetch) on the header line, each row name, buf and fetch, with its scope line when unfolded and,
// when its fetch fails, a red error line when unfolded (folded: the red fetch time alone); [stop] and x as on a monitor row; s starts the next item, S stops, x
// closes after a confirm. A proposal shows the ingest lane under NEEDS YOU with its start and skip
// options; a lane it fed shows where it came from.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey, SECTION_ORDER, SECTION_TITLE} from '../src/model/derive.js';
import {bufferTone, fedText, ingestOrder} from '../src/model/ingest.js';
import {ingestHead, ingestLine} from '../src/model/ingest-cells.js';
import {buildRows, headerLeft, type Row} from '../src/model/rows.js';
import {actionButtons, confirmLines} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';

const NOW = '2026-12-05T15:05:00Z';
const ING = (lane: string, source: string, more: Record<string, unknown> = {}, facts: Record<string, unknown> = {}) => ({
  view_version: 1, lane, repo: '/r/app', root: '/r/app', pattern_name: 'ingest', section: 'monitoring', base_section: 'monitoring',
  state: 'monitoring', branch: '', idea: `Ingest ${source}`, owner: 'graph', nodes: [{node: 'ingest', status: 'waiting'}],
  ingest: {source, preset: `plugin-ingest-${source}`, instance: lane.replace(/^ingest-/, ''), scope: 'zugruul/development-skills', query: 'is:open label:bug',
    mode: 'propose', stopped: false, buffer: {count: 7, size: 10, refill_below: 3}, today: 1, fed: [{lane: 'fix-panel-wrap', id: 'github:zugruul/development-skills#905'}],
    proposal: null, last_fetch: '2026-12-05T15:02:00Z', next_fetch: '2026-12-05T15:17:00Z', error: null, ...facts},
  ...more,
});
const BUGS = ING('ingest-devskills-bugs', 'github');
const STORE = ING('ingest-storefront-ready', 'github', {}, {scope: 'example-org/storefront-web', query: 'label:ready-for-agent', buffer: {count: 2, size: 10, refill_below: 3}, fed: []});
const EPIC = ING('ingest-q1-checkout-epic', 'jira', {}, {scope: 'epic PAY-120', query: '', fed: [], today: 0});
const DESIGN = ING('ingest-design-q1', 'clickup', {}, {scope: 'list "Design Q1"', fed: [], today: 0, buffer: {count: 2, size: 10, refill_below: 3},
  error: {text: '401 Unauthorized: CLICKUP_TOKEN expired', fails: 6}, last_fetch: '2026-12-05T13:45:00Z'});
const SENTRY = ING('ingest-prod-api', 'sentry-errors', {}, {scope: 'command: sentry-top.sh --project api', query: '', fed: []});
const PROPOSING = ING('ingest-proposing', 'jira', {section: 'needs', base_section: 'monitoring',
  questions: [{id: 4, text: 'Ingest lane ingest-proposing proposes a lane for jira:acme:PAY-131 "Retry declined cards once".', title: 'ingest-proposing proposes jira:acme:PAY-131',
    kind: 'proposal', options: ['start', 'skip'], answer: null, at: NOW}],
  question: 'Ingest lane ingest-proposing proposes a lane for jira:acme:PAY-131'}, {proposal: {id: 'jira:acme:PAY-131', title: 'Retry declined cards once', question: 4}, fed: []});
const FED = {view_version: 1, lane: 'fix-panel-wrap', repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', nodes: [{node: 'impl', status: 'running'}],
  ingest_from: {lane: 'ingest-devskills-bugs', id: 'github:zugruul/development-skills#905'}};
const WIDTH = 74;

function snapOf(entries: readonly unknown[]): ViewSnapshot {
  const {lanes} = parseView(JSON.stringify(entries));
  return {lanes, needs: [], writtenAt: NOW, now: NOW};
}
function ctxFor(state: PanelState, snap: ViewSnapshot): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: WIDTH});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: WIDTH, detail: null}};
}
const opts = {flipped: new Set<string>(), allClosed: false, filter: '', width: WIDTH};
const texts = (rows: readonly Row[]): string => rows.map((r) => ('text' in r ? r.text : '')).join('\n');
/** The text of every row, wrapped pieces joined again with a space. */
const flat = (rows: readonly Row[]): string => rows.map((r) => ('text' in r ? r.text : '')).join(' ').replace(/\s+/g, ' ');
const laneLine = (rows: readonly Row[], name: string): number => rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === name);
const select = (snap: ViewSnapshot, name: string): PanelState => {
  const rows = ctxFor(INITIAL, snap).rows;
  return {...INITIAL, cursorId: rows[laneLine(rows, name)]?.id ?? null};
};

test('an ingest lane in monitoring is parsed into the INGESTION section with its facts', () => {
  const {lanes, skipped} = parseView(JSON.stringify([BUGS, FED]));
  assert.equal(skipped, 0);
  assert.equal(lanes[0]?.section, 'ingestion');
  assert.equal(lanes[0]?.base_section, 'ingestion');
  assert.equal(lanes[0]?.ingest?.buffer.count, 7);
  assert.equal(lanes[0]?.ingest?.fed[0]?.lane, 'fix-panel-wrap');
  assert.equal(lanes[1]?.ingest_from?.lane, 'ingest-devskills-bugs');
  assert.equal(lanes[1]?.section, 'working', 'a fed lane stays a regular lane');
});

test('INGESTION sits right under MONITORING', () => {
  assert.equal(SECTION_ORDER.indexOf('ingestion'), SECTION_ORDER.indexOf('monitoring') + 1);
  assert.equal(SECTION_TITLE.ingestion, 'INGESTION');
  const mon = {...BUGS, lane: 'watch', pattern_name: 'monitor', ingest: undefined, monitor: {targets: 'x', last_check: null, findings_open: 0, stopped: false, until: {text: 'merged-or-closed', ends_at: null, left_s: null}}};
  const rows = buildRows(snapOf([FED, BUGS, mon]), opts);
  assert.deepEqual(rows.flatMap((r) => (r.kind === 'header' ? [r.section] : [])), ['monitoring', 'ingestion', 'working']);
});

test('rows are ordered by source: github, jira, clickup, then custom slugs, with no source label rows', () => {
  const rows = buildRows(snapOf([SENTRY, DESIGN, EPIC, STORE, BUGS]), opts);
  assert.ok(!rows.some((r) => r.id.startsWith('Hingestion-g-')), 'no source label row');
  const names = rows.flatMap((r) => (r.kind === 'lane' ? [r.lane.lane] : []));
  assert.deepEqual(names, ['ingest-devskills-bugs', 'ingest-storefront-ready', 'ingest-q1-checkout-epic', 'ingest-design-q1', 'ingest-prod-api']);
  assert.deepEqual(ingestOrder(snapOf([SENTRY, BUGS]).lanes).map((l) => l.lane), ['ingest-devskills-bugs', 'ingest-prod-api']);
});

test('the header line holds the two column titles, buf and fetch; one line per lane: name, buf, fetch, then x ([stop] is in the detail view)', () => {
  const rows = buildRows(snapOf([BUGS]), opts);
  assert.ok(!rows.some((r) => r.id === 'Hingestion-cols'), 'no column title row');
  const header = rows.find((r) => r.kind === 'header' && r.section === 'ingestion');
  assert.ok(header && header.kind === 'header');
  assert.match(headerLeft(header), /^INGESTION \(1\)\s+buf\s+fetch\s*$/);
  assert.equal(header.cols, ingestHead(WIDTH));
  assert.ok(!/today|fed/.test(ingestHead(WIDTH)));
  const head = rows[laneLine(rows, 'ingest-devskills-bugs')];
  assert.ok(head?.kind === 'lane' && head.folded, 'an ingest lane starts folded');
  const line = ingestLine(head.lane, true, WIDTH);
  assert.equal(line.text.length, WIDTH);
  assert.match(line.text, /^▸ ingest-devskills-bugs\s+7\/10\s+15:02\s+x$/);
  assert.ok(!line.text.includes('[stop]'), 'no [stop] on the row');
  assert.equal(line.text[line.close], 'x');
});

test('a folded ingest lane is one row: no scope or error line under it, its error only in the red fetch time; unfolded, the scope line with one bar and the error line', () => {
  const folded = buildRows(snapOf([DESIGN, BUGS]), opts);
  assert.ok(!folded.some((r) => r.id.endsWith('scope')), 'a folded ingest lane has no scope line');
  assert.ok(!folded.some((r) => r.kind === 'attention'), 'a folded ingest lane has no error line');
  const keys = snapOf([DESIGN, BUGS]).lanes.map(laneKey);
  const rows = buildRows(snapOf([DESIGN, BUGS]), {...opts, flipped: new Set(keys)});
  const t = texts(rows);
  assert.match(t, /^github · zugruul\/development-skills · is:open label:bug$/m, 'the row view draws the one bar');
  assert.match(t, /^clickup · list "Design Q1"/m);
  assert.ok(!/│/.test(t.split('\n').filter((l) => /Design Q1|zugruul/.test(l)).join('')));
  const err = rows.find((r) => r.kind === 'attention');
  assert.ok(err && err.kind === 'attention');
  assert.match(err.text, /✗ 401 Unauthorized: CLICKUP_TOKEN expired · 6 fails · next 15:17/);
  const design = snapOf([DESIGN]).lanes[0];
  assert.ok(design);
  assert.match(ingestLine(design, true, WIDTH).text, /13:45!/);
  assert.equal(bufferTone(design), 'red');
});

test('the buffer is amber below refill-below; the fed cell names the lane, or the proposal', () => {
  const store = snapOf([STORE]).lanes[0];
  const bugs = snapOf([BUGS]).lanes[0];
  const prop = snapOf([PROPOSING]).lanes[0];
  assert.ok(store && bugs && prop);
  assert.equal(bufferTone(store), 'amber');
  assert.equal(bufferTone(bugs), 'normal');
  assert.equal(fedText(store), '-');
  assert.equal(fedText(bugs), 'fix-panel-wrap');
  assert.equal(fedText(prop), '1 waits in NEEDS');
});

test('Enter unfolds the source and scope, then the mode, today, the lanes it fed and the next fetch', () => {
  const snap = snapOf([BUGS]);
  const s = select(snap, 'ingest-devskills-bugs');
  const [open] = update(s, {type: 'activate'}, ctxFor(s, snap));
  const t = flat(ctxFor(open, snap).rows);
  assert.match(t, /github · zugruul\/development-skills · is:open label:bug propose · today 1 · fed fix-panel-wrap · next 15:17/);
});

test('a proposal shows the ingest lane under NEEDS YOU, a answers it, and its row facts show', () => {
  const snap = snapOf([PROPOSING]);
  const rows = buildRows(snap, opts);
  const head = rows[laneLine(rows, 'ingest-proposing')];
  assert.ok(head?.kind === 'lane' && head.lane.section === 'needs');
  assert.ok(rows.some((r) => r.kind === 'title' && r.title.includes('proposes jira:acme:PAY-131')), 'a NEEDS YOU title');
  const s = select(snap, 'ingest-proposing');
  const [answering] = update(s, {type: 'answer'}, ctxFor(s, snap));
  assert.ok(answering.popup, 'a answers the proposal (start, or skip: why)');
  assert.match(flat(rows), /↓ ingesting jira\/proposing: buffer 7\/10 · today 1 · mode propose · proposes jira:acme:PAY-131/);
});

test('a lane an ingest lane fed shows where it came from', () => {
  const snap = snapOf([FED]);
  const s = select(snap, 'fix-panel-wrap');
  const rows = ctxFor({...s, flipped: new Set(snap.lanes.map(laneKey))}, snap).rows;
  assert.match(flat(rows), /⇠ from ingest-devskills-bugs · github:zugruul\/development-skills#905/);
});

test('s starts the next item, S stops after a confirm, x closes after a confirm; the buttons name them', () => {
  const snap = snapOf([BUGS]);
  const s = select(snap, 'ingest-devskills-bugs');
  const [, start] = update(s, {type: 'start'}, ctxFor(s, snap));
  assert.equal(start?.type, 'startIngest');
  const [stopAsked, none] = update(s, {type: 'stopMonitor'}, ctxFor(s, snap));
  assert.equal(none, null, 'S stops nothing at once');
  assert.ok(stopAsked.popup?.kind === 'confirm' && stopAsked.popup.verb === 'stop-ingest');
  assert.match(confirmLines('stop-ingest', 60).join(' '), /Stops fetching and proposing: the lane goes to DONE, its files stay; ingest\.sh resume brings it back/);
  const [, stop] = update(stopAsked, {type: 'submit'}, ctxFor(stopAsked, snap));
  assert.equal(stop?.type, 'stopMonitor');
  const [asked] = update(s, {type: 'close'}, ctxFor(s, snap));
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'close-ingest');
  assert.match(confirmLines('close-ingest', 60, 1).join(' '), /Stops the ingest lane and closes it: 1 open question is withdrawn/);
  const [, close] = update(asked, {type: 'submit'}, ctxFor(asked, snap));
  assert.equal(close?.type, 'closeLane');
  const lane = snap.lanes[0];
  assert.ok(lane);
  const labels = actionButtons(lane, false, new Map(), new Map()).map((b) => b.text).join(' ');
  assert.match(labels, /s start next/);
  assert.match(labels, /S stop → done/);
  assert.match(labels, /x move to closed/);
});

test('a click on x asks to close; the row has no [stop] (the detail view has it)', () => {
  const snap = snapOf([BUGS]);
  const rows = ctxFor(INITIAL, snap).rows;
  const line = laneLine(rows, 'ingest-devskills-bugs');
  const head = rows[line];
  assert.ok(head?.kind === 'lane');
  const marks = ingestLine(head.lane, true, WIDTH);
  const [left] = update(INITIAL, {type: 'click', line, col: marks.close - 3}, ctxFor(INITIAL, snap));
  assert.ok(left.popup?.kind !== 'confirm', 'left of x stops nothing');
  const [asked] = update(INITIAL, {type: 'click', line, col: marks.close}, ctxFor(INITIAL, snap));
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'close-ingest');
});

test('the effects: ingest.sh start, stop and close --yes', async () => {
  const lane = snapOf([BUGS]).lanes[0];
  assert.ok(lane);
  assert.deepEqual(await mockEffects.run({type: 'startIngest', lane}), {ok: true, message: 'mock: ingest.sh start --lane ingest-devskills-bugs'});
  assert.deepEqual(await mockEffects.run({type: 'stopMonitor', lane}), {ok: true, message: 'mock: ingest.sh stop --lane ingest-devskills-bugs'});
  assert.deepEqual(await mockEffects.run({type: 'closeLane', lane}), {ok: true, message: 'mock: ingest.sh close --lane ingest-devskills-bugs --yes'});
});

test('the unfolded line says who writes the tasks back: the lifecycle, or read only', () => {
  const life = snapOf([ING('ingest-life', 'clickup', {}, {writes: {mode: 'lifecycle', lifecycle: 'work'}})]);
  const ro = snapOf([ING('ingest-ro', 'clickup', {}, {writes: {mode: 'none', why: 'no lifecycle uses this repository'}})]);
  const open = (snap: ViewSnapshot): string => flat(buildRows(snap, {...opts, flipped: new Set(snap.lanes.map(laneKey))}));
  assert.match(open(life), /propose · today 1 · fed fix-panel-wrap · next 15:17 · writes: lifecycle work/);
  assert.match(open(ro), /next 15:17 · read only/);
  assert.equal(snapOf([BUGS]).lanes[0]?.ingest?.writes, undefined, 'an older engine: nothing said');
});
