// Lane cards fold and unfold: a click on a lane head's caret toggles it, and
// each section header's [collapse] [expand] fold or unfold every card of that section.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, groupButtons, type Row} from '../src/model/rows.js';
import type {Lane, Section, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {INITIAL as START, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {SectionHeader} from '../src/ui/SectionHeader.js';
import type {Key} from 'ink';

const WIDTH = 60;
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
// every lane starts folded (collapsed-default.test.tsx); these tests start with the active lanes unfolded by the user
const INITIAL: PanelState = {...START, flipped: new Set(FIXTURE.lanes.filter((l) => !['done', 'closed', 'monitoring', 'ingestion'].includes(l.section)).map(laneKey))};

function ctxFor(state: PanelState, snap: ViewSnapshot = FIXTURE): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: WIDTH});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: WIDTH, detail: null}};
}
type Header = Extract<Row, {kind: 'header'}>;
const header = (rows: readonly Row[], section: Section): Header => rows.find((r): r is Header => r.kind === 'header' && r.section === section) as Header;
const folds = (rows: readonly Row[], section: Section): boolean[] => rows.flatMap((r) => (r.kind === 'lane' && r.lane.section === section ? [r.folded] : []));
const labels = (rows: readonly Row[], section: Section): string[] => groupButtons(header(rows, section), WIDTH).map((b) => b.text);
const click = (s: PanelState, line: number, col: number): PanelState => update(s, {type: 'click', line, col}, ctxFor(s))[0];

test('a click on the caret of a lane head folds it, and a second click unfolds it', () => {
  const line = ctxFor(INITIAL).rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'rate-limit');
  const folded = click(INITIAL, line, 0);
  const row = ctxFor(folded).rows[line];
  assert.ok(row?.kind === 'lane' && row.folded, 'the first click on ▾ folds the lane');
  assert.equal(folded.mode, 'list', 'a caret click does not open the detail');
  const open = click(folded, line, 0);
  const again = ctxFor(open).rows[line];
  assert.ok(again?.kind === 'lane' && !again.folded, 'the second click on ▸ unfolds it');
  assert.equal(open.mode, 'list');
});

test('the fold survives a refresh: new lane data keeps the folded lane folded', () => {
  const line = ctxFor(INITIAL).rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'rate-limit');
  const s = click(INITIAL, line, 1);
  const refreshed: ViewSnapshot = {...FIXTURE, now: '2026-12-02T18:00:00Z', lanes: FIXTURE.lanes.map((l) => ({...l}))};
  const row = ctxFor(s, refreshed).rows.find((r) => r.kind === 'lane' && r.lane.lane === 'rate-limit');
  assert.ok(row?.kind === 'lane' && row.folded);
});

test('header labels: both when mixed, only [collapse] when all open, only [expand] when all folded', () => {
  const rows = ctxFor(INITIAL).rows;
  assert.deepEqual(folds(rows, 'working'), [false, false]);
  assert.deepEqual(labels(rows, 'working'), ['[collapse]'], 'all expanded: no [expand]');
  assert.deepEqual(labels(rows, 'done'), ['[expand]'], 'all collapsed: no [collapse]');
  const line = rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'rate-limit');
  const mixed = ctxFor(click(INITIAL, line, 0)).rows;
  assert.deepEqual(labels(mixed, 'working'), ['[collapse]', '[expand]'], 'mixed: both');
  const b = groupButtons(header(mixed, 'working'), WIDTH);
  assert.equal(b.at(-1)?.to, WIDTH, 'the labels sit at the right end');
  const none: Header = {kind: 'header', id: 'Hneeds', section: 'needs', title: 'NEEDS YOU', count: 1, collapse: false, expand: false};
  assert.deepEqual(groupButtons(none, WIDTH), [], 'no lane card: no label');
});

test('a click on [collapse] or [expand] changes every card of that group only', () => {
  const rows = ctxFor(INITIAL).rows;
  const line = rows.findIndex((r) => r.kind === 'header' && r.section === 'working');
  const before = {review: folds(rows, 'reviewing'), done: folds(rows, 'done')};
  const [collapse] = groupButtons(header(rows, 'working'), WIDTH);
  const closed = click(INITIAL, line, collapse?.from ?? -1);
  const after = ctxFor(closed).rows;
  assert.deepEqual(folds(after, 'working'), [true, true]);
  assert.deepEqual({review: folds(after, 'reviewing'), done: folds(after, 'done')}, before, 'other groups keep their folds');
  assert.deepEqual(labels(after, 'working'), ['[expand]']);
  const [expand] = groupButtons(header(after, 'working'), WIDTH);
  const opened = click(closed, line, expand?.from ?? -1);
  assert.deepEqual(folds(ctxFor(opened).rows, 'working'), [false, false]);
  assert.equal(click(INITIAL, line, 0), INITIAL, 'a click on the header title does nothing');
});

test('keys - and + fold and unfold the group of the selected row', () => {
  assert.deepEqual(keyToIntent('-', {} as Key, 'list'), {type: 'foldGroup', section: null, open: false});
  assert.deepEqual(keyToIntent('+', {} as Key, 'list'), {type: 'foldGroup', section: null, open: true});
  const id = ctxFor(INITIAL).rows.find((r) => r.kind === 'lane' && r.lane.lane === 'cache-headers')?.id ?? null;
  const s: PanelState = {...INITIAL, cursorId: id};
  const [next] = update(s, {type: 'foldGroup', section: null, open: false}, ctxFor(s));
  assert.deepEqual(folds(ctxFor(next).rows, 'working'), [true, true]);
  assert.deepEqual(folds(ctxFor(next).rows, 'planning'), [false]);
});

test('the header row draws its labels at the right end', () => {
  const h = header(ctxFor(INITIAL).rows, 'working');
  const {lastFrame} = render(<SectionHeader row={{...h, expand: true}} width={WIDTH} />);
  const line = strip(lastFrame());
  assert.match(line, /^WORKING \(2\) +\[collapse\]\[expand\]$/);
  assert.equal(line.length, WIDTH);
});
