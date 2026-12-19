// PR 1: the detail's last row is an action bar with the buttons that apply to the lane;
// each button shows its effect's outcome (… ✓ ✗). z zooms the detail in a narrow pane.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows} from '../src/model/rows.js';
import {actionList, popupButtons} from '../src/model/targets.js';
import {actionButtons, targetAt} from '../src/model/targets-cells.js';
import type {Lane} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import type {Effects, Outcome} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const none = new Map();
const PR_OF = (name: string): string => `[o open PR #${lane(name).prs[0]?.number}]`;

function ctxFor(state: PanelState, columns: number, height = 30): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0, state.zoom)};
}

test('buttons that apply, and only those: answer with a question, focus with a live agent, PR with a PR, close when DONE or CLOSED, zoom when narrow', () => {
  assert.deepEqual(actionButtons(lane('checkout-retry'), true, none, none).map((b) => b.text), ['[a answer]', '[f focus]', PR_OF('checkout-retry'), '[z zoom]']);
  assert.deepEqual(actionButtons(lane('checkout-retry'), false, none, none).map((b) => b.text), ['[a answer]', '[f focus]', PR_OF('checkout-retry')]);
  assert.deepEqual(actionButtons(lane('sync-timeouts'), false, none, none).map((b) => b.text), ['[x move to closed]']);
  assert.deepEqual(actionButtons(lane('old-a'), false, none, none).map((b) => b.text), [PR_OF('old-a'), '[x move to closed]']);
  assert.deepEqual(actionButtons(lane('dark-mode-tokens'), false, none, none).map((b) => b.text), []);
});

test('the action list is data with no width, key and word on every button; the bar of the cells drops whole buttons from the right', () => {
  const pr = `[o open PR #${lane('checkout-retry').prs[0]?.number}]`;
  assert.deepEqual(actionList(lane('checkout-retry'), false, none, none).map((b) => b.text), ['[a answer]', '[f focus]', pr]);
  const at = (width: number): string[] => actionButtons(lane('checkout-retry'), false, none, none, width).map((b) => b.text);
  const full = `[a answer] [f focus] ${pr}`.length;
  assert.deepEqual(at(full), ['[a answer]', '[f focus]', pr], 'wide: every button');
  assert.deepEqual(at(full - 1), ['[a answer]', '[f focus]'], 'one column short: the last button drops whole');
  assert.deepEqual(at(11), ['[a answer]'], 'narrow: the first button keeps key and word');
  assert.deepEqual(at(9), [], 'narrower than the first button: no bare letter');
  for (let w = 0; w <= 60; w += 1) for (const t of at(w)) assert.match(t, /^\[\S+ \S/, `no bare-letter button at ${w}: ${t}`);
});

test('x reads as moving the lane to CLOSED, never as closing the detail; the rounds popup over it says Esc back', () => {
  const texts = actionButtons(lane('sync-timeouts'), false, none, none).map((b) => b.text);
  assert.ok(!texts.includes('[x close]'));
  assert.deepEqual(popupButtons({kind: 'rounds', key: laneKey(lane('sync-timeouts')), station: 0, scroll: 0}).map((b) => b.text), ['[Enter open lane history]', '[Esc back]']);
});

test('a button shows its effect: … while it runs, then ✓ or ✗', () => {
  const key = `focus:${laneKey(lane('checkout-retry'))}`;
  const texts = (pending: Map<string, string>, outcomes: Map<string, {ok: boolean; message: string}>): string[] =>
    actionButtons(lane('checkout-retry'), false, pending, outcomes).map((b) => b.text);
  assert.ok(texts(new Map([[key, 'focusAgent']]), none).includes('[f focus …]'));
  assert.ok(texts(none, new Map([[key, {ok: true, message: 'focused'}]])).includes('[f focus ✓]'));
  assert.ok(texts(none, new Map([[key, {ok: false, message: 'could not'}]])).includes('[f focus ✗]'));
});

test('a click on each button of the action bar (the detail\'s last row) gives its intent', () => {
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(lane('checkout-retry'))}`, mode: 'detail'};
  const ctx = ctxFor(s, 40);
  const d = ctx.layout.detail;
  assert.ok(d);
  const bar = d.top + d.height - 1;
  let x = d.left;
  const got: string[] = [];
  for (const b of actionButtons(lane('checkout-retry'), true, none, none, d.width)) {
    got.push(targetAt(s, {layout: ctx.layout, lane: lane('checkout-retry')}, bar, x + 1)?.intent.type ?? 'none');
    x += b.text.length + 1;
  }
  assert.deepEqual(got, ['answer', 'goTo', 'openPr'], 'at 40 columns [z zoom] drops whole; z still zooms');
  const [, effect] = update(s, {type: 'click', line: bar, col: d.left + '[a answer] '.length + 2}, ctx);
  assert.equal(effect?.type, 'focusAgent');
});

test('z in a narrow detail gives the whole list area to the detail; z or Esc gives the list back, the cursor stays', () => {
  assert.deepEqual(keyToIntent('z', {} as Key, 'list'), {type: 'zoom'});
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(lane('checkout-retry'))}`, mode: 'detail'};
  const [zoomed] = update(s, {type: 'zoom'}, ctxFor(s, 40));
  assert.equal(zoomed.zoom, true);
  const layout = ctxFor(zoomed, 40).layout;
  assert.equal(layout.listRows, 0);
  assert.equal(layout.detail?.height, 30);
  const [back] = update(zoomed, {type: 'back'}, ctxFor(zoomed, 40));
  assert.equal(back.zoom, false);
  assert.equal(back.mode, 'detail', 'Esc first gives the list back, the detail stays');
  assert.equal(back.cursorId, s.cursorId);
  const [again] = update(zoomed, {type: 'zoom'}, ctxFor(zoomed, 40));
  assert.equal(again.zoom, false);
  const [wide] = update(s, {type: 'zoom'}, ctxFor(s, 130));
  assert.equal(wide.zoom, false);
  assert.match(wide.message, /narrow pane/);
});

test('mounted: the action bar shows its buttons, and a slow focus shows … then ✓', async () => {
  let release: (o: Outcome) => void = () => undefined;
  const effects: Effects = {run: () => new Promise<Outcome>((r) => { release = r; })};
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(FIXTURE)} effects={effects} size={{columns: 40, rows: 30}} mouse={false} />);
  for (const k of ['n', '\r']) { app.stdin.write(k); await sleep(5); }
  assert.match(strip(app.lastFrame()), /\[a answer\] \[f focus\]/);
  assert.doesNotMatch(strip(app.lastFrame()), /\[[afoz]\]/, 'no bare-letter button in a narrow detail');
  app.stdin.write('f');
  await sleep(5);
  assert.match(strip(app.lastFrame()), /\[f focus …\]/);
  release({ok: true, message: 'focused claude-checkout-retry-impl'});
  await sleep(10);
  assert.match(strip(app.lastFrame()), /\[f focus ✓\]/);
  app.stdin.write('z');
  await sleep(5);
  assert.doesNotMatch(strip(app.lastFrame()), /▾ checkout-retry/, 'zoomed: the list rows are gone');
  app.unmount();
});
