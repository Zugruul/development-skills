// The board of an ingest lane (view.json ingest.board, references/ingest.md "The board"): in the
// detail of the ingest lane, a grouped table of every task of its last fetch by upstream status,
// with the lanes that work on each and their epic; [+done] shows the closed tasks and the statuses
// outside the list. A lane on a task names it on the epics screen. Every name is invented.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {epicsScreen} from '../src/model/epics.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {boardGroups, boardLinkOf, boardShowing, laneEpic, shortTaskId} from '../src/model/ingest-board.js';
import {boardLines} from '../src/model/ingest-board-cells.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {targetAt} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, INK_MAP, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {GARDEN, lane as gardenLane, LANES, lanesOf, NOW as GARDEN_NOW, read} from './epics-fixture.js';

const NOW = '2026-12-05T15:05:00Z';
const task = (n: string, title: string, status: string | null, lanes: string[] = [], state = 'open') =>
  ({id: `clickup:${n}`, title, url: `https://tracker.invalid/t/${n}`, status, state, lanes});
const BOARD = {
  statuses: ['TODO', 'IN PROGRESS', 'IN REVIEW'],
  at: '2026-12-05T15:02:00Z',
  items: [
    task('a1', 'Add retry to the webhook sender', 'to do'),
    task('a4', 'Export fails on the reports page', 'in progress', ['fix-export']),
    task('a2', 'Rename the billing export column', 'TODO'),
    task('a5', 'Split the sync worker', 'IN PROGRESS', ['sync-split', 'sync-tests']),
    task('a6', 'Upgrade the queue client', 'IN REVIEW', ['queue-upgrade']),
    task('a7', 'Old cleanup that shipped', 'COMPLETE', [], 'closed'),
    task('a8', 'Waiting on a vendor', 'BLOCKED'),
    task('a9', 'A task with no status', null),
    task('a3', 'Closed while in review', 'IN REVIEW', [], 'closed'),
  ],
};
const ING = (board: unknown, more: Record<string, unknown> = {}) => ({
  view_version: 1, lane: 'ingest-design', repo: '/r/app', root: '/r/app', pattern_name: 'ingest', section: 'monitoring', base_section: 'monitoring',
  state: 'monitoring', branch: '', idea: 'Ingest clickup', owner: 'graph', nodes: [{node: 'ingest', status: 'waiting'}],
  ingest: {source: 'clickup', preset: 'plugin-ingest-clickup', instance: 'design', scope: 'list "Design"', query: 'assignee me',
    mode: 'propose', stopped: false, buffer: {count: 7, size: 10, refill_below: 3}, today: 1, fed: [],
    proposal: null, last_fetch: '2026-12-05T15:02:00Z', next_fetch: '2026-12-05T15:17:00Z', error: null, ...(board === undefined ? {} : {board})},
  ...more,
});
const WORK = (lane: string, epic = '') => ({view_version: 1, lane, repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', nodes: [{node: 'impl', status: 'running'}], ...(epic ? {epic} : {})});
const ENTRIES = [ING(BOARD), WORK('fix-export', 'Reports'), WORK('sync-split'), WORK('sync-tests', 'Sync'), WORK('queue-upgrade')];

function snapOf(entries: readonly unknown[]): ViewSnapshot {
  const {lanes} = parseView(JSON.stringify(entries));
  return {lanes, needs: [], writtenAt: NOW, now: NOW};
}
const SNAP = snapOf(ENTRIES);
const INGEST = SNAP.lanes.find((l) => l.lane === 'ingest-design') as Lane;
const texts = (lines: readonly Line[]): string[] => lines.map((l) => lineText(l).trimEnd());
const lineWith = (lines: readonly string[], part: string): string => lines.find((l) => l.includes(part)) ?? assert.fail(`no line with ${part} in\n${lines.join('\n')}`);

test('parse: ingest.board with its statuses, time and tasks; an older engine has none', () => {
  const b = INGEST.ingest?.board;
  assert.ok(b);
  assert.deepEqual(b.statuses, ['TODO', 'IN PROGRESS', 'IN REVIEW']);
  assert.equal(b.at, '2026-12-05T15:02:00Z');
  assert.equal(b.items.length, 9);
  assert.deepEqual(b.items[3], {id: 'clickup:a5', title: 'Split the sync worker', url: 'https://tracker.invalid/t/a5', status: 'IN PROGRESS', state: 'open', lanes: ['sync-split', 'sync-tests']});
  assert.equal(b.items[7]?.status, null);
  assert.equal(snapOf([ING(undefined)]).lanes[0]?.ingest?.board, undefined);
  assert.equal(snapOf([ING(null)]).lanes[0]?.ingest?.board, undefined);
  const odd = snapOf([ING({statuses: 'x', items: [{id: 'clickup:z', title: 'Z'}, 'no task']})]).lanes[0]?.ingest?.board;
  assert.deepEqual(odd, {statuses: [], at: null, items: [{id: 'clickup:z', title: 'Z', url: '', status: null, state: 'open', lanes: []}]});
});

test('the short task id is the part after the last colon', () => {
  assert.equal(shortTaskId('clickup:a5'), 'a5');
  assert.equal(shortTaskId('jira:acme:PAY-131'), 'PAY-131');
  assert.equal(shortTaskId('plain'), 'plain');
});

test('groups: the statuses in their order (case ignored), open tasks only; (no status) last', () => {
  const b = INGEST.ingest!.board!;
  const groups = boardGroups(b, false);
  assert.deepEqual(groups.map((g) => [g.label, g.items.map((i) => shortTaskId(i.id))]), [
    ['TODO', ['a1', 'a2']], ['IN PROGRESS', ['a4', 'a5']], ['IN REVIEW', ['a6']], ['(no status)', ['a9']],
  ]);
  assert.equal(boardShowing(b), 'showing TODO, IN PROGRESS, IN REVIEW');
});

test('groups with +done: the closed tasks, and the statuses outside the list after it', () => {
  const groups = boardGroups(INGEST.ingest!.board!, true);
  assert.deepEqual(groups.map((g) => [g.label, g.items.map((i) => shortTaskId(i.id))]), [
    ['TODO', ['a1', 'a2']], ['IN PROGRESS', ['a4', 'a5']], ['IN REVIEW', ['a6', 'a3']], ['COMPLETE', ['a7']], ['BLOCKED', ['a8']], ['(no status)', ['a9']],
  ]);
});

test('no statuses set: every status present, in first-seen order', () => {
  const b = {...INGEST.ingest!.board!, statuses: []};
  assert.equal(boardShowing(b), 'showing all statuses');
  assert.deepEqual(boardGroups(b, false).map((g) => g.label), ['TO DO', 'IN PROGRESS', 'TODO', 'IN REVIEW', 'BLOCKED', '(no status)']);
  assert.deepEqual(boardGroups(b, true).map((g) => g.label), ['TO DO', 'IN PROGRESS', 'TODO', 'IN REVIEW', 'COMPLETE', 'BLOCKED', '(no status)']);
});

test('the epic of a task: the first of its lanes that has one', () => {
  assert.equal(laneEpic(['sync-split', 'sync-tests'], SNAP.lanes), 'Sync');
  assert.equal(laneEpic(['queue-upgrade'], SNAP.lanes), '');
  assert.equal(laneEpic(['no-such-lane'], SNAP.lanes), '');
});

test('the table: the header with [+done], column titles, a separator per status, one line per task', () => {
  for (const width of [60, 100]) {
    const lines = boardLines(INGEST, width, false, SNAP.lanes);
    const t = texts(lines);
    assert.match(t[0] ?? '', /^showing TODO, IN PROGRESS, IN REVIEW\s+\[\+done\]$/);
    assert.match(t[1] ?? '', /^TASK\s+TITLE\s+LANES\s+EPIC$/);
    assert.match(lineWith(t, 'TODO ─'), /^TODO ─+ 2$/);
    assert.match(lineWith(t, 'IN PROGRESS ─'), /^IN PROGRESS ─+ 2$/);
    assert.match(lineWith(t, 'IN REVIEW ─'), /^IN REVIEW ─+ 1$/);
    assert.match(lineWith(t, '(no status) ─'), /^\(no status\) ─+ 1$/);
    assert.match(lineWith(t, 'a1 '), /^a1\s+Add retry to the webhook\s.*—\s+—$/);
    assert.match(lineWith(t, 'a4 '), /^a4\s+Export fails .*fix-export\s+Reports$/);
    assert.match(lineWith(t, 'a5 '), /^a5\s+Split the sync worker\s+sync-split \+1\s+Sync$/);
    assert.ok(!t.some((l) => /a7|a8|a3/.test(l)), 'closed tasks and statuses outside the list are hidden');
    for (const l of lines) assert.ok(lineText(l).length <= width, `fits ${width}: ${lineText(l)}`);
    const tableLine = lines[t.findIndex((l) => l.startsWith('a5 '))] ?? [];
    assert.equal(lineText(tableLine).indexOf('sync-split'), t[1]?.indexOf('LANES'), 'the lanes under their title');
  }
  const done = texts(boardLines(INGEST, 100, true, SNAP.lanes));
  assert.match(done[0] ?? '', /\[-done\]$/);
  assert.match(lineWith(done, 'COMPLETE ─'), /─ 1$/);
  assert.match(lineWith(done, 'a3 '), /Closed while in review/);
});

test('the pieces: the id opens the task, a lane selects it, an epic shows the epics screen, [+done] toggles', () => {
  const lines = boardLines(INGEST, 100, false, SNAP.lanes);
  const row = lines.find((l) => lineText(l).startsWith('a5 ')) ?? [];
  assert.deepEqual(row.filter((s) => s.open || s.lane || s.epic || s.boardDone).map((s) => ({t: s.text, open: s.open, lane: s.lane, epic: s.epic})), [
    {t: 'a5', open: 'https://tracker.invalid/t/a5', lane: undefined, epic: undefined},
    {t: 'sync-split', open: undefined, lane: 'sync-split', epic: undefined},
    {t: 'Sync', open: undefined, lane: undefined, epic: 'Sync'},
  ]);
  assert.ok(lines[0]?.some((s) => s.boardDone && s.text === '[+done]'));
});

test('an empty board and a lane with no board', () => {
  const empty = snapOf([ING({statuses: [], at: null, items: []})]).lanes[0] as Lane;
  const t = texts(boardLines(empty, 80, false, []));
  assert.match(t[0] ?? '', /^showing all statuses\s+\[\+done\]$/);
  assert.equal(t[1], 'no task in the last fetch');
  const none = snapOf([ING(undefined)]).lanes[0] as Lane;
  assert.deepEqual(boardLines(none, 80, false, []), []);
});

test('the detail: the board shows in the graph tab of the ingest lane, above the map', () => {
  const t = texts(detailLines(INGEST, 'graph', NOW, 100, 0, {height: 40, peers: SNAP.lanes}));
  const at = t.findIndex((l) => l.startsWith('showing TODO'));
  assert.ok(at >= 0, t.join('\n'));
  assert.ok(t.findIndex((l) => l.startsWith('a6 ')) > at);
  const done = texts(detailLines(INGEST, 'graph', NOW, 100, 0, {height: 40, peers: SNAP.lanes, boardDone: true}));
  assert.ok(done.some((l) => l.startsWith('a7 ')));
  // the station cursor's line counts the board's lines above the map
  const opts = {height: 40, peers: SNAP.lanes, mapLayout: 'tall' as const};
  for (const boardDone of [false, true]) {
    const lines = texts(detailLines(INGEST, 'graph', NOW, 100, 0, {...opts, boardDone}));
    assert.match(lines[INK_MAP.stationLine(INGEST, NOW, 100, 40, 0, 'tall', boardDone)] ?? '', /ingest/);
  }
});

const WIDTH = 110;
function ctxFor(state: PanelState, snap: ViewSnapshot): Context {
  const layout = panelLayout(WIDTH, 60, state.mode, 0, false);
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: layout.listWidth});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT, layout, now: NOW, peers: snap.lanes};
}
const rowOf = (rows: readonly Row[], name: string): Row | undefined => rows.find((r) => r.kind === 'lane' && r.lane.lane === name);

test('clicks in the detail: the id opens, a lane is selected, [+done] toggles, an epic shows the epics screen', () => {
  const start: PanelState = {...INITIAL, mode: 'detail', cursorId: rowOf(ctxFor(INITIAL, SNAP).rows, 'ingest-design')?.id ?? null};
  const ctx = ctxFor(start, SNAP);
  const d = ctx.layout.detail!;
  const lines = detailLines(INGEST, 'graph', NOW, d.width, 0, {height: d.height - 4, peers: SNAP.lanes});
  const at = (part: string, on: string): {line: number; col: number} => {
    const i = lines.findIndex((l) => lineText(l).includes(on));
    assert.ok(i >= 0, `no line with ${on}`);
    return {line: d.top + 3 + i, col: d.left + lineText(lines[i]!).indexOf(part)};
  };
  const target = (part: string, on: string) => {
    const p = at(part, on);
    return targetAt({mode: 'detail', tab: 'graph', detailScroll: 0}, {layout: ctx.layout, lane: INGEST, now: NOW, peers: SNAP.lanes}, p.line, p.col)?.intent;
  };
  assert.deepEqual(target('a5', 'Split the sync'), {type: 'open', url: 'https://tracker.invalid/t/a5'});
  assert.deepEqual(target('sync-split', 'Split the sync'), {type: 'laneTo', lane: 'sync-split'});
  assert.deepEqual(target('Sync', 'Split the sync'), {type: 'screen', screen: 'epics'});
  assert.deepEqual(target('[+done]', 'showing'), {type: 'boardDone'});
  assert.equal(target('Split', 'Split the sync'), undefined, 'the title is no link');

  const click = (state: PanelState, part: string, on: string) => update(state, {type: 'click', ...at(part, on)}, ctxFor(state, SNAP));
  const [toggled] = click(start, '[+done]', 'showing');
  assert.equal(toggled.boardDone, true);
  const [back] = update(toggled, {type: 'boardDone'}, ctxFor(toggled, SNAP));
  assert.equal(back.boardDone, false);
  const [moved] = click(start, 'sync-split', 'Split the sync');
  assert.equal(moved.cursorId, rowOf(ctxFor(moved, SNAP).rows, 'sync-split')?.id);
  assert.equal(moved.mode, 'detail', 'the detail shows the lane it selected');
  const [, open] = click(start, 'a5', 'Split the sync');
  assert.deepEqual(open, {type: 'openUrl', url: 'https://tracker.invalid/t/a5'});
  const [gone] = update(start, {type: 'laneTo', lane: 'no-such-lane'}, ctxFor(start, SNAP));
  assert.match(gone.message, /no-such-lane/);
});

test('the inline rows stay: folded, no scope line; unfolded, the scope with one bar, then mode, buffer and fetch', () => {
  const folded = buildRows(SNAP, {flipped: new Set(), allClosed: false, filter: '', width: 74});
  assert.ok(!folded.some((r) => r.id.endsWith('scope')), 'a folded ingest lane hides its scope line');
  const open = buildRows(SNAP, {flipped: new Set([laneKey(INGEST)]), allClosed: false, filter: '', width: 74});
  const scope = open.find((r) => r.id.endsWith('scope'));
  assert.ok(scope && 'text' in scope);
  assert.equal(scope.text, 'list "Design" · assignee me', 'the row draws the bar: the text has none');
  assert.ok(open.some((r) => 'text' in r && r.text.startsWith('└ clickup/design · mode propose')));
  assert.ok(!open.some((r) => 'text' in r && /showing TODO/.test(r.text)), 'the board is in the detail, not in the list');
});

test('the epics screen: a lane on a task of a board names it after its state, dim', () => {
  const board = {statuses: [], at: null, items: [task('b7', 'Fill the beds with soil', 'IN PROGRESS', ['fill-beds']), task('b8', 'Second task', 'TODO', ['fill-beds'])]};
  const ingest = gardenLane('ingest-garden', 'ingestion', {pattern_name: 'ingest', ingest: {...INGEST.ingest!, board}});
  const lanes = lanesOf([...LANES, ingest]);
  const link = boardLinkOf(LANES.find((l) => l.lane === 'fill-beds')!, [...lanes.values()]);
  assert.deepEqual(link, {short: 'b7', status: 'IN PROGRESS', url: 'https://tracker.invalid/t/b7', more: 1});
  assert.equal(boardLinkOf(LANES.find((l) => l.lane === 'sweep-yard')!, [...lanes.values()]), null);
  for (const width of [108, 60]) {
    const out = epicsLines(epicsScreen(read(GARDEN), lanes, new Set(), '', GARDEN_NOW), width, -1, GARDEN_NOW);
    const line = out.lines.find((l) => lineText(l).includes('fill-beds')) ?? [];
    const t = lineText(line);
    assert.match(t, /reviewing.*⇠ b7 IN PROGRESS \+1/, `${width}: ${t}`);
    const id = line.find((s) => s.text === 'b7');
    assert.equal(id?.open, 'https://tracker.invalid/t/b7');
    assert.ok(line.filter((s) => /⇠|IN PROGRESS/.test(s.text)).every((s) => s.color === 'dim'));
    assert.ok(!out.lines.some((l) => lineText(l).includes('sweep-yard') && lineText(l).includes('⇠')));
  }
});
