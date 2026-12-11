// The next-by-kind keys: n waiting (as before), b blocked, e failed, d done. Each lands on a lane head
// row, wraps, and says in the footer which one of how many it is.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {panelLayout} from '../src/model/layout.js';
import {footerChips} from '../src/model/targets-cells.js';
import {isBlocked, isDone, isFailed} from '../src/model/next-move.js';
import {INITIAL, NO_EXTENT, selectedLane, update, type Context, type PanelState} from '../src/state/hit.js';

function ctxFor(state: PanelState, snap: ViewSnapshot = FIXTURE): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 60});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 20, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(62, 20, state.mode)};
}

type Kind = 'needs' | 'blocked' | 'failed' | 'done';
const next = (kind: Kind, delta: 1 | -1 = 1) => ({type: 'nextKind', kind, delta} as const);

function run(snap: ViewSnapshot, state: PanelState, ...intents: Parameters<typeof update>[1][]): PanelState {
  return intents.reduce((s, i) => update(s, i, ctxFor(s, snap))[0], state);
}

const laneOf = (s: PanelState, snap: ViewSnapshot = FIXTURE): string | undefined => selectedLane(s, ctxFor(s, snap))?.lane;
const NO_KEY = {} as Key;

test('keys: n b e d give nextKind; D, F, J, U keep their own', () => {
  assert.deepEqual(keyToIntent('n', NO_KEY, 'list'), next('needs'));
  assert.deepEqual(keyToIntent('b', NO_KEY, 'list'), next('blocked'));
  assert.deepEqual(keyToIntent('e', NO_KEY, 'list'), next('failed'));
  assert.deepEqual(keyToIntent('d', NO_KEY, 'list'), next('done'));
  assert.deepEqual(keyToIntent('D', NO_KEY, 'list'), {type: 'dataPane'});
  for (const k of ['F', 'J', 'U']) assert.deepEqual(keyToIntent(k, NO_KEY, 'list'), {type: 'nodeFile', key: k});
});

test('n still goes to the next lane that needs you, and wraps', () => {
  const a = run(FIXTURE, INITIAL, next('needs'));
  assert.equal(laneOf(a), 'checkout-retry');
  assert.equal(laneOf(run(FIXTURE, a, next('needs'))), 'flaky-login-test');
  assert.equal(laneOf(run(FIXTURE, a, next('needs'), next('needs'))), 'checkout-retry');
});

test('b: a paused lane, or a lane outside NEEDS YOU with a blocked node', () => {
  const a = run(FIXTURE, INITIAL, next('blocked'));
  assert.equal(laneOf(a), 'dark-mode-tokens');
  assert.equal(a.cursorId, `L${laneKey(FIXTURE.lanes.find((l) => l.lane === 'dark-mode-tokens') as Lane)}`, 'on the head row');
  assert.equal(a.message, 'blocked 1 of 1 · dark-mode-tokens · paused');
  // the blocked node of a NEEDS YOU lane is that lane's ask: not "blocked"
  assert.equal(isBlocked(FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane), false);
});

test('e: a failed node, or a failed check of an open PR; never a merged or closed PR', () => {
  const a = run(FIXTURE, INITIAL, next('failed'));
  assert.equal(laneOf(a), 'rate-limit');
  assert.match(a.message, /^failed 1 of 1 · rate-limit · /);
  const base = FIXTURE.lanes.find((l) => l.lane === 'upload-limits') as Lane;
  const mergedFail: Lane = {...base, prs: [{...(base.prs[0] as Lane['prs'][number]), state: 'MERGED', checks: 'fail'}]};
  assert.equal(isFailed(mergedFail), false, 'a merged PR with a failed check is not failed');
  const closedFail: Lane = {...base, section: 'working', prs: [{...(base.prs[0] as Lane['prs'][number]), state: 'CLOSED', checks: [{name: 'ci', status: 'COMPLETED', conclusion: 'FAILURE'}] as never}]};
  assert.equal(isFailed(closedFail), false, 'a closed PR with a failed check run is not failed');
  const openFail: Lane = {...closedFail, prs: [{...(closedFail.prs[0] as Lane['prs'][number]), state: 'OPEN'}]};
  assert.equal(isFailed(openFail), true, 'an open PR with a failed check run is failed');
  const nodeFail: Lane = {...base, section: 'working', prs: [], nodes: [{...(FIXTURE.lanes[0] as Lane).nodes[0] as Lane['nodes'][number], status: 'failed'}]};
  assert.equal(isFailed(nodeFail), true, 'a failed node');
  assert.equal(isFailed({...nodeFail, section: 'closed'}), false, 'never a CLOSED lane');
});

test('d: landable, merged and done lanes, in list order, wrapping', () => {
  const a = run(FIXTURE, INITIAL, next('done'));
  assert.equal(laneOf(a), 'i18n-dates');
  assert.equal(a.message, 'done 1 of 3 · i18n-dates · landable');
  const b = run(FIXTURE, a, next('done'));
  assert.equal(b.message, 'done 2 of 3 · upload-limits · merged');
  const c = run(FIXTURE, b, next('done'), next('done'));
  assert.equal(laneOf(c), 'i18n-dates', 'after the last it starts again');
  const back = run(FIXTURE, a, next('done', -1));
  assert.equal(laneOf(back), 'sync-timeouts', 'delta -1 wraps backwards');
  assert.equal(isDone(FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane), false);
});

test('no match: each key says so', () => {
  const quiet: ViewSnapshot = {...FIXTURE, needs: [], lanes: FIXTURE.lanes.filter((l) => l.section === 'planning')};
  assert.equal(run(quiet, INITIAL, next('needs')).message, 'nothing needs you');
  assert.equal(run(quiet, INITIAL, next('blocked')).message, 'nothing is blocked');
  assert.equal(run(quiet, INITIAL, next('failed')).message, 'nothing failed');
  assert.equal(run(quiet, INITIAL, next('done')).message, 'no lane is done');
});

test('b e d land on the head row of a folded lane too', () => {
  const done = FIXTURE.lanes.find((l) => l.lane === 'sync-timeouts') as Lane;
  const s = run(FIXTURE, INITIAL, next('done'), next('done'), next('done'));
  assert.equal(s.cursorId, `L${laneKey(done)}`, 'a DONE lane is folded by default; its head row is drawn');
});

test('chips: [n next] [b] [e] [d]; the new ones drop first when narrow', () => {
  const chips = footerChips(INITIAL, {alerts: [], alertsAll: []}, FIXTURE, 200);
  assert.deepEqual(chips.map((c) => c.text), ['[? keys]', '[/ filter]', '[n next]', '[b]', '[e]', '[d]']);
  assert.deepEqual(chips.map((c) => c.intent), [{type: 'help'}, {type: 'filterStart'}, next('needs'), next('blocked'), next('failed'), next('done')]);
  const wide = footerChips(INITIAL, {alerts: [], alertsAll: []}, FIXTURE, 200);
  const nTo = (wide.find((c) => c.text === '[n next]') as {to: number}).to;
  const narrow = footerChips(INITIAL, {alerts: [], alertsAll: []}, FIXTURE, nTo + 2);
  assert.deepEqual(narrow.map((c) => c.text), ['[? keys]', '[/ filter]', '[n next]']);
});
