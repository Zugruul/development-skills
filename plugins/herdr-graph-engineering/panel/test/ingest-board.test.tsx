// The board of an ingest lane (view.json ingest.board, references/ingest.md "The board"), only in
// the detail of the ingest lane (docs/ui-options/ingest-board-detail-r2.html, option A "Editor in
// place"): a header with the owner filter, the statuses line (opened: its editor), the workflow
// line, then the sections, each a separator and one line per task (TASK TITLE STATUS OWN LANES); a
// done or closed section folds to one line. A click on a title shows the task's lanes, epic and
// initiative. Neither the control list nor the epics screen shows the board. Every name is invented.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {epicsScreen} from '../src/model/epics.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {boardAct, boardSections, EVERYONE, initials, NO_BOARD_UI, ownerChoices, ownerLabel, ownerOf, sectionFolded, shortTaskId, statusesText, type BoardUi} from '../src/model/ingest-board.js';
import {boardLines, SAVE} from '../src/model/ingest-board-cells.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {targetAt} from '../src/model/targets-cells.js';
import type {EpicsShow, IngestBoard, Lane, ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {readBoardOwners, writeBoardOwner} from '../src/source/ui-state.js';
import {INITIAL, INK_MAP, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {epic, GARDEN, initiative, lane as gardenLane, LANES, lanesOf, NOW as GARDEN_NOW, read} from './epics-fixture.js';

const NOW = '2026-12-05T15:05:00Z';
const ME = 'jane.doe';
const task = (n: string, title: string, status: string | null, lanes: string[] = [], extra: Record<string, unknown> = {}) =>
  ({id: `clickup:${n}`, title, url: `https://tracker.invalid/t/${n}`, status, state: 'open', lanes, assignees: [ME], group: null, ...extra});
const ITEMS = [
  task('t-101', 'Add retry to the webhook sender', 'ready', [], {group: 'not-started'}),
  task('t-104', 'Export fails on the reports page', 'Doing', ['fix-export'], {group: 'active'}),
  task('t-102', 'Rename the export column', 'READY', [], {group: 'not-started'}),
  task('t-105', 'Split the sync worker', 'Blocked', ['sync-split', 'sync-tests'], {group: 'active'}),
  task('t-106', 'Upgrade the queue client', 'In review', ['queue-upgrade'], {group: 'active', assignees: ['amy_brook', ME]}),
  task('t-107', 'Old cleanup that shipped', 'Done', [], {group: 'done', state: 'closed'}),
  task('t-108', 'Another finished one', 'done', [], {group: 'done', state: 'closed', assignees: []}),
  task('t-109', 'Owned by someone else', 'Doing', [], {group: 'active', assignees: ['chris-dale']}),
  task('t-110', 'Waiting in the backlog', 'Backlog', [], {group: 'not-started'}),
  task('t-111', 'A task with no status', null, [], {assignees: []}),
];
const SECTIONS = [
  {label: 'Ready', group: 'not-started', statuses: ['Ready']},
  {label: '@active', group: 'active', statuses: ['Doing', 'Blocked', 'In review']},
  {label: '@done', group: 'done', statuses: ['Done']},
];
const BOARD = {statuses: ['Ready', 'Doing'], at: '2026-12-05T15:02:00Z', me: ME, done_days: 14, workflow: 'team-kanban.yaml', sections: SECTIONS, items: ITEMS};
const ING = (board: unknown) => ({
  view_version: 1, lane: 'ingest-team', repo: '/r/app', root: '/r/app', pattern_name: 'ingest', section: 'monitoring', base_section: 'monitoring',
  state: 'monitoring', branch: '', idea: 'Ingest clickup', owner: 'graph', nodes: [{node: 'ingest', status: 'waiting'}],
  ingest: {source: 'clickup', preset: 'plugin-ingest-clickup', instance: 'team', scope: 'list "Team"', query: 'assignee me',
    mode: 'propose', stopped: false, buffer: {count: 8, size: 10, refill_below: 3}, today: 1, fed: [],
    proposal: null, last_fetch: '2026-12-05T15:02:00Z', next_fetch: '2026-12-05T15:17:00Z', error: null, ...(board === undefined ? {} : {board})},
});
const WORK = (lane: string, epicId = '') => ({view_version: 1, lane, repo: '/r/app', root: '/r/app', pattern_name: 'pair', section: 'working', nodes: [{node: 'impl', status: 'running'}], ...(epicId ? {epic: epicId} : {})});
const ENTRIES = [ING(BOARD), WORK('fix-export', 'reports'), WORK('sync-split'), WORK('sync-tests', 'sync'), WORK('queue-upgrade')];
const EPICS = read({initiatives: [initiative('rel', 'Reliability')], epics: [epic('sync', 'Sync', [], {initiative: 'rel'}), epic('reports', 'Reports', [])]}).data as EpicsShow;

function snapOf(entries: readonly unknown[]): ViewSnapshot {
  const {lanes} = parseView(JSON.stringify(entries));
  return {lanes, needs: [], writtenAt: NOW, now: NOW};
}
const SNAP = snapOf(ENTRIES);
const INGEST = SNAP.lanes.find((l) => l.lane === 'ingest-team') as Lane;
const KEY = laneKey(INGEST);
const B = INGEST.ingest?.board as IngestBoard;
const texts = (lines: readonly Line[]): string[] => lines.map((l) => lineText(l).trimEnd());
const lineWith = (lines: readonly string[], part: string): string => lines.find((l) => l.includes(part)) ?? assert.fail(`no line with ${part} in\n${lines.join('\n')}`);
const ids = (items: readonly {readonly id: string}[]): string[] => items.map((i) => shortTaskId(i.id));
const flip = (ui: BoardUi, what: string): BoardUi => boardAct(ui, KEY, {kind: 'flip', what});

test('parse: ingest.board with its tasks, assignees, groups, me, done days, workflow and sections; an older engine has none', () => {
  assert.equal(B.me, ME);
  assert.equal(B.done_days, 14);
  assert.equal(B.workflow, 'team-kanban.yaml');
  assert.deepEqual(B.sections, SECTIONS);
  assert.deepEqual(B.items[4], ITEMS[4]);
  assert.equal(B.items[9]?.status, null);
  assert.equal(snapOf([ING(undefined)]).lanes[0]?.ingest?.board, undefined);
  assert.equal(snapOf([ING(null)]).lanes[0]?.ingest?.board, undefined);
  const old = snapOf([ING({statuses: 'x', items: [{id: 'clickup:z', title: 'Z'}, 'no task'], done_days: -3})]).lanes[0]?.ingest?.board;
  assert.deepEqual(old, {statuses: [], at: null, me: null, done_days: null, workflow: null,
    items: [{id: 'clickup:z', title: 'Z', url: '', status: null, state: 'open', lanes: [], assignees: [], group: null}]});
});

test('the short task id and the initials of a handle', () => {
  assert.equal(shortTaskId('clickup:t-105'), 't-105');
  assert.equal(shortTaskId('jira:acme:PAY-131'), 'PAY-131');
  assert.equal(initials('jane.doe'), 'JD');
  assert.equal(initials('amy_brook'), 'AB');
  assert.equal(initials('chris-dale-x'), 'CD');
  assert.equal(initials('solo'), 'S');
  assert.equal(initials(''), '');
});

test('sections: the board\'s own, in order, each with the tasks of its statuses (case ignored); no status last', () => {
  const s = boardSections(B, EVERYONE);
  assert.deepEqual(s.map((x) => [x.label, x.group, ids(x.items)]), [
    ['Ready', 'not-started', ['t-101', 't-102']], ['@active', 'active', ['t-104', 't-105', 't-106', 't-109']], ['@done', 'done', ['t-107', 't-108']], ['(no status)', null, ['t-111']],
  ]);
  assert.equal(statusesText(B), 'Ready, @active, @done');
  const mine = boardSections(B, ME);
  assert.deepEqual(mine.map((x) => [x.label, ids(x.items)]), [['Ready', ['t-101', 't-102']], ['@active', ['t-104', 't-105', 't-106']], ['@done', ['t-107']]], 'the owner filter keeps the tasks of that handle');
});

test('sections without board sections: one per status of the setting, or per status present; the group from the tasks', () => {
  const {sections: _s, ...plain} = B;
  assert.deepEqual(boardSections(plain, EVERYONE).map((x) => [x.label, x.group, ids(x.items)]), [
    ['Ready', 'not-started', ['t-101', 't-102']], ['Doing', 'active', ['t-104', 't-109']], ['(no status)', null, ['t-111']],
  ]);
  assert.equal(statusesText(plain), 'Ready, Doing');
  const all = {...plain, statuses: []};
  assert.deepEqual(boardSections(all, EVERYONE).map((x) => [x.label, x.group]), [
    ['ready', 'not-started'], ['Doing', 'active'], ['Blocked', 'active'], ['In review', 'active'], ['Done', 'done'], ['Backlog', 'not-started'], ['(no status)', null],
  ]);
  assert.equal(statusesText(all), 'all');
});

test('the owner filter: me by default (everyone without me), me first in the menu, every handle with its count, everyone last', () => {
  assert.equal(ownerOf(NO_BOARD_UI, KEY, B), ME);
  assert.equal(ownerOf(NO_BOARD_UI, KEY, {...B, me: null}), EVERYONE);
  assert.deepEqual(ownerChoices(B), [
    {owner: ME, label: 'me (JD)', count: 7}, {owner: 'amy_brook', label: 'AB', count: 1}, {owner: 'chris-dale', label: 'CD', count: 1}, {owner: EVERYONE, label: EVERYONE, count: 10},
  ]);
  assert.equal(ownerLabel(B, ME), 'me');
  assert.equal(ownerLabel(B, 'amy_brook'), 'AB');
  const chosen = boardAct(flip(NO_BOARD_UI, 'owners'), KEY, {kind: 'owner', owner: 'amy_brook'});
  assert.equal(ownerOf(chosen, KEY, B), 'amy_brook');
  assert.ok(!chosen.flips.has(`${KEY}\nowners`), 'a choice closes the menu');
});

test('a done or closed section folds by default; a click opens it; any section folds on a click', () => {
  const [ready, , done] = boardSections(B, EVERYONE);
  assert.ok(ready && done);
  assert.equal(sectionFolded(NO_BOARD_UI, KEY, done), true);
  assert.equal(sectionFolded(NO_BOARD_UI, KEY, ready), false);
  assert.equal(sectionFolded(flip(NO_BOARD_UI, 's:@done'), KEY, done), false);
  assert.equal(sectionFolded(flip(NO_BOARD_UI, 's:Ready'), KEY, ready), true);
  assert.equal(sectionFolded(flip(flip(NO_BOARD_UI, 's:Ready'), 's:Ready'), KEY, ready), false);
});

test('the table: header with the owner filter, statuses and workflow lines folded, column titles, sections, task lines', () => {
  for (const width of [64, 100]) {
    const lines = boardLines(INGEST, width, NO_BOARD_UI, SNAP.lanes, EPICS);
    const t = texts(lines);
    assert.match(t[0] ?? '', /^ingest-team · clickup · 8\/10 · fetched 15:(02|…)\s+\[stop\]  owner \[me ▾\]$/);
    assert.equal(t[1], '▸ statuses: Ready, @active, @done');
    assert.equal(t[2], '▸ workflow: team-kanban.yaml');
    assert.match(t[3] ?? '', /^TASK\s+TITLE\s+STATUS\s+OWN\s+LANES$/);
    assert.match(lineWith(t, 'Ready ─'), /^Ready ─+ 2$/);
    assert.match(lineWith(t, '@active ─'), /^@active ─+ 3$/);
    assert.equal(lineWith(t, '▸ @done'), '▸ @done · 1 finished in the last 14 days');
    assert.match(lineWith(t, 't-101 '), /^t-101\s+Add retry to the \S.*\s+ready\s+JD\s+—$/);
    assert.match(lineWith(t, 't-105 '), /^t-105\s+Split the sync worker\s+Blocked\s+JD\s+sync-split \+1$/);
    assert.match(lineWith(t, 't-106 '), /\s+In review\s+AB\s+queue-upgrade$/, 'OWN: the first assignee');
    assert.ok(!t.some((l) => /t-107|t-109|t-110/.test(l)), 'a folded section, another owner and a status in no section are hidden');
    for (const l of lines) assert.ok(lineText(l).length <= width, `fits ${width}: ${lineText(l)}`);
    const titles = t[3] ?? '';
    const row = lineWith(t, 't-105 ');
    assert.equal(row.indexOf('Blocked'), titles.indexOf('STATUS'));
    assert.equal(row.indexOf('sync-split'), titles.indexOf('LANES'));
  }
  const open = texts(boardLines(INGEST, 100, flip(NO_BOARD_UI, 's:@done'), SNAP.lanes));
  assert.match(lineWith(open, '@done ─'), /^▾ @done ─+ 1$/);
  assert.match(lineWith(open, 't-107 '), /Old cleanup that shipped\s+Done/);
  const noDays = texts(boardLines(snapOf([ING({...BOARD, done_days: null})]).lanes[0] as Lane, 100, NO_BOARD_UI, []));
  assert.equal(lineWith(noDays, '▸ @done'), '▸ @done · 1 finished');
  const noFlow = texts(boardLines(snapOf([ING({...BOARD, workflow: null})]).lanes[0] as Lane, 100, NO_BOARD_UI, []));
  assert.ok(!noFlow.some((l) => l.includes('workflow')));
});

test('the statuses editor opens in place: a box per section, the other statuses unticked, the keys and [save] (off until saving is wired)', () => {
  const lines = boardLines(INGEST, 100, flip(NO_BOARD_UI, 'statuses'), SNAP.lanes);
  const t = texts(lines);
  assert.equal(t[1], '▾ statuses: Ready, @active, @done');
  assert.equal(t[2], ' [x] Ready  [x] @active  [x] @done  [ ] Backlog');
  assert.match(t[3] ?? '', /space shows\/hides · shift\+←→ moves · enter opens a group\s+\[save\]$/);
  assert.equal(lines[3]?.find((s) => s.text === SAVE)?.color, 'grey');
  const flow = texts(boardLines(INGEST, 100, flip(NO_BOARD_UI, 'workflow'), SNAP.lanes));
  assert.equal(flow[2], '▾ workflow: team-kanban.yaml');
  assert.equal(flow[3], '  team-kanban.yaml');
});

test('the owner menu opens under the header: the choices with their counts; another owner filters the table', () => {
  const t = texts(boardLines(INGEST, 80, flip(NO_BOARD_UI, 'owners'), SNAP.lanes));
  assert.match(t[0] ?? '', /owner \[me ▴\]$/);
  assert.deepEqual(t.slice(1, 5), [' ● me (JD)      7', ' ○ AB           1', ' ○ CD           1', ' ○ everyone     10']);
  const cd = texts(boardLines(INGEST, 80, boardAct(NO_BOARD_UI, KEY, {kind: 'owner', owner: 'chris-dale'}), SNAP.lanes));
  assert.match(cd[0] ?? '', /owner \[CD ▾\]$/);
  assert.match(lineWith(cd, '@active ─'), /─ 1$/);
  assert.ok(cd.some((l) => l.startsWith('t-109 ')));
});

test('a click on a title shows its lanes, epic and initiative under it; again hides it', () => {
  const ui = boardAct(NO_BOARD_UI, KEY, {kind: 'task', id: 'clickup:t-105'});
  const lines = boardLines(INGEST, 100, ui, SNAP.lanes, EPICS);
  const t = texts(lines);
  const at = t.findIndex((l) => l.startsWith('t-105 '));
  assert.equal(t[at + 1], '  lanes sync-split, sync-tests · epic Sync · initiative Reliability');
  const detail = lines[at + 1] ?? [];
  assert.deepEqual(detail.filter((s) => s.lane || s.epic).map((s) => [s.text, s.lane ?? s.epic]), [['sync-split', 'sync-split'], ['sync-tests', 'sync-tests'], ['Sync', 'sync']]);
  assert.equal(boardAct(ui, KEY, {kind: 'task', id: 'clickup:t-105'}).task, null);
  const bare = texts(boardLines(INGEST, 100, boardAct(NO_BOARD_UI, KEY, {kind: 'task', id: 'clickup:t-101'}), SNAP.lanes));
  assert.equal(bare[bare.findIndex((l) => l.startsWith('t-101 ')) + 1], '  lanes — · epic —');
});

test('an empty board and a lane with no board', () => {
  const empty = snapOf([ING({statuses: [], at: null, items: []})]).lanes[0] as Lane;
  const t = texts(boardLines(empty, 80, NO_BOARD_UI, []));
  assert.match(t[0] ?? '', /fetched -\s+\[stop\]  owner \[everyone ▾\]$/);
  assert.equal(t.at(-1), 'no task in the last fetch');
  assert.deepEqual(boardLines(snapOf([ING(undefined)]).lanes[0] as Lane, 80, NO_BOARD_UI, []), []);
});

test('the detail: the board shows in the graph tab of the ingest lane, above the map; the station line counts it', () => {
  const t = texts(detailLines(INGEST, 'graph', NOW, 100, 0, {height: 40, peers: SNAP.lanes}));
  const at = t.findIndex((l) => l.startsWith('▸ statuses'));
  assert.ok(at >= 0, t.join('\n'));
  assert.ok(t.findIndex((l) => l.startsWith('t-106 ')) > at);
  for (const board of [NO_BOARD_UI, flip(flip(NO_BOARD_UI, 's:@done'), 'statuses'), boardAct(flip(NO_BOARD_UI, 'owners'), KEY, {kind: 'task', id: 'clickup:t-105'})]) {
    const lines = texts(detailLines(INGEST, 'graph', NOW, 100, 0, {height: 40, peers: SNAP.lanes, mapLayout: 'tall', board, epics: EPICS}));
    assert.match(lines[INK_MAP.stationLine(INGEST, NOW, 100, 40, 0, 'tall', board)] ?? '', /ingest/);
  }
});

const WIDTH = 110;
function ctxFor(state: PanelState, snap: ViewSnapshot): Context {
  const layout = panelLayout(WIDTH, 60, state.mode, 0, false);
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: layout.listWidth});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT, layout, now: NOW, peers: snap.lanes};
}
const rowOf = (rows: readonly Row[], name: string): Row | undefined => rows.find((r) => r.kind === 'lane' && r.lane.lane === name);

test('clicks in the detail: the id opens, a lane is selected, a fold and an owner act, an epic shows the epics screen', () => {
  const start: PanelState = {...INITIAL, mode: 'detail', cursorId: rowOf(ctxFor(INITIAL, SNAP).rows, 'ingest-team')?.id ?? null};
  const layout = ctxFor(start, SNAP).layout;
  const d = layout.detail!;
  const pos = (state: PanelState, part: string, on: string): {line: number; col: number} => {
    const lines = detailLines(INGEST, 'graph', NOW, d.width, 0, {height: d.height - 4, peers: SNAP.lanes, board: state.board});
    const i = lines.findIndex((l) => lineText(l).includes(on));
    assert.ok(i >= 0, `no line with ${on}`);
    return {line: d.top + 3 + i, col: d.left + lineText(lines[i]!).indexOf(part)};
  };
  const target = (state: PanelState, part: string, on: string) => {
    const p = pos(state, part, on);
    return targetAt({mode: 'detail', tab: 'graph', detailScroll: 0, board: state.board}, {layout, lane: INGEST, now: NOW, peers: SNAP.lanes}, p.line, p.col)?.intent;
  };
  const click = (state: PanelState, part: string, on: string) => update(state, {type: 'click', ...pos(state, part, on)}, ctxFor(state, SNAP));
  assert.deepEqual(target(start, 't-105', 'Split the sync'), {type: 'open', url: 'https://tracker.invalid/t/t-105'});
  assert.deepEqual(target(start, 'sync-split', 'Split the sync'), {type: 'laneTo', lane: 'sync-split'});
  assert.equal(target(start, 'Blocked', 'Split the sync'), undefined, 'the status is no link');

  const [, open] = click(start, 't-105', 'Split the sync');
  assert.deepEqual(open, {type: 'openUrl', url: 'https://tracker.invalid/t/t-105'});
  const [moved] = click(start, 'sync-split', 'Split the sync');
  assert.equal(moved.cursorId, rowOf(ctxFor(moved, SNAP).rows, 'sync-split')?.id);
  assert.equal(moved.mode, 'detail', 'the detail shows the lane it selected');
  const [gone] = update(start, {type: 'laneTo', lane: 'no-such-lane'}, ctxFor(start, SNAP));
  assert.match(gone.message, /no-such-lane/);

  const [doneOpen] = click(start, '▸', '▸ @done');
  assert.ok(texts(detailLines(INGEST, 'graph', NOW, d.width, 0, {peers: SNAP.lanes, board: doneOpen.board})).some((l) => l.startsWith('t-107 ')));
  const [selected] = click(start, 'Split the sync', 'Split the sync');
  assert.equal(selected.board.task, `${KEY}\nclickup:t-105`);
  // the epic id (no epics read here) after "· epic "; its name starts there too
  const epicAt = pos(selected, ' · epic ', ' · epic ');
  const [, toEpics] = update(selected, {type: 'click', line: epicAt.line, col: epicAt.col + ' · epic '.length}, ctxFor(selected, SNAP));
  assert.deepEqual(toEpics, {type: 'saveScreen', screen: 'epics'});
  const [menu] = click(start, '[me ▾]', 'owner [me');
  const [chosen, save] = click(menu, 'AB', ' ○ AB');
  assert.equal(ownerOf(chosen.board, KEY, B), 'amy_brook');
  assert.deepEqual(save, {type: 'saveBoardOwner', key: KEY, owner: 'amy_brook'});
});

test('the owner choice is kept per lane in panel-ui.json; the other keys stay', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-board-'));
  const path = join(dir, 'panel-ui.json');
  assert.deepEqual(readBoardOwners(path), {});
  writeBoardOwner(path, KEY, 'amy_brook');
  writeBoardOwner(path, '/r/other#ingest-x', EVERYONE);
  writeBoardOwner(path, KEY, ME);
  assert.deepEqual(readBoardOwners(path), {'/r/other#ingest-x': EVERYONE, [KEY]: ME});
  assert.equal(JSON.parse(readFileSync(path, 'utf8')).map_layout, 'auto');
});

test('the inline rows stay: folded, no scope line; unfolded, the scope with one bar, then mode, buffer and fetch; no board', () => {
  const folded = buildRows(SNAP, {flipped: new Set(), allClosed: false, filter: '', width: 74});
  assert.ok(!folded.some((r) => r.id.endsWith('scope')), 'a folded ingest lane hides its scope line');
  const open = buildRows(SNAP, {flipped: new Set([KEY]), allClosed: false, filter: '', width: 74});
  const scope = open.find((r) => r.id.endsWith('scope'));
  assert.ok(scope && 'text' in scope);
  assert.equal(scope.text, 'clickup · list "Team" · assignee me', 'the row draws the bar: the text has none');
  assert.ok(open.some((r) => 'text' in r && r.text.startsWith('propose · today ')));
  assert.ok(!open.some((r) => 'text' in r && /statuses:|t-105/.test(r.text)), 'the board is in the detail, not in the list');
});

test('the epics screen does not show the board: no task names a lane there', () => {
  const ingest = gardenLane('ingest-garden', 'ingestion', {pattern_name: 'ingest', ingest: {...INGEST.ingest!, board: {...B, items: [{...B.items[0]!, lanes: ['fill-beds']}]}}});
  const out = epicsLines(epicsScreen(read(GARDEN), lanesOf([...LANES, ingest]), new Set(), '', GARDEN_NOW), 108, -1, GARDEN_NOW);
  assert.ok(!out.lines.some((l) => /⇠|t-101/.test(lineText(l))));
});

test('[stop] is in the header of the board, not on the row; a click asks first', () => {
  const lines = boardLines(INGEST, 100, NO_BOARD_UI, SNAP.lanes, EPICS);
  const stop = lines[0]?.find((s) => s.text === '[stop]');
  assert.deepEqual(stop?.board, {kind: 'stop'});
  const raw = ING(BOARD) as {ingest: Record<string, unknown>};
  const stopped = snapOf([{...raw, ingest: {...raw.ingest, stopped: true}}]).lanes[0] as Lane;
  assert.ok(!boardLines(stopped, 100, NO_BOARD_UI, []).flat().some((s) => s.text === '[stop]'), 'a stopped lane has no [stop]');
  const s: PanelState = {...INITIAL, cursorId: ctxFor(INITIAL, SNAP).rows.find((r) => r.kind === 'lane' && r.lane.lane === 'ingest-team')?.id ?? null};
  const [asked, none] = update(s, {type: 'board', act: {kind: 'stop'}}, ctxFor(s, SNAP));
  assert.equal(none, null, 'nothing stops at once');
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'stop-ingest');
});
