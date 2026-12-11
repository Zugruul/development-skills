// update.ts, keys.ts and mouse.ts: intents in, state and effects out.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {keysToIntents, keyToIntent} from '../src/input/keys.js';
import {mouseIntents} from '../src/input/mouse.js';
import {createStore} from '../src/state/store.js';
import {panelLayout} from '../src/model/layout.js';
import {INITIAL, listScroll, NO_EXTENT, scrolled, selectedLane, update, type Context, type PanelState} from '../src/state/hit.js';

const ctxForHeight = (state: PanelState, height: number): Context => ctxFor(state, height);

function ctxFor(state: PanelState, height = 20): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 60});
  return {rows, lanes: new Map<string, Lane>(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(62, height, state.mode)};
}

function run(state: PanelState, ...intents: Parameters<typeof update>[1][]): PanelState {
  return intents.reduce((s, i) => update(s, i, ctxFor(s))[0], state);
}

const NO_KEY = {} as Key;

test('n jumps to the next lane that needs the user, and wraps', () => {
  const a = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1});
  assert.equal(selectedLane(a, ctxFor(a))?.lane, 'checkout-retry');
  const b = run(a, {type: 'nextKind', kind: 'needs', delta: 1});
  assert.equal(selectedLane(b, ctxFor(b))?.lane, 'flaky-login-test');
  const c = run(b, {type: 'nextKind', kind: 'needs', delta: 1});
  assert.equal(selectedLane(c, ctxFor(c))?.lane, 'checkout-retry', 'after the last one it starts again');
});

test('Enter on a lane opens its detail; Esc goes back with the same cursor', () => {
  const a = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'activate'});
  assert.equal(a.mode, 'detail');
  const b = run(a, {type: 'back'});
  assert.equal(b.mode, 'list');
  assert.equal(b.cursorId, a.cursorId);
});

test('answer: the popup takes text and sends it as an effect', () => {
  let s = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'answer'}, {type: 'text', text: 'retry'});
  assert.equal(s.popup?.kind, 'answer');
  const [next, effect] = update(s, {type: 'submit'}, ctxFor(s));
  s = next;
  assert.equal(s.popup?.kind === 'answer' && s.popup.sending, true, 'the popup stays, locked, until the send exits');
  assert.deepEqual(effect && effect.type === 'sendAnswer' ? [effect.lane.lane, effect.text] : null, ['checkout-retry', 'retry']);
});

test('x on an open lane only explains; on a closed lane it asks first', () => {
  const open = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'close'});
  assert.equal(open.popup, null);
  assert.match(open.message, /^x moves a DONE lane to CLOSED$/);
  const closed = run(INITIAL, {type: 'edge', to: 'last'}, {type: 'move', delta: -1}, {type: 'close'});
  assert.equal(closed.popup?.kind, 'confirm');
});

test('fold keeps the cursor on the lane head when its child row goes away', () => {
  const a = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'move', delta: 1});
  assert.notEqual(a.cursorId, run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}).cursorId, 'the cursor moved to a child row');
  const b = run(a, {type: 'fold', open: false});
  assert.equal(b.cursorId, 'L/work/example-app#checkout-retry', 'the cursor is on the lane head');
});

test('the wheel scrolls three lines a notch and stops at the last row', () => {
  const s = run(INITIAL, {type: 'wheel', lines: 2});
  assert.equal(s.scroll, 6);
  const far = run(INITIAL, {type: 'wheel', lines: 1000});
  const ctx = ctxFor(far);
  assert.equal(far.scroll, ctx.rows.length - ctx.listHeight);
});

test('keys: letters act in the list, but are text in a field', () => {
  assert.deepEqual(keyToIntent('n', NO_KEY, 'list'), {type: 'nextKind', kind: 'needs', delta: 1});
  assert.deepEqual(keyToIntent('n', NO_KEY, 'text'), {type: 'text', text: 'n'});
  assert.equal(keyToIntent('[<64;10;5M', NO_KEY, 'list'), null, 'a mouse report is not a key');
});

test('keys: Enter acts on a row in the list, and confirms in a popup or a field', () => {
  const enter = {return: true} as Key;
  assert.deepEqual(keyToIntent('\r', enter, 'list'), {type: 'activate'});
  assert.deepEqual(keyToIntent('\r', enter, 'popup'), {type: 'submit'}, 'the confirm popup says Enter confirms');
  assert.deepEqual(keyToIntent('\r', enter, 'text'), {type: 'submit'});
});

test('mouse: a burst of notches is one wheel intent; a press is a click on its line', () => {
  const burst = '\x1b[<65;3;4M'.repeat(5) + '\x1b[<0;3;7M\x1b[<0;3;7m';
  assert.deepEqual(mouseIntents(burst, 1), [{type: 'wheel', lines: 5}, {type: 'click', line: 6, col: 1}]);
});

test('store: two intents before any render both apply, and the effect runs', async () => {
  const ran: string[] = [];
  const effects = {run: async (e: {type: string}) => { ran.push(e.type); return {ok: true, message: `did ${e.type}`}; }};
  const store = createStore(INITIAL, (st) => ctxFor(st), effects);
  store.dispatch({type: 'nextKind', kind: 'needs', delta: 1});
  store.dispatch({type: 'openPr'});
  await store.settled();
  assert.deepEqual(ran, ['openUrl'], 'the second intent saw the first one\'s cursor');
  assert.equal(store.getState().message, 'did openUrl', 'the effect result reached the state');
});

test('store: a failed effect reports its error in the message', async () => {
  const store = createStore(INITIAL, (st) => ctxFor(st), {run: async () => { throw new Error('no herdr'); }});
  store.dispatch({type: 'nextKind', kind: 'needs', delta: 1});
  store.dispatch({type: 'goTo'});
  await store.settled();
  assert.equal(store.getState().message, 'failed: no herdr');
});

test('keys: a burst "jjj" in one chunk is three moves in the list, and text in a field', () => {
  assert.deepEqual(keysToIntents('jjj', NO_KEY, 'list'), [1, 1, 1].map((delta) => ({type: 'move', delta})));
  assert.deepEqual(keysToIntents('jjj', NO_KEY, 'text'), [{type: 'text', text: 'jjj'}], 'a paste stays one text');
});

test('scrolled: lines, pages, wheel and edges stay inside the window (the indicator takes a row)', () => {
  const ext = {total: 30, rows: 10}; // 9 content rows + indicator: the last first line is 21
  assert.equal(scrolled(0, {type: 'move', delta: 1}, ext), 1);
  assert.equal(scrolled(0, {type: 'page', direction: 1}, ext), 8);
  assert.equal(scrolled(0, {type: 'wheel', lines: 2}, ext), 6);
  assert.equal(scrolled(5, {type: 'edge', to: 'last'}, ext), 21);
  assert.equal(scrolled(5, {type: 'move', delta: -9}, ext), 0);
  assert.equal(scrolled(0, {type: 'move', delta: 1}, {total: 5, rows: 10}), 0, 'content that fits does not scroll');
  assert.equal(scrolled(0, {type: 'answer'}, ext), null, 'other intents do not scroll');
});

test('detail in a narrow pane: a click on a tab name switches the tab; on a list row it shows that lane', () => {
  // a pane 40 rows high: the list keeps 12 rows above the detail
  const ctxFor = (s: PanelState): Context => ctxForHeight(s, 40);
  const run = (s: PanelState, ...intents: Parameters<typeof update>[1][]): PanelState => intents.reduce((st, i) => update(st, i, ctxFor(st))[0], s);
  // checkout-retry folded, so flaky-login-test is the next row of the short list
  const open = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'fold', open: false}, {type: 'activate'});
  const ctx = ctxFor(open);
  const d = ctx.layout.detail;
  assert.ok(d && ctx.layout.listRows > 0 && d.top > ctx.layout.listRows - 1, 'the list keeps rows above the detail');
  // the tab bar is the detail's second line: "‹ 1 graph●  rep  act  inf  obs  sta ›"
  const goals = run(open, {type: 'click', line: d.top + 1, col: d.left + 12});
  assert.equal(goals.mode, 'detail');
  assert.equal(goals.tab, 'report');
  // on the report tab: "‹ gra  2 report  act  inf  obs  sta ›"
  const info = run(goals, {type: 'click', line: d.top + 1, col: d.left + 23});
  assert.equal(info.tab, 'info');
  // a click on another lane's row in the list: the detail follows the cursor, on the same tab
  const ctxInfo = ctxFor(info);
  const flakyRow = ctxInfo.rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'flaky-login-test');
  const line = flakyRow - listScroll(info, ctxInfo);
  assert.ok(line >= 0 && line < ctxInfo.layout.listRows, 'flaky-login-test is a visible list row');
  const other = run(info, {type: 'click', line, col: 2});
  assert.equal(other.mode, 'detail');
  assert.equal(selectedLane(other, ctxFor(other))?.lane, 'flaky-login-test');
  assert.equal(other.tab, 'info');
  // a click in the detail body does nothing
  assert.deepEqual(run(info, {type: 'click', line: d.top + 4, col: 3}), info);
});

test('wide pane: a click on a tab name of the preview opens the detail on that tab', () => {
  const s = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1});
  const layout = panelLayout(130, 20, 'list');
  const d = layout.detail;
  assert.ok(d && d.left > layout.listWidth, 'the preview is right of the list');
  const ctx = {...ctxFor(s), layout};
  const [next] = update(s, {type: 'click', line: d.top + 1, col: d.left + 12}, ctx);
  assert.equal(next.mode, 'detail');
  assert.equal(next.tab, 'report');
});

test('keys: Enter and Tab in one burst with letters keep their meaning', () => {
  // a fast "n Enter" reaches Ink as one input "n\r": the Enter must still act
  assert.deepEqual(keysToIntents('n\r', NO_KEY, 'list'), [{type: 'nextKind', kind: 'needs', delta: 1}, {type: 'activate'}]);
  assert.deepEqual(keysToIntents('j\t', NO_KEY, 'list'), [{type: 'move', delta: 1}, {type: 'tab', delta: 1}]);
  assert.deepEqual(keysToIntents('y\r', NO_KEY, 'popup'), [{type: 'submit'}, {type: 'submit'}]);
});

test('wide pane, list mode: clicks in the preview body, on the divider and below the list never act on a list row', () => {
  const s = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1});
  const layout = panelLayout(130, 20, 'list');
  const d = layout.detail;
  assert.ok(d && d.left > layout.listWidth, 'the preview is right of the list');
  const ctx = {...ctxFor(s), layout};
  // a click in the preview body, on the line of a lane row, twice: same state, no effect
  const laneLine = ctx.rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === 'flaky-login-test') - listScroll(s, ctx);
  assert.ok(laneLine >= 0 && laneLine < layout.listRows, 'flaky-login-test is a visible list row');
  for (const col of [d.left, d.left + 5, d.left + d.width - 1]) {
    const [once, e1] = update(s, {type: 'click', line: laneLine, col}, ctx);
    const [twice, e2] = update(once, {type: 'click', line: laneLine, col}, ctx);
    assert.deepEqual([once, e1], [s, null], `a click at column ${col} of the preview changes nothing`);
    assert.deepEqual([twice, e2], [s, null], 'a second click there changes nothing either');
  }
  // the divider columns between the list and the preview
  for (let col = layout.listWidth; col < d.left; col += 1) {
    assert.deepEqual(update(s, {type: 'click', line: laneLine, col}, ctx), [s, null], `divider column ${col}`);
  }
  // the footer lines, below the list area
  for (const line of [layout.listRows, layout.listRows + 1, layout.listRows + 3]) {
    assert.deepEqual(update(s, {type: 'click', line, col: 2}, ctx), [s, null], `footer line ${line}`);
  }
});

test('keys: an unknown CSI sequence (the old ESC [99~ wake key) gives no intent in any mode', () => {
  for (const mode of ['list', 'popup', 'text'] as const) {
    for (const s of ['\x1b[99~', '[99~', '[1;5Z']) assert.deepEqual(keysToIntents(s, NO_KEY, mode), [], `${JSON.stringify(s)} in ${mode}`);
    assert.deepEqual(keysToIntents('j[99~', NO_KEY, mode), mode === 'text' ? [{type: 'text', text: 'j'}] : [{type: 'move', delta: 1}], `inside a burst in ${mode}`);
  }
  assert.deepEqual(keysToIntents('[', NO_KEY, 'list'), [{type: 'tab', delta: -1}], '[ alone still switches the tab');
  assert.deepEqual(keysToIntents('[', NO_KEY, 'text'), [{type: 'text', text: '['}], '[ alone is still text');
  assert.deepEqual(keysToIntents('[a', NO_KEY, 'text'), [{type: 'text', text: '[a'}], 'a [ and a letter typed fast stay text');
  // the keys the panel uses still work (Ink reports them as flags with no input)
  assert.deepEqual(keysToIntents('', {pageDown: true} as Key, 'list'), [{type: 'page', direction: 1}]);
  assert.deepEqual(keysToIntents('', {upArrow: true} as Key, 'text'), [{type: 'move', delta: -1}]);
});

test('answer popup: the stray key leaves the draft empty', () => {
  let s = run(INITIAL, {type: 'nextKind', kind: 'needs', delta: 1}, {type: 'answer'});
  for (const i of keysToIntents('[99~', NO_KEY, 'text')) s = run(s, i);
  assert.equal(s.popup?.kind === 'answer' ? s.popup.draft : null, '');
});
