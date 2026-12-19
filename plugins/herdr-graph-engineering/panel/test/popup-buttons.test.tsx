// PR 1: popups get buttons ([Enter yes] [Esc no], [Enter send] [Esc cancel]); a click outside
// closes help and alerts; the footer hints are clickable chips.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {footerChips, popupBox} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {splitWidth} from '../src/model/layout.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as INITIAL_FOLDED, update, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const COLS = 80;
const ROWS = 30;

function ctxFor(state: PanelState, snap: ViewSnapshot = FIXTURE) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns: COLS, paneRows: ROWS,
    listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
}

/** Pane line and column of a popup button's middle. */
function buttonAt(state: PanelState, label: string): {line: number; col: number} {
  const ctx = ctxFor(state);
  const box = popupBox(state, ctx, COLS);
  assert.ok(box, 'a popup box');
  let x = box.textLeft;
  for (const b of box.buttons) {
    if (b.text.includes(label)) return {line: box.buttonLine, col: x + 1};
    x += b.text.length + 1;
  }
  throw new Error(`no button ${label} in ${box.buttons.map((b) => b.text).join(' ')}`);
}

test('confirm popup: [Enter yes] closes the lane, [Esc no] closes the popup', () => {
  const s: PanelState = {...INITIAL, popup: {kind: 'confirm', key: laneKey(lane('old-a')), verb: 'clear'}};
  assert.deepEqual(popupBox(s, ctxFor(s), COLS)?.buttons.map((b) => b.text), ['[Enter yes]', '[Esc no]']);
  const yes = buttonAt(s, 'yes');
  const [after, effect] = update(s, {type: 'click', ...yes}, ctxFor(s));
  assert.equal(effect?.type, 'closeLane');
  assert.equal(after.popup, null);
  const [no, none] = update(s, {type: 'click', ...buttonAt(s, 'no')}, ctxFor(s));
  assert.equal(no.popup, null);
  assert.equal(none, null);
});

test('answer popup: [Enter send] sends the draft, [Esc cancel] closes', () => {
  const s: PanelState = {...INITIAL, popup: {kind: 'answer', key: laneKey(lane('checkout-retry')), ref: {kind: 'question', id: 1}, draft: 'retry', scroll: 0}};
  assert.deepEqual(popupBox(s, ctxFor(s), COLS)?.buttons.map((b) => b.text), ['[Enter send]', '[Esc cancel]']);
  const [, effect] = update(s, {type: 'click', ...buttonAt(s, 'send')}, ctxFor(s));
  assert.equal(effect?.type, 'sendAnswer');
  const [closed] = update(s, {type: 'click', ...buttonAt(s, 'cancel')}, ctxFor(s));
  assert.equal(closed.popup, null);
  const [outside, e2] = update(s, {type: 'click', line: ROWS - 6, col: COLS - 3}, ctxFor(s));
  assert.deepEqual([outside, e2], [s, null], 'a click outside the answer popup keeps the draft');
});

test('help and alerts: a click outside closes them, a click inside does nothing', () => {
  for (const kind of ['help', 'alerts'] as const) {
    const s: PanelState = {...INITIAL, popup: {kind, scroll: 0}};
    const box = popupBox(s, ctxFor(s), COLS);
    assert.ok(box);
    const [inside] = update(s, {type: 'click', line: box.top + 1, col: box.left + 3}, ctxFor(s));
    assert.equal(inside.popup?.kind, kind, `inside ${kind}`);
    const [outside] = update(s, {type: 'click', line: box.top + box.height + 1, col: 1}, ctxFor(s));
    assert.equal(outside.popup, null, `outside ${kind}`);
  }
});

test('footer: the hints are chips; a click on each acts', () => {
  const ctx = ctxFor(INITIAL);
  const chips = footerChips(INITIAL, ctx, FIXTURE, COLS - 2);
  assert.deepEqual(chips.map((c) => c.text), ['[? keys]', '[/ filter]', '[n next]', '[b]', '[e]', '[d]']);
  const act = (label: string) => {
    const c = chips.find((x) => x.text?.includes(label));
    assert.ok(c);
    return update(INITIAL, {type: 'click', line: c.line, col: c.from + 1}, ctx)[0];
  };
  assert.equal(act('keys').popup?.kind, 'help');
  assert.equal(act('filter').filterEditing, true);
  assert.ok(act('next').cursorId, 'n next moved the cursor to a lane that needs you');
});

test('mounted: the popup and footer draw the same buttons and chips', async () => {
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: COLS, rows: ROWS}} mouse={false} />);
  assert.match(strip(app.lastFrame()), /\[\? keys\] \[\/ filter\] \[n next\] \[b\] \[e\] \[d\]/);
  for (const k of ['n', 'a']) { app.stdin.write(k); await new Promise((r) => setTimeout(r, 5)); }
  assert.match(strip(app.lastFrame()), /\[Enter send\] \[Esc cancel\]/);
  app.unmount();
});

test('Esc closes every popup kind, the same as its own key (Esc on the answer draft closes it too)', () => {
  const k = laneKey(FIXTURE.lanes[0] as Lane);
  const popups: readonly NonNullable<PanelState['popup']>[] = [
    {kind: 'answer', key: k, ref: {kind: 'question', id: 1}, draft: 'typed', scroll: 0},
    {kind: 'answer', key: k, ref: {kind: 'question', id: 1}, draft: 'typed', scroll: 0, sending: true},
    {kind: 'pick', key: k, refs: [], cursor: 0},
    {kind: 'confirm', key: k, verb: 'close'},
    {kind: 'help', scroll: 0},
    {kind: 'alerts', scroll: 0},
    {kind: 'outline', cursor: 0, scroll: 0},
    {kind: 'stats', scroll: 0},
    {kind: 'why', key: k, scroll: 0},
    {kind: 'rounds', key: k, station: 0, scroll: 0},
  ];
  for (const popup of popups) {
    const state = {...INITIAL, popup};
    const [next] = update(state, {type: 'back'}, ctxFor(state));
    assert.equal(next.popup, null, `${popup.kind}${'sending' in popup && popup.sending ? ' (sending)' : ''}: Esc closes it`);
  }
});
