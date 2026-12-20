// The epics screen: each key and each click of the screen, the cursor, the card on it, the empty
// screen, and that no key acts on the hidden row of control. Every name is invented
// (test/epics-fixture.ts).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {epicCursorIndex, epicItemId, groupOf, type EpicItem} from '../src/model/epics.js';
import {lineText, type Line} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {mockEffects} from '../src/source/effects.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL as START, interactiveAt, settle, update, type Effect, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import type {Intent} from '../src/state/intent.js';
import {App} from '../src/ui/App.js';
import {closedRefs, epic, GARDEN, initiative, lane, LANES, lanesOf, question, read, ref, ROOT, SHED, SNAP, snapOf} from './epics-fixture.js';

const ctxOf = (state: PanelState, snap: ViewSnapshot = SNAP, columns = 110, rows = 50): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap: ViewSnapshot = SNAP, columns = 110, rows = 50): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns, rows));
/** Intents one after the other; the last effect. */
function run(state: PanelState, intents: readonly Intent[], snap: ViewSnapshot = SNAP): [PanelState, Effect | null] {
  return intents.reduce<[PanelState, Effect | null]>(([s], i) => act(s, i, snap), [state, null]);
}
const ON: PanelState = {...INITIAL, screen: 'epics'};
const itemsOf = (state: PanelState, snap: ViewSnapshot = SNAP): readonly EpicItem[] => ctxOf(state, snap).epics?.items ?? [];
/** The id of the selected row. */
const at = (state: PanelState, snap: ViewSnapshot = SNAP): string | undefined => {
  const items = itemsOf(state, snap);
  return items[epicCursorIndex(items, state.epicsCursor)]?.id;
};
const task = (name: string, root = ROOT): string => `t:${root}#${name}`;
/** The epics screen with the cursor on a row. */
function on(id: string, base: PanelState = ON, snap: ViewSnapshot = SNAP): PanelState {
  const items = itemsOf(base, snap);
  const i = items.findIndex((x) => x.id === id);
  assert.ok(i >= 0, `no row ${id} in ${items.map((x) => x.id).join(' ')}`);
  return {...base, epicsCursor: {id, group: groupOf(items[i] as EpicItem), at: i}};
}
const FENCE = epicItemId('fence');
const BEDS = epicItemId('beds');
const DONE_OPEN = act(on('done'), {type: 'activate'})[0];
/** A screen line and column of a text, from the lines as drawn. */
function place(lines: readonly Line[], top: number, text: string, part = text): {line: number; col: number} {
  const i = lines.findIndex((l) => lineText(l).includes(text));
  assert.ok(i >= 0, `no ${text} in\n${lines.map(lineText).join('\n')}`);
  return {line: top + i, col: lineText(lines[i] as Line).indexOf(part)};
}
const onScreen = (state: PanelState, text: string, part = text, snap = SNAP): {line: number; col: number} => {
  const ctx = ctxOf(state, snap);
  return place(ctx.epicsDrawn ?? [], ctx.layout.listTop - state.epicsScroll, text, part);
};
const click = (state: PanelState, text: string, part = text, snap = SNAP): [PanelState, Effect | null] => act(state, {type: 'click', ...onScreen(state, text, part, snap)}, snap);
const clickCard = (state: PanelState, text: string, snap = SNAP): [PanelState, Effect | null] => {
  const {card} = ctxOf(state, snap);
  return act(state, {type: 'click', ...place(card.lines as unknown as readonly Line[], card.top, text)}, snap);
};
const cardText = (state: PanelState, snap = SNAP): string => ctxOf(state, snap).card.lines.map((l) => lineText(l as never)).join('\n');

// ---- move and scroll ----

test('↑ ↓, page, g, G and the wheel: the cursor moves over the rows and stays in view', () => {
  assert.equal(at(ON), BEDS, 'the first row at the start');
  assert.equal(at(act(ON, {type: 'move', delta: 1})[0]), task('fill-beds'));
  assert.equal(at(act(ON, {type: 'move', delta: -1})[0]), BEDS);
  assert.equal(at(act(ON, {type: 'edge', to: 'last'})[0]), 'done');
  assert.equal(at(act(on('done'), {type: 'edge', to: 'first'})[0]), BEDS);
  // a short pane
  let state = ON;
  for (let i = 0; i < 14; i += 1) {
    state = act(state, {type: 'move', delta: 1}, SNAP, 48, 24)[0];
    const e = ctxOf(state, SNAP, 48, 24).epics;
    const i2 = epicCursorIndex(e?.items ?? [], state.epicsCursor);
    assert.ok((e?.itemLines[i2] ?? 0) >= state.epicsScroll && (e?.itemLast[i2] ?? 0) < state.epicsScroll + (e?.rows ?? 0), `row ${i2} is in view`);
  }
  const paged = act(ON, {type: 'page', direction: 1}, SNAP, 48, 24)[0];
  assert.notEqual(at(paged), BEDS);
  assert.equal(at(act(paged, {type: 'page', direction: -1}, SNAP, 48, 24)[0]), BEDS);
  const wheel = act(ON, {type: 'wheel', lines: 1}, SNAP, 48, 24)[0];
  assert.equal(wheel.epicsScroll, 3);
  assert.equal(at(wheel), BEDS, 'the wheel leaves the cursor');
  assert.equal(act(ON, {type: 'wheel', lines: -1}, SNAP, 48, 24)[0].epicsScroll, 0);
});

// ---- Enter, Space, ← →, - + ----

test('Enter: an epic, No epic and Done fold or open, and the fold is saved', () => {
  for (const [id, saved] of [[FENCE, '-e:fence'], ['none', '-none'], ['done', '+done'], [epicItemId('shears'), '+e:shears']] as const) {
    const [next, effect] = act(on(id), {type: 'activate'});
    assert.deepEqual(effect, {type: 'saveEpicsFold', folds: [saved]}, id);
    assert.equal(at(next), id, 'the cursor stays on it');
    const [back, again] = act(next, {type: 'activate'});
    assert.deepEqual(again, {type: 'saveEpicsFold', folds: []}, id);
    assert.equal(back.epicsFolds.size, 0);
  }
});

test('Enter on a task opens its details on this screen, graph tab; the filter, the list and control stay', () => {
  const [next, effect] = act({...on(task('paint-fence')), filter: 'fence'}, {type: 'activate'});
  assert.equal(effect, null);
  assert.deepEqual([next.screen, next.mode, next.tab, next.cursorId, next.filter, next.needsOpen], ['epics', 'list', 'graph', null, 'fence', false]);
  assert.equal(ctxOf(next).detailLane?.lane, 'paint-fence');
  assert.equal(at(next), task('paint-fence'));
  const [gone, none] = act(on(task('sweep-yard')), {type: 'activate'}, {...SNAP, lanes: LANES.filter((l) => l.lane !== 'sweep-yard')});
  assert.equal(none, null);
  assert.equal(gone.screen, 'epics');
  assert.match(gone.message, /sweep-yard/);
});

test('Enter on a closed epic: the footer says its "done when"', () => {
  const [next, effect] = act(on('c:path', DONE_OPEN), {type: 'activate'});
  assert.equal(effect, null);
  assert.equal(next.message, 'Stone path · done when: The path is dry.');
});

test('Space ← →: a group folds and opens; ← on a task folds its epic and selects it; ← on a closed epic selects Done', () => {
  for (const id of [FENCE, 'none']) {
    assert.equal(act(on(id), {type: 'fold', open: false})[0].epicsFolds.size, 1);
    assert.equal(act(on(id), {type: 'fold', open: true})[0].epicsFolds.size, 0, 'already open');
    assert.equal(act(on(id), {type: 'fold', open: null})[0].epicsFolds.size, 1);
  }
  assert.equal(act(on('done'), {type: 'fold', open: true})[0].epicsFolds.size, 1);
  const t = on(task('post-holes', SHED));
  const [folded, effect] = act(t, {type: 'fold', open: false});
  assert.equal(at(folded), FENCE);
  assert.deepEqual(effect, {type: 'saveEpicsFold', folds: ['-e:fence']});
  for (const open of [null, true]) {
    const [same, none] = act(t, {type: 'fold', open});
    assert.deepEqual([at(same), same.epicsFolds.size, none], [at(t), 0, null]);
    assert.equal(act(on('c:path', DONE_OPEN), {type: 'fold', open})[1], null);
  }
  const [done, kept] = act(on('c:path', DONE_OPEN), {type: 'fold', open: false});
  assert.deepEqual([at(done), kept], ['done', null]);
  assert.ok(done.epicsFolds.has('+done'), 'Done stays open');
});

test('- and +: all groups fold, and open', () => {
  const [shut] = act(on(task('paint-fence')), {type: 'foldGroup', section: null, open: false});
  assert.deepEqual(itemsOf(shut).map((i) => i.id), [BEDS, FENCE, 'e:shears', 'e:pond', 'e:maze', 'none', 'done']);
  assert.equal(at(shut), FENCE, 'the epic of the selected task');
  const [open, effect] = act(shut, {type: 'foldGroup', section: null, open: true});
  assert.ok(itemsOf(open).some((i) => i.id === 'c:path'));
  assert.deepEqual(effect, {type: 'saveEpicsFold', folds: ['+e:shears', '+done']});
});

test('the folds are the same after a restart', () => {
  const [shut, effect] = act(on(FENCE), {type: 'activate'});
  const saved = effect?.type === 'saveEpicsFold' ? effect.folds : [];
  assert.deepEqual(itemsOf({...ON, epicsFolds: new Set(saved)}), itemsOf(shut));
});

test('a saved fold says nothing in the footer', () => {
  const effect: Effect = {type: 'saveEpicsFold', folds: []};
  assert.equal(settle({...ON, message: 'keep me'}, effect, {ok: true, message: ''}).message, 'keep me');
});

// ---- a f o O s i x ----

const FILES = [{path: '/r/garden/plan.md', label: 'plan', kind: 'file'}];
const PR = {number: 7, url: 'https://example.com/pull/7', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null} as Lane['prs'][number];
const FULL = LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs: [PR], questions: [question(3, {files: FILES as never})]} : l.lane === 'sweep-yard' ? {...l, prs: [{...PR, number: 8, url: 'https://example.com/pull/8'}]} : l));
const RICH = snapOf(GARDEN, FULL);

test('a s o O on an epic, No epic, Done and a closed epic act on the item of the card, f does not; s and O on its task too', () => {
  const done = act(on('done', ON, RICH), {type: 'activate'}, RICH)[0];
  for (const state of [on(FENCE, ON, RICH), on(BEDS, ON, RICH), on('none', ON, RICH), on('done', ON, RICH), on('c:path', done, RICH), on(task('paint-fence'), ON, RICH)]) {
    const [answered, e1] = act(state, {type: 'answer'}, RICH);
    assert.equal(e1, null);
    assert.equal(answered.popup?.kind === 'answer' ? answered.popup.key : '', `${ROOT}#paint-fence`);
    assert.equal(answered.screen, 'epics');
    const [, focus] = act(state, {type: 'goTo'}, RICH);
    assert.equal(focus?.type === 'focusAgent' ? focus.lane.lane : '', at(state, RICH) === task('paint-fence') ? 'paint-fence' : '');
    const [, start] = act(state, {type: 'start'}, RICH);
    assert.equal(start?.type === 'startItem' ? start.item.kind : '', 'lane-question');
    const [, files] = act(state, {type: 'itemFiles'}, RICH);
    assert.deepEqual(files, {type: 'openFiles', paths: ['/r/garden/plan.md']});
    const [, pr] = act(state, {type: 'openPr'}, RICH);
    assert.deepEqual(pr, {type: 'openUrl', url: PR.url});
  }
});

test('on a task with no item: f and o act on that task; a and s do nothing and say so', () => {
  const state = on(task('sweep-yard'), ON, RICH);
  const [, focus] = act(state, {type: 'goTo'}, RICH);
  assert.equal(focus?.type === 'focusAgent' ? focus.lane.lane : '', 'sweep-yard');
  assert.deepEqual(act(state, {type: 'openPr'}, RICH)[1], {type: 'openUrl', url: 'https://example.com/pull/8'});
  for (const type of ['answer', 'start', 'itemFiles'] as const) {
    const [next, effect] = act(state, {type}, RICH);
    assert.deepEqual([effect, next.popup], [null, null], type);
    assert.notEqual(next.message, '', type);
  }
  for (const type of ['answer', 'start'] as const) assert.match(act(state, {type}, RICH)[0].message, /sweep-yard/);
});

test('the cursor of control and its mode are the same after a key that acts on a task', () => {
  const state: PanelState = {...on(task('paint-fence')), cursorId: `L${ROOT}#sweep-yard`, mode: 'detail', scroll: 4};
  const [next] = act(state, {type: 'answer'});
  assert.deepEqual([next.cursorId, next.mode, next.scroll, next.screen], [state.cursorId, 'detail', 4, 'epics']);
});

test('a and s with no item on the card, or with the card hidden, act on nothing', () => {
  const calm = snapOf({epics: [epic('a', 'Apples', [ref('sweep-yard', 'working')])]}, LANES.filter((l) => l.section === 'working'));
  for (const type of ['answer', 'start', 'openPr', 'itemFiles'] as const) {
    const [next, effect] = act(ON, {type}, calm);
    assert.deepEqual([effect, next.popup], [null, null]);
    assert.match(next.message, /no item/);
    assert.match(act({...ON, strip: false}, {type})[0].message, /hidden/);
    assert.equal(act({...ON, strip: false}, {type})[1], null);
  }
});

test('i dismisses the card after two presses, on an epic and on a task', () => {
  for (const id of [FENCE, task('paint-fence'), 'done']) {
    const [armed, first] = act(on(id), {type: 'cardDismiss'});
    assert.equal(first, null);
    assert.equal(armed.cardArmed?.act, 'dismiss');
    const [, effect] = act(armed, {type: 'cardDismiss'});
    assert.deepEqual(effect?.type === 'dismiss' ? effect.target : null, {kind: 'question', key: `${ROOT}#paint-fence`, id: 3});
  }
});

test('x: a done task asks to move to closed; another task and each group say what to do', () => {
  const snap = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'done'), ref('wash', 'working')])]}, [lane('pick', 'done'), lane('wash', 'working')]);
  const [asked, none] = act(on(task('pick'), ON, snap), {type: 'close'}, snap);
  assert.equal(none, null);
  assert.deepEqual(asked.popup, {kind: 'confirm', key: `${ROOT}#pick`, verb: 'close'});
  const [, effect] = act(asked, {type: 'submit'}, snap);
  assert.equal(effect?.type === 'closeLane' ? effect.lane.lane : '', 'pick');
  const [other] = act(on(task('wash'), ON, snap), {type: 'close'}, snap);
  assert.deepEqual([other.popup, other.message], [null, 'x moves a DONE lane to CLOSED']);
  for (const state of [on(FENCE), on('none'), on('done'), on('c:path', DONE_OPEN)]) {
    const [next, e] = act(state, {type: 'close'});
    assert.deepEqual([next.popup, e], [null, null]);
    assert.match(next.message, /in the chat/);
  }
});

test('x while the dismiss of the card is armed never dismisses', () => {
  const header: PanelState = {...on(FENCE), cursorId: 'Hneeds'};
  const [armed] = act(header, {type: 'cardDismiss'});
  const [next, effect] = act(armed, {type: 'close'});
  assert.deepEqual([effect, next.cardArmed], [null, null]);
});

const landable = (pr: Partial<Lane['prs'][number]>, station: string, waits: string): ViewSnapshot => snapOf({epics: [epic('a', 'Apples', [ref('pick', 'landable'), ref('wash', 'working')])]},
  [lane('pick', 'landable', {prs: [{...PR, ...pr}], next_step: {station, kind: 'post', waits_for: waits}}), lane('wash', 'working')]);
const MERGE = landable({}, 'merge', 'you: auto-merge is off');
const DRAFT = landable({isDraft: true}, 'ready', 'you: mark it ready');

test('s twice confirms [approve merge] and [mark ready], on an epic and on the task', () => {
  for (const [snap, label, wanted] of [[MERGE, 's approve merge', 'merge'], [DRAFT, 's mark ready', 'ready']] as const) {
    for (const id of ['e:a', task('pick')]) {
      const state = on(id, ON, snap);
      assert.ok(cardText(state, snap).includes(label), cardText(state, snap));
      const [armed, none] = act(state, {type: 'start'}, snap);
      assert.deepEqual([none, armed.cardArmed?.act], [null, 'approve'], id);
      const [sent, effect] = act(armed, {type: 'start'}, snap);
      assert.equal(effect?.type === 'startItem' && effect.item.kind === 'lane-next' ? effect.item.wanted : '', wanted, id);
      assert.deepEqual([sent.cardArmed, sent.screen], [null, 'epics']);
    }
  }
});

test('s on an ingest task starts its next item, as on control: the card shows no s for its [fix] there', () => {
  const ingest = {source: 'github', scope: 'r', query: '', buffer: {size: 1, next: {id: '#7', title: 'Feed item'}}, proposals: {open: 0}} as unknown as NonNullable<Lane['ingest']>;
  const failed = {...(LANES[1]?.nodes[0] as Lane['nodes'][number]), status: 'failed', started_at: '2026-03-20T01:00:00Z', ended_at: '2026-03-20T02:00:00Z'} as Lane['nodes'][number];
  const feed = (extra: Partial<Lane> = {}): ViewSnapshot => snapOf({epics: [epic('a', 'Apples', [ref('feed', 'ingestion')])]}, [lane('feed', 'ingestion', {ingest, state_since: '2026-03-20T00:00:00Z', ...extra})]);
  const broken = feed({nodes: [failed]});
  for (const snap of [feed(), broken]) assert.equal(act(on(task('feed'), ON, snap), {type: 'start'}, snap)[1]?.type, 'startIngest');
  assert.match(cardText(on(task('feed'), ON, broken), broken), /\[fix\]/);
  assert.match(cardText(on('e:a', ON, broken), broken), /\[s fix\]/);
  assert.equal(act(on('e:a', ON, broken), {type: 'start'}, broken)[1]?.type, 'startItem');
});

test('on a task with no lane data yet the card shows no key letters: the keys stop there; on the epic row a and s stay', () => {
  const snap = snapOf({epics: [epic('a', 'Apples', [ref('ghost', 'working'), ref('pick', 'needs')])]}, [lane('pick', 'needs', {questions: [question(4)], nodes: LANES[0]?.nodes ?? []})]);
  const ghost = on(task('ghost'), ON, snap);
  for (const label of ['answer', 'start', 'focus']) {
    assert.ok(cardText(ghost, snap).includes(`[${label}]`), cardText(ghost, snap));
    // f acts on the selected row only
    const onEpic = label === 'focus' ? '[focus]' : `[${label.charAt(0)} ${label}]`;
    assert.ok(cardText(on('e:a', ON, snap), snap).includes(onEpic), cardText(on('e:a', ON, snap), snap));
  }
  for (const intent of [{type: 'answer'}, {type: 'start'}, {type: 'goTo'}] as const) {
    const [next, effect] = act(ghost, intent, snap);
    assert.deepEqual([effect, next.popup], [null, null], intent.type);
  }
});

test('s while [approve merge] is armed: on another task, or with the card hidden, it sends nothing', () => {
  const [armed] = act(on('e:a', ON, MERGE), {type: 'start'}, MERGE);
  for (const state of [on(task('wash'), armed, MERGE), {...armed, strip: false}]) {
    const [next, effect] = act(state, {type: 'start'}, MERGE);
    assert.deepEqual([effect, next.cardArmed], [null, null]);
    assert.notEqual(next.message, '');
  }
});

// ---- the filter, n b e d, Shift+← →, Esc, the other keys ----

test('a filter on the name of an epic or an initiative: the card has the items of the tasks that show', () => {
  const need = {session: 'head', id: 1, title: 'Buy seeds', text: 'Buy seeds', prompts: []};
  const snap = snapOf({...GARDEN, none: [ref('sweep-yard', 'working'), ref('trim-hedge', 'needs')]}, [...FULL, lane('trim-hedge', 'needs', {questions: [question(4)]})], {needs: [need]});
  for (const filter of ['New fence', 'green garden']) {
    const state = on(task('paint-fence'), {...ON, filter}, snap);
    for (const s of [state, {...ON, filter}]) {
      assert.match(cardText(s, snap), /paint-fence · New fence · question/, filter);
      assert.equal(act(s, {type: 'start'}, snap)[1]?.type, 'startItem');
      assert.equal(act(s, {type: 'answer'}, snap)[0].popup?.kind, 'answer');
      assert.match(act(s, {type: 'nextKind', kind: 'needs', delta: 1}, snap)[0].message, /1 of 1 · paint-fence/, 'not the task of another epic, not the orchestrator');
    }
    // the footer counts what the card leaves out: trim-hedge and the orchestrator need
    for (const needsOpen of [false, true]) assert.deepEqual(ctxOf({...state, needsOpen}, snap).alertsAll, ['2 that need you hidden by the filter (Esc clears it)']);
    assert.match(cardText({...state, screen: 'control'}, snap), /nothing needs you/, 'control filters as before');
  }
  assert.match(cardText({...ON, filter: 'trim'}, snap), /trim-hedge/);
  assert.match(cardText({...ON, filter: 'feat/paint'}, snap), /paint-fence/, 'a lane by its branch, as on control');
});

test('- and + under a filter leave the groups that it holds open, and save nothing', () => {
  for (const folds of [[], ['-e:fence']]) {
    const state: PanelState = {...ON, filter: 'paint', epicsFolds: new Set(folds)};
    for (const open of [false, true]) {
      const [next, effect] = act(state, {type: 'foldGroup', section: null, open});
      assert.deepEqual([[...next.epicsFolds], effect], [folds, null]);
      assert.match(next.message, /the filter holds/);
    }
  }
  // an epic that the filter finds by its own name is not held open
  const [named, saved] = act({...ON, filter: 'New fence'}, {type: 'foldGroup', section: null, open: false});
  assert.deepEqual([[...named.epicsFolds], saved], [['-e:fence'], {type: 'saveEpicsFold', folds: ['-e:fence']}]);
});

test('/ filters by name; a match in a folded epic shows; the cursor starts at the first row; the folds stay', () => {
  const folded = act(on(FENCE), {type: 'activate'})[0];
  const typing = act(folded, {type: 'filterStart'})[0];
  assert.equal(typing.filterEditing, true);
  const [found] = run(typing, [...'post'].map((text): Intent => ({type: 'text', text})));
  assert.deepEqual(itemsOf(found).map((i) => i.id), [FENCE, task('post-holes', SHED)]);
  assert.deepEqual([...found.epicsFolds], ['-e:fence']);
  const [kept] = act(found, {type: 'submit'});
  const [tried, effect] = act(kept, {type: 'fold', open: false});
  assert.equal(effect, null, 'the filter holds it open');
  assert.match(tried.message, /filter/);
  const [cleared] = act(kept, {type: 'back'});
  assert.deepEqual([cleared.filter, cleared.screen], ['', 'epics']);
  assert.ok(!itemsOf(cleared).some((i) => i.id === task('post-holes', SHED)));
  const [left, save] = act(cleared, {type: 'back'});
  assert.deepEqual([left.screen, save], ['control', {type: 'saveScreen', screen: 'control'}]);
});

test('n puts the next NEEDS YOU item on the card and goes to its task, or to its folded epic', () => {
  const lanes = [...LANES, lane('trim-hedge', 'needs', {questions: [question(4)]})];
  const snap = snapOf({...GARDEN, epics: [...(GARDEN.epics ?? []), epic('hedge', 'Hedge', [ref('trim-hedge', 'needs')])]}, lanes);
  const [first] = act(ON, {type: 'nextKind', kind: 'needs', delta: 1}, snap);
  assert.equal(at(first, snap), task('trim-hedge'), 'the card shows paint-fence at the start: the next one');
  assert.match(cardText(first, snap), /trim-hedge · Hedge · question/);
  const folded: PanelState = {...first, epicsFolds: new Set(['-e:fence'])};
  const [next] = act(folded, {type: 'nextKind', kind: 'needs', delta: 1}, snap);
  assert.equal(at(next, snap), FENCE);
  assert.match(cardText(next, snap), /paint-fence · New fence · question/);
  assert.match(next.message, /1 of 2 · paint-fence/);
});

test('b e d go to the next blocked, failed or done task; in a folded epic to that epic', () => {
  const broken = {...(LANES[1]?.nodes[0] as Lane['nodes'][number]), status: 'failed'} as Lane['nodes'][number];
  const lanes = [lane('held', 'paused'), lane('broke', 'working', {nodes: [broken]}), lane('ready', 'done')];
  const snap = snapOf({epics: [epic('a', 'Apples', [ref('held', 'paused'), ref('broke', 'working')]), epic('b', 'Berries', [ref('ready', 'done')])]}, lanes);
  const go = (kind: 'blocked' | 'failed' | 'done', state = ON): string | undefined => at(act(state, {type: 'nextKind', kind, delta: 1}, snap)[0], snap);
  assert.deepEqual([go('blocked'), go('failed'), go('done')], [task('held'), task('broke'), task('ready')]);
  assert.equal(go('done', {...ON, epicsFolds: new Set(['-e:b'])}), 'e:b');
  assert.match(act(ON, {type: 'nextKind', kind: 'failed', delta: 1}, SNAP)[0].message, /nothing failed/);
});

test('Shift+← → and the [‹][›] of the card step its items: to the task, its folded epic, or the first row with no lane', () => {
  const two = [...LANES.filter((l) => l.lane !== 'paint-fence'), lane('paint-fence', 'needs', {questions: [question(3), question(4)]})];
  const need = {session: 'head', id: 1, title: 'Buy seeds', text: 'Buy seeds', prompts: []};
  const snap = snapOf(GARDEN, two, {needs: [need]});
  const start = on('done', ON, snap);
  const [a] = act(start, {type: 'cardStep', delta: 1}, snap);
  assert.equal(at(a, snap), task('paint-fence'));
  assert.match(cardText(a, snap), /2 of 3/);
  const [b] = act(a, {type: 'cardStep', delta: 1}, snap);
  assert.match(cardText(b, snap), /3 of 3/, 'the second question of the same task');
  const [c] = act(b, {type: 'cardStep', delta: 1}, snap);
  assert.deepEqual([at(c, snap), /1 of 3/.test(cardText(c, snap))], [BEDS, true]);
  assert.match(cardText(c, snap), /Buy seeds/);
  const [d] = clickCard({...c, epicsFolds: new Set(['-e:fence'])}, '[›]', snap);
  assert.equal(at(d, snap), FENCE);
  const [e] = clickCard(a, '[‹]', snap);
  assert.match(cardText(e, snap), /1 of 3/);
});

test('? ! m M V r and a typed ` act as on control', () => {
  assert.equal(act(ON, {type: 'help'})[0].popup?.kind, 'help');
  assert.equal(act(ON, {type: 'alerts'})[0].popup?.kind, 'alerts');
  assert.equal(act(ON, {type: 'stats'})[0].popup?.kind, 'stats');
  assert.equal(act(ON, {type: 'look'})[0].popup?.kind, 'look');
  assert.equal(act(ON, {type: 'strip'})[0].strip, false);
  assert.deepEqual(act(ON, {type: 'refresh'})[1], {type: 'refresh'});
  assert.equal(act(ON, {type: 'addressAll'})[1]?.type, 'addressAll', 'N sends the NEEDS YOU items, as on control');
  assert.equal(act(ON, {type: 'screen', screen: 'toggle'})[0].screen, 'standup');
});

const OTHERS: readonly Intent[] = [
  {type: 'closedButton', button: 'all'}, {type: 'closedButton', button: 'some'}, {type: 'stopMonitor'}, {type: 'dataPane'},
  {type: 'timeView'}, {type: 'boxes'}, {type: 'why'}, {type: 'rounds'}, {type: 'zoom'}, {type: 'nodeStep', delta: 1}, {type: 'nodeFile', key: 'P'}, {type: 'reportFile', delta: 1}, {type: 'heading', delta: 1},
  {type: 'tab', delta: 1}, {type: 'tabTo', tab: 'graph'}, {type: 'standupNote'}, {type: 'standupArchive'},
];

test('no key acts on the hidden row of control: each other key does nothing and says where it acts', () => {
  const closed = lane('old-task', 'closed', {closed: '2026-03-19T00:00:00Z'});
  const monitor = lane('paint-fence', 'needs', {questions: [question(3)]});
  const snap = snapOf(GARDEN, [...LANES.filter((l) => l.lane !== 'paint-fence'), monitor, closed]);
  for (const mode of ['list', 'detail'] as const) {
    for (const id of [BEDS, task('sweep-yard'), 'done']) {
      const state: PanelState = {...on(id, ON, snap), cursorId: `L${ROOT}#paint-fence`, mode};
      for (const intent of OTHERS) {
        const [next, effect] = act(state, intent, snap);
        assert.equal(effect, null, intent.type);
        assert.deepEqual({...next, message: ''}, {...state, message: ''}, intent.type);
        assert.match(next.message, /control/, intent.type);
      }
    }
  }
});

// ---- the clicks ----

test('a click selects a row; a second click acts as Enter; a click on ▾ folds at once', () => {
  const [picked, none] = click(ON, 'New fence');
  assert.deepEqual([at(picked), none], [FENCE, null]);
  assert.equal(click(picked, 'New fence')[0].epicsFolds.size, 1);
  const [folded] = click(ON, '▾ New fence', '▾');
  assert.deepEqual([at(folded), [...folded.epicsFolds]], [FENCE, ['-e:fence']]);
  const [onTask] = click(ON, 'sweep-yard');
  assert.equal(at(onTask), task('sweep-yard'));
  assert.deepEqual([click(onTask, 'sweep-yard')[0].screen, click(onTask, 'sweep-yard')[0].inPlace?.key], ['epics', `${ROOT}#sweep-yard`]);
  assert.equal(at(click(ON, '█████░░░░░ 2/4')[0]), FENCE, 'each part of the row');
  for (const text of ['A GREEN GARDEN', 'EPIC  ']) assert.deepEqual(click(ON, text), [ON, null]);
});

test('the pointer is a hand only where a click acts; no row of control takes a hover', () => {
  const state = ON;
  const ctx = ctxOf(state);
  const p = onScreen(state, 'New fence');
  assert.equal(interactiveAt(state, p.line, p.col, ctx), true);
  const h = onScreen(state, 'A GREEN GARDEN');
  assert.equal(interactiveAt(state, h.line, h.col, ctx), false);
  for (let line = ctx.layout.listTop; line < 40; line += 1) {
    const [next] = act({...state, needsOpen: true, flipped: new Set()}, {type: 'hover', line, col: 5}, RICH);
    assert.deepEqual([next.hoverId, next.hoverLink], [null, null]);
  }
});

test('each button of the card acts on its item and the screen stays; [show] opens the details of that task on this screen', () => {
  const [answer] = clickCard(ON, '[a answer]', RICH);
  assert.deepEqual([answer.popup?.kind, answer.screen], ['answer', 'epics']);
  assert.equal(clickCard(ON, '[s start]', RICH)[1]?.type, 'startItem');
  assert.equal(clickCard(ON, '[focus]', RICH)[1]?.type, 'focusAgent');
  assert.equal(clickCard(ON, '[dismiss]', RICH)[0].cardArmed?.act, 'dismiss');
  const files = ctxOf(ON, RICH).card.lines.flat().find((s) => s.intent?.type === 'card' && s.intent.act === 'files')?.text ?? '';
  assert.equal(clickCard(ON, files, RICH)[1]?.type, 'openFiles');
  const ready = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'landable')])]}, [lane('pick', 'landable', {prs: [PR], next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}})]);
  const card = cardText(ON, ready);
  assert.match(card, /pick · Apples · landable/);
  assert.deepEqual(clickCard(ON, '#7', ready)[1], {type: 'openUrl', url: PR.url});
  const stuck = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'needs')])]}, [lane('pick', 'needs', {attention: ['blocked'], question: 'Look at it', manual: true})]);
  const [shown, effect] = clickCard({...ON, filter: 'pick'}, '[show]', stuck);
  assert.equal(effect, null);
  assert.deepEqual([shown.screen, shown.mode, shown.tab, shown.filter, shown.inPlace?.key, at(shown, stuck)], ['epics', 'list', 'graph', 'pick', `${ROOT}#pick`, task('pick')]);
});

test('the card follows a selected task that has an item; on another row it keeps its own item', () => {
  const lanes = [...LANES, lane('trim-hedge', 'needs', {questions: [question(4)]})];
  const snap = snapOf({...GARDEN, none: [ref('sweep-yard', 'working'), ref('trim-hedge', 'needs')]}, lanes);
  assert.match(cardText(on(task('trim-hedge'), ON, snap), snap), /trim-hedge/);
  const [stepped] = act(on('done', ON, snap), {type: 'cardStep', delta: 1}, snap);
  const [moved] = act(stepped, {type: 'edge', to: 'first'}, snap);
  assert.match(cardText(moved, snap), /trim-hedge/, 'its own item');
});

// ---- an empty screen ----

const ROWS: readonly Intent[] = [{type: 'move', delta: 1}, {type: 'page', direction: 1}, {type: 'edge', to: 'first'}, {type: 'edge', to: 'last'}, {type: 'activate'}, {type: 'fold', open: null}, {type: 'fold', open: false},
  {type: 'foldGroup', section: null, open: false}, {type: 'foldGroup', section: null, open: true}, {type: 'close'}, {type: 'nextKind', kind: 'blocked', delta: 1}, {type: 'nextKind', kind: 'failed', delta: 1}, {type: 'nextKind', kind: 'done', delta: 1}];

test('an empty screen: the row keys do nothing, the card, the tabs, / and Esc work', () => {
  const cases: Record<string, [ViewSnapshot, string]> = {
    reading: [{...SNAP, epics: {data: null, error: ''}}, ''],
    failed: [{...SNAP, epics: {data: null, error: 'epic.sh: exit 1'}}, ''],
    'no group': [snapOf({initiatives: [initiative('green', 'A green garden')]}), ''],
    filter: [SNAP, 'zzz'],
  };
  for (const [what, [snap, filter]] of Object.entries(cases)) {
    const state: PanelState = {...ON, filter};
    assert.equal(itemsOf(state, snap).length, 0, what);
    for (const intent of ROWS) {
      const [next, effect] = act(state, intent, snap);
      assert.deepEqual([{...next, message: ''}, effect], [{...state, message: ''}, null], `${what}: ${intent.type}`);
    }
    const top = ctxOf(state, snap).layout.listTop;
    assert.deepEqual(act(state, {type: 'click', line: top, col: 2}, snap), [state, null], what);
    assert.equal(act(state, {type: 'filterStart'}, snap)[0].filterEditing, true);
    assert.equal(act(state, {type: 'screen', screen: 'toggle'}, snap)[0].screen, 'standup');
    assert.deepEqual(act(state, {type: 'refresh'}, snap)[1], {type: 'refresh'});
    if (filter) continue;
    assert.equal(act(state, {type: 'answer'}, snap)[0].popup?.kind, 'answer', what);
    assert.equal(clickCard(state, '[a answer]', snap)[0].popup?.kind, 'answer', what);
    assert.equal(act(state, {type: 'back'}, snap)[0].screen, 'control');
  }
});

test('when rows come back after an empty filter, the cursor is on the first row', () => {
  const start = act(on(task('paint-fence')), {type: 'filterStart'})[0];
  const [none] = run(start, [...'zzz'].map((text): Intent => ({type: 'text', text})));
  assert.equal(itemsOf(none).length, 0);
  const [back] = act(none, {type: 'back'});
  assert.equal(at(back), BEDS);
});

test('a selected task that goes away: the cursor is on its epic, then on the nearest row', () => {
  const state = on(task('paint-fence'));
  const without = (keep: readonly string[]): ViewSnapshot => snapOf({...GARDEN, epics: (GARDEN.epics ?? []).filter((e) => keep.includes(e['id'] as string)).map((e) => (e['id'] === 'fence' ? epic('fence', 'New fence', [ref('post-holes', 'working', {root: SHED, repo: 'shed'})]) : e))});
  assert.equal(at(state, without(['beds', 'fence'])), FENCE);
  const left = itemsOf(ON, without(['beds']));
  const was = state.epicsCursor?.at ?? -1;
  assert.ok(was > 0 && !left.some((i) => i.id === FENCE));
  assert.equal(at(state, without(['beds'])), left[Math.min(was, left.length - 1)]?.id, 'the row at the same place');
});

// ---- drawn by the App ----

const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 30));
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '');

test('the App: the tabs, the strip, the card and the list at 110 and 48 columns; keys act; r reads the epics again', async () => {
  for (const columns of [110, 48]) {
    let refreshed = 0;
    const source = Object.assign(new MockSource(SNAP), {refresh: () => { refreshed += 1; }});
    const app = render(<App source={source} effects={mockEffects} size={{columns, rows: 50}} initial={ON} mouse={false} />);
    await tick();
    const frame = plain(app.lastFrame());
    assert.match(frame, /control│▌epics│standup/);
    assert.match(frame, /NEEDS YOU {2}paint-fence/);
    assert.match(frame, /A GREEN GARDEN\n/);
    assert.match(frame, /›▾ Raised beds/);
    assert.match(frame, columns === 110 ? /EPIC +STATE +DONE +PRs/ : /██████░░ 4\/5\n/);
    assert.match(frame, /\[configure\]\n/);
    for (const l of frame.split('\n')) assert.ok(l.length <= columns, `${l.length}: ${l}`);
    app.stdin.write('j');
    await tick();
    assert.match(plain(app.lastFrame()), /› {3}● fill-beds/);
    app.stdin.write('r');
    await tick();
    assert.equal(refreshed, 1);
    app.unmount();
  }
});

test('the App with no epics data and epics as the saved screen: the epics screen', async () => {
  const {epics: _epics, ...plainSnap} = SNAP;
  const app = render(<App source={new MockSource(plainSnap)} effects={mockEffects} size={{columns: 110, rows: 50}} initial={ON} mouse={false} />);
  await tick();
  assert.match(plain(app.lastFrame()), /control│▌epics│standup/);
  assert.match(plain(app.lastFrame()), /\[set up epics\]/);
  app.unmount();
  assert.equal(read(GARDEN).data?.epics.length, 7);
  assert.equal(closedRefs(1, 'x').length, 1);
});

// ---- an open task and a closed one with the same name ----

const TWIN_CLOSED = lane('pick', 'closed', {closed: '2026-03-01T00:00:00Z'});
const TWINS = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'done')])]}, [lane('pick', 'done'), TWIN_CLOSED]);

test('a closed task with the same name: the epics screen shows and opens the open one', () => {
  const item = itemsOf(ON, TWINS).find((i) => i.id === task('pick'));
  assert.equal(item?.kind === 'task' ? item.lane?.section : '', 'done');
  const [asked] = act(on(task('pick'), ON, TWINS), {type: 'close'}, TWINS);
  assert.deepEqual(asked.popup, {kind: 'confirm', key: `${ROOT}#pick`, verb: 'close'});
});

test('Enter on a task and [show] open the open task, not the closed one with its name, in both orders', () => {
  const open = lane('pick', 'needs', {attention: ['blocked'], question: 'Look at it', manual: true});
  for (const lanes of [[open, TWIN_CLOSED], [TWIN_CLOSED, open]]) {
    const snap = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'needs')])]}, lanes);
    for (const [next] of [act(on(task('pick'), ON, snap), {type: 'activate'}, snap), clickCard(ON, '[show]', snap)]) {
      assert.equal(next.screen, 'epics');
      assert.equal(ctxOf(next, snap).detailLane?.section, 'needs');
    }
  }
});

test('a yes never acts on the other task of that name: "to closed" closes the open one, "clear" closes no open one', () => {
  const asked = act(on(task('pick'), ON, TWINS), {type: 'close'}, TWINS)[0];
  const [, effect] = act(asked, {type: 'submit'}, TWINS);
  assert.equal(effect?.type === 'closeLane' ? effect.lane.section : '', 'done');
  // the open one went away since the question: the closed one is not cleared
  const [gone, nothing] = act(asked, {type: 'submit'}, snapOf({epics: []}, [TWIN_CLOSED]));
  assert.deepEqual([nothing, gone.popup], [null, null]);
  assert.match(gone.message, /pick.*same name/);
  const open = snapOf({epics: []}, [TWIN_CLOSED, lane('pick', 'done')]);
  const [kept, none] = act({...INITIAL, popup: {kind: 'confirm', key: `${ROOT}#pick`, verb: 'clear'}}, {type: 'submit'}, open);
  assert.deepEqual([none, kept.popup], [null, null]);
});

test('the App: Enter on a task shows the detail of the open one, in both orders, also while a standup write runs', async () => {
  const station = (name: string): Lane['nodes'] => [{...(LANES[1]?.nodes[0] as Lane['nodes'][number]), node: name}];
  const open = lane('pick', 'working', {nodes: station('open-node')});
  const old = {...TWIN_CLOSED, nodes: station('old-node')};
  for (const lanes of [[open, old], [old, open]]) {
    for (const standupShared of [INITIAL.standupShared, new Map([[`${ROOT}#pick`, {shared: 2, at: Date.now()}]])]) {
      const snap = snapOf({epics: [epic('a', 'Apples', [ref('pick', 'working')])]}, lanes);
      const app = render(<App source={new MockSource(snap)} effects={mockEffects} size={{columns: 110, rows: 50}} initial={{...on(task('pick'), ON, snap), standupShared}} mouse={false} />);
      await tick();
      app.stdin.write('\r');
      await tick();
      const frame = plain(app.lastFrame());
      app.unmount();
      assert.match(frame, /▌epics/);
      assert.match(frame, /\(Esc: back\)/);
      assert.match(frame, /open-node/);
      assert.doesNotMatch(frame, /old-node/);
    }
  }
});
