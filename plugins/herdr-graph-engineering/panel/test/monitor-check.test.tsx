// A failed monitor check (view.json monitor.check_failed, model/monitor-check.ts): its line is part of
// the monitor row and folds with it; it is one card item, under NEXT or NEEDS YOU as the engine says,
// with [why] (the report's summary line, and the report to open) and [fix] (its one safe recovery, sent
// to an orchestrator once); the item is gone when the view has no failed check any more.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {moveButtons, moves} from '../src/model/next-move.js';
import {checkFixKey} from '../src/model/monitor-check.js';
import {buildRows} from '../src/model/rows.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {reasonOf} from '../src/model/reason.js';
import {INITIAL, openHanded, update, type Context, type PanelState} from '../src/state/update.js';

const NOW = '2026-12-04T00:20:00Z';
const SUMMARY = 'check 107: fail, load 9.5, 1 new findings; F3 load high';
const FAILED = {node: 'monitor', agent: 'claude-m', check: 'check-107', ref: '/r/app/.git/herdr-graph/reports/mon-report.md', at: '2026-12-04T00:15:00Z',
  summary: SUMMARY, fails: 2, finding: '', tier: 'next', fix: {kind: 'rerun', text: 'Re-run the check of monitor lane mon: monitor.sh report-now --monitor mon --repo /r/app'}};
const MON = {
  view_version: 1, lane: 'mon', repo: '/r/app', root: '/r/app', pattern_name: 'monitor', section: 'monitoring', base_section: 'monitoring', state: 'monitoring',
  owner: 'graph', nodes: [{node: 'monitor', status: 'running', progress: 'watching: api'}], recent: [], attention: [],
  monitor: {targets: 'api', last_check: '2026-12-04T00:12:00Z', findings_open: 0, stopped: false, until: {text: 'closed', ends_at: null, left_s: null}, check_failed: FAILED},
};
const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 90};

const snapOf = (lane: object): ViewSnapshot => ({lanes: parseView(JSON.stringify([lane])).lanes, needs: [], writtenAt: NOW, now: NOW,
  repos: {orchestrators: [{name: 'graph', tab: 't1'}]}} as unknown as ViewSnapshot);
const ctxOf = (snap: ViewSnapshot): Context => ({rows: buildRows(snap, OPT), lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), needs: [],
  moves: moves(snap, ''), now: NOW, panelTab: 't1', repos: snap.repos} as unknown as Context);
const inp = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};
const checkMove = (snap: ViewSnapshot) => moves(snap, '').find((m) => m.kind === 'monitor-check');

test('the failed check line folds and unfolds with its monitor row', () => {
  const snap = snapOf(MON);
  const key = laneKey(snap.lanes[0]!);
  const folded = buildRows(snap, OPT).map((r) => ('text' in r ? r.text : '')).join('\n');
  assert.ok(!folded.includes('check-107'), `folded: no loose line\n${folded}`);
  const open = buildRows(snap, {...OPT, flipped: new Set([key])}).map((r) => ('text' in r ? r.text : '')).join('\n');
  assert.ok(open.includes('check-107 failed (2 in a row): check 107: fail'), `unfolded: the line is part of the row\n${open}`);
});

test('placement: tier next is a NEXT item (tier 2), tier needs a NEEDS YOU item (tier 1)', () => {
  assert.equal(checkMove(snapOf(MON))?.tier, 2);
  assert.equal(checkMove(snapOf({...MON, monitor: {...MON.monitor, check_failed: {...FAILED, tier: 'needs', fails: 3}}}))?.tier, 1);
});

test('[why] shows the summary line and its new finding, and the report opens from the card', () => {
  const snap = snapOf(MON);
  const m = checkMove(snap)!;
  assert.deepEqual(moveButtons(m, inp).map((b) => b.act), ['why', 'fix', 'files', 'dismiss']);
  const [st, effect] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'why'}, ctxOf(snap));
  assert.equal(effect, null, '[why] only shows');
  const text = st.popup?.kind === 'note' ? st.popup.text : '';
  for (const part of [SUMMARY.split(';')[0]!, 'new finding: F3 load high', 'fails in a row: 2', FAILED.ref, 'NEXT']) assert.ok(text.includes(part), `${part}: ${text}`);
  assert.equal(st.popup?.kind === 'note' ? st.popup.title : '', 'monitor');
});

test('[fix] sends its one safe recovery to the orchestrator once; then it reads fix asked while the check stays failed', () => {
  for (const [fix, want] of [[FAILED.fix, 'monitor.sh report-now --monitor mon'], [{kind: 'route', text: 'Fix monitor finding F3 of lane mon'}, 'Fix monitor finding F3 of lane mon']] as const) {
    const snap = snapOf({...MON, monitor: {...MON.monitor, check_failed: {...FAILED, fix}}});
    const m = checkMove(snap)!;
    const [st, effect] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'fix'}, ctxOf(snap));
    assert.equal(effect?.type, 'alertFix');
    assert.deepEqual(effect?.type === 'alertFix' ? effect.targets : [], ['graph']);
    const msg = effect?.type === 'alertFix' ? effect.message : '';
    assert.ok(msg.includes(want), msg);
    const key = checkFixKey(snap.lanes[0]!, snap.lanes[0]!.monitor!.check_failed!);
    const handed = new Map([[key, 0]]);
    assert.deepEqual(moveButtons(m, {...inp, handed}).map((b) => b.text), ['[why]', '[fix asked]', '[open]', '[dismiss]'], 'fix asked keeps [dismiss]');
    assert.equal(update({...st, handed} as PanelState, {type: 'card', move: m.ref, act: 'fix'}, ctxOf(snap))[1], null, 'never sent twice');
    assert.equal(openHanded(handed, snap.lanes, 10 ** 13, false, [key]), handed, 'kept while the check stays failed');
  }
});

test('a later passing check clears the item: no move, no line', () => {
  const {check_failed: _gone, ...monitor} = MON.monitor;
  const snap = snapOf({...MON, monitor});
  assert.equal(checkMove(snap), undefined);
  const key = laneKey(snap.lanes[0]!);
  const open = buildRows(snap, {...OPT, flipped: new Set([key])}).map((r) => ('text' in r ? r.text : '')).join('\n');
  assert.ok(!open.includes('failed'), open);
});

test('[dismiss] hides the card through ui-asks.sh dismiss-card until another check id fails', () => {
  const snap = snapOf(MON);
  const m = checkMove(snap)!;
  const [armed, none] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'dismiss'}, ctxOf(snap));
  assert.equal(none, null, 'the first press arms [confirm?]');
  const [, effect] = update(armed, {type: 'card', move: m.ref, act: 'dismiss'}, ctxOf(snap));
  assert.equal(effect?.type, 'dismiss');
  const target = effect?.type === 'dismiss' ? effect.target : null;
  assert.equal(target?.kind, 'card', 'the same path as a lane card: ui-asks.sh dismiss-card');
  const id = target?.kind === 'card' ? target.id : '';
  assert.ok(id.includes('check-107'), id);
  assert.equal(checkMove(snapOf({...MON, dismissed_cards: [id]})), undefined, 'dismissed: hidden');
  assert.equal(checkMove(snapOf({...MON, dismissed_cards: [id], monitor: {...MON.monitor, check_failed: {...FAILED, at: '2026-12-04T00:18:00Z', fails: 3}}})), undefined, 'the same check again: still hidden');
  assert.equal(checkMove(snapOf({...MON, dismissed_cards: [id], monitor: {...MON.monitor, check_failed: {...FAILED, check: 'check-108'}}}))?.kind, 'monitor-check', 'a new check id: shown again');
});

test('the Reason names the failed check and the first words of its summary', () => {
  const text = reasonOf(checkMove(snapOf(MON))!).text;
  assert.ok(!text.includes('no cause is recorded'), text);
  assert.ok(text.includes('check-107'), text);
  assert.ok(text.includes('check 107: fail, load 9.5'), text);
});
