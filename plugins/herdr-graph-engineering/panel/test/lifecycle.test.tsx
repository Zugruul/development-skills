// A lane's lifecycle (view.json lifecycle, references/lifecycle.md): the row shows "stage n/N" and how
// long the lane has waited for the user (a stage may take days); the lane's details show every stage,
// with when (a date once it is not today) and by whom, the next step as the user's buttons; a button asks
// first, then lifecycle.sh mark runs. Invented names only.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {lifecycleRowText, stamp, since, toLifecycle} from '../src/model/lifecycle.js';
import {lifecycleLines} from '../src/model/lifecycle-lines.js';
import {buildRows} from '../src/model/rows.js';
import {confirmLines} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';

const NOW = '2026-12-18T15:00:00Z';
const LIFE = {
  name: 'flow', file: '/home/u/.config/herdr-graph/lifecycles/flow.yaml', items: ['t-106'], index: 2, count: 4,
  since: '2026-12-15T15:00:00Z', stage: 'merged', status: 'Staged', lane: 'done',
  stages: [
    {id: 'started', on: 'lane-started', by: 'plugin', status: 'Doing', manual: false, lane: null, done: true, at: '2026-12-14T10:05:00Z', who: 'plugin'},
    {id: 'qa-ok', on: 'validated', by: 'me', status: 'Ready to merge', manual: false, lane: null, done: true, at: '2026-12-15T09:00:00Z', who: 'me'},
    {id: 'merged', on: 'pr-merged', by: 'plugin', status: 'Staged', manual: true, lane: 'done', done: true, at: '2026-12-15T15:00:00Z', who: 'plugin'},
    {id: 'live-ok', on: 'validated', by: 'me', status: 'Finished', manual: false, lane: 'closed', done: false, at: null, who: null},
  ],
  next: {id: 'live-ok', on: 'validated', by: 'me', status: 'Finished', manual: false}, problem: null, deploy_window: '21:00 UTC',
};
const LANE = {
  view_version: 1, lane: 'queue-upgrade', repo: '/r/app', root: '/r/app', pattern_name: 'solo', section: 'done', base_section: 'done',
  state: 'done', branch: 'feat/queue', idea: 'Upgrade the queue client', owner: 'graph', nodes: [], lifecycle: LIFE,
};
const WIDTH = 90;
const snapOf = (entries: readonly unknown[]): ViewSnapshot => ({lanes: parseView(JSON.stringify(entries)).lanes, needs: [], writtenAt: NOW, now: NOW});
const ctxFor = (state: PanelState, snap: ViewSnapshot): Context => ({
  rows: buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: WIDTH}),
  lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
  layout: {listTop: 0, listRows: 60, listWidth: WIDTH, detail: null},
});
const text = (lines: ReturnType<typeof lifecycleLines>): string => lines.map((l) => l.map((s) => s.text).join('')).join('\n');

test('the view: the lifecycle is parsed, every stage with when and by whom', () => {
  const lc = toLifecycle(LIFE);
  assert.ok(lc);
  assert.equal(lc.stages.length, 4);
  assert.equal(lc.next?.by, 'me');
  assert.equal(lc.deploy_window, '21:00 UTC');
  assert.equal(toLifecycle({}), null);
  assert.equal(snapOf([LANE]).lanes[0]?.lifecycle?.stage, 'merged');
});

test('a stage may take days: a date once not today, and the wait in days', () => {
  assert.match(stamp('2026-12-15T09:00:00Z', NOW), /^Dec 1[45] \d\d:\d\d$/);
  assert.match(stamp(NOW, NOW), /^\d\d:\d\d$/);
  assert.equal(since('2026-12-15T15:00:00Z', NOW), '3d');
  assert.equal(since('2026-12-18T11:00:00Z', NOW), '4h');
});

test('the row: stage n/N, its status and how long it waits for the user', () => {
  const lane = snapOf([LANE]).lanes[0];
  assert.ok(lane);
  assert.equal(lifecycleRowText(lane, NOW), '◆ stage 3/4 · Staged · waiting 3d');
  const rows = buildRows(snapOf([LANE]), {flipped: new Set([laneKey(lane)]), allClosed: false, filter: '', width: WIDTH});
  assert.match(rows.map((r) => ('text' in r ? r.text : '')).join('\n'), /◆ stage 3\/4 · Staged · waiting 3d/);
});

test('the details: every stage, the next one with the user\'s buttons, the file to open', () => {
  const lane = snapOf([LANE]).lanes[0];
  assert.ok(lane);
  const lines = lifecycleLines(lane, WIDTH, NOW);
  const t = text(lines);
  assert.match(t, /LIFECYCLE flow\.yaml · task t-106 · deploy window 21:00 UTC/);
  assert.match(t, /✓ started\s+Doing\s+Dec 14 \d\d:\d\d auto/);
  assert.match(t, /✓ qa-ok\s+Ready to merge\s+Dec 15 \d\d:\d\d you/);
  assert.match(t, /● merged\s+Staged/);
  assert.match(t, /○ live-ok\s+Finished\s+you: \[validated\] \[problem\] waiting 3d/);
  const segs = lines.flat();
  assert.equal(segs.find((s) => s.text === 'flow.yaml')?.open, LIFE.file);
  assert.equal(segs.find((s) => s.text === '[validated]')?.mark, 'validated');
  assert.equal(segs.find((s) => s.text === '[problem]')?.mark, 'problem');
});

test('a button asks first; yes runs lifecycle.sh mark', async () => {
  const snap = snapOf([LANE]);
  const lane = snap.lanes[0];
  assert.ok(lane);
  const s: PanelState = {...INITIAL, cursorId: ctxFor(INITIAL, snap).rows.find((r) => r.kind === 'lane')?.id ?? null};
  const [asked, none] = update(s, {type: 'lifecycleMark', event: 'validated'}, ctxFor(s, snap));
  assert.equal(none, null, 'nothing is marked at once');
  assert.ok(asked.popup?.kind === 'confirm' && asked.popup.verb === 'lifecycle' && asked.popup.event === 'validated');
  assert.match(confirmLines('lifecycle', 80, 0, asked.popup.kind === 'confirm' ? asked.popup.text ?? '' : '').join(' '), /Moves queue-upgrade to stage live-ok: sets "Finished" on t-106/);
  const [, mark] = update(asked, {type: 'submit'}, ctxFor(asked, snap));
  assert.deepEqual(mark, {type: 'lifecycleMark', lane, event: 'validated'});
  assert.deepEqual(await mockEffects.run({type: 'lifecycleMark', lane, event: 'validated'}), {ok: true, message: 'mock: lifecycle.sh mark --lane queue-upgrade --event validated'});
});
