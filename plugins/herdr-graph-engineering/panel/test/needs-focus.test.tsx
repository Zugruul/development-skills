// [focus] on a NEEDS YOU item that points at a pane (session.sh add --list needs --pane, or a lane
// agent blocked on a prompt): the item shows [focus] left of [start]; f or a click on it switches
// Herdr to that pane (the pane [go to] effect: herdr agent focus, else the pane's tab). It never
// types into the pane. An item without a pane has no [focus]. A gone pane: effects.test.tsx
// "pane [go to]" (could not go to P: no such pane).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {PANE_LINK} from '../src/model/markdown.js';
import {DISMISS_MARK, FOCUS_MARK, type Row} from '../src/model/row-model.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {itemButtons} from '../src/model/targets.js';
import type {GraphNode, Lane, LiveAsk, OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as START, update, type PanelState} from '../src/state/hit.js';
import {RowView} from '../src/ui/RowView.js';

// NEEDS YOU open, as the user sees it when an item waits
const INITIAL: PanelState = {...START, needsOpen: true};
type Title = Extract<Row, {kind: 'title'}>;
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const need = (id: number, extra: Partial<OrchestratorNeed> = {}): OrchestratorNeed => ({session: 'graph', id, title: `Approve the prompt ${id}`, text: `approve the push prompt ${id}`, prompts: [], ...extra});
const snapOf = (needs: OrchestratorNeed[], lanes: Lane[] = []): ViewSnapshot => ({...FIXTURE, needs, lanes});
const COLUMNS = 110;
const ctxFor = (state: PanelState, snap: ViewSnapshot) => contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLUMNS, paneRows: 40,
  listWidth: splitWidth(COLUMNS).list, rowsFor: createRowsCache()});
const titles = (snap: ViewSnapshot): Title[] => ctxFor(INITIAL, snap).rows.filter((r): r is Title => r.kind === 'title');
const frame = (row: Title, width: number): string => render(<RowView row={row} selected={false} width={width} />).lastFrame() ?? '';

test('session file: a need keeps its pane; one without has none', () => {
  const needs = sessionNeeds('graph', JSON.stringify({needs: [{id: 1, person: 'access', text: 'a', pane: 'w9:p3'}, {id: 2, person: 'access', text: 'b'}]}));
  assert.equal(needs[0]?.pane, 'w9:p3');
  assert.equal(needs[1]?.pane, undefined);
});

test('a need with a pane renders [focus] left of [start]; one without has no [focus]', () => {
  const [withPane, without] = titles(snapOf([need(1, {pane: 'w9:p3'}), need(2)]));
  assert.ok(withPane && without);
  assert.equal(withPane.pane, 'w9:p3');
  assert.equal(without.pane, undefined);
  const width = splitWidth(COLUMNS).list;
  assert.match(frame(withPane, width), /\[focus\] \[start\] \[x\]\s*$/);
  assert.doesNotMatch(frame(without, width), /\[focus\]/);
});

test('f on the item switches to its pane, and only focuses: the pane [go to] effect, nothing typed', () => {
  const snap = snapOf([need(1, {pane: 'w9:p3'}), need(2)]);
  const [withPane, without] = titles(snap);
  assert.ok(withPane && without);
  const on = {...INITIAL, cursorId: withPane.id};
  const [, effect] = update(on, {type: 'goTo'}, ctxFor(on, snap));
  assert.deepEqual(effect, {type: 'openUrl', url: `${PANE_LINK}w9:p3`});
  const off = {...INITIAL, cursorId: without.id};
  const [next, none] = update(off, {type: 'goTo'}, ctxFor(off, snap));
  assert.equal(none, null);
  assert.match(next.message, /no pane/);
});

test('a click on [focus] switches to the pane; [start] next to it still starts the item', () => {
  const snap = snapOf([need(1, {pane: 'w9:p3'})]);
  const ctx = ctxFor(INITIAL, snap);
  const index = ctx.rows.findIndex((r) => r.kind === 'title');
  const row = ctx.rows[index] as Title;
  const width = ctx.layout.listWidth;
  const start = itemButtons(row, INITIAL.pending, INITIAL.outcomes).find((b) => b.intent.type === 'start')?.text ?? '';
  const focusAt = width - DISMISS_MARK.length - 1 - start.length - 1 - FOCUS_MARK.length;
  assert.equal(frame(row, width).indexOf(FOCUS_MARK), focusAt, 'the click columns are where the row draws [focus]');
  const line = ctx.layout.listTop + index;
  const [, effect] = update(INITIAL, {type: 'click', line, col: focusAt + 1}, ctx);
  assert.deepEqual(effect, {type: 'openUrl', url: `${PANE_LINK}w9:p3`});
  const [, started] = update(INITIAL, {type: 'click', line, col: focusAt + FOCUS_MARK.length + 2}, ctx);
  assert.notEqual(started?.type, 'openUrl');
});

test('a lane agent blocked on a prompt: its NEEDS YOU item gets the agent as its pane, with [focus]', () => {
  const node: GraphNode = {...(base.nodes[0] as GraphNode), node: 'impl', status: 'running', agent: 'claude-a-impl', live: 'blocked'};
  const ask = {node: 'impl', agent: 'claude-a-impl', text: 'Allow git push?', gen: 'g1'} as LiveAsk;
  const lane: Lane = {...base, lane: 'a', section: 'needs', owner: 'head', questions: [], asks: [ask], question: '', question_live: true, attention: [], recent: [],
    prs: [], nodes: [node], goal: null, closed: null};
  const row = titles(snapOf([], [lane])).find((r) => r.ref?.kind === 'live');
  assert.equal(row?.pane, 'claude-a-impl');
  const on = {...INITIAL, cursorId: row?.id ?? ''};
  const snap = snapOf([], [lane]);
  assert.deepEqual(update(on, {type: 'goTo'}, ctxFor(on, snap))[1], {type: 'openUrl', url: `${PANE_LINK}claude-a-impl`});
});
