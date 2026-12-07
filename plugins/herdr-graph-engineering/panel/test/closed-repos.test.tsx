// The CLOSED header with no lane at all: view-repos.json (engine.sh write_view) carries each
// repository's closed-keep and the live orchestrators apart from the lanes, so a repository with a
// keep number and no lane file still shows "keep N" and [configure], and the request has a target.
import assert from 'node:assert/strict';
import {mkdtempSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {buildRows, closedAvailable, closedButtonParts, closedHeaderParts, type Row} from '../src/model/rows.js';
import {keepSeen} from '../src/model/closed-message.js';
import {closedTargets} from '../src/model/closed-target.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {Lane, Orchestrator, RepoFacts, ViewSnapshot} from '../src/model/types.js';
import {FileSource} from '../src/source/file-source.js';
import {parseRepos} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/update.js';

const ORCH: readonly Orchestrator[] = [
  {name: 'graph', session: 'graph', status: 'idle', pane: 'w1:p1', tab: 'w1:t1'},
  {name: 'graph-2', session: 'two', status: 'idle', pane: 'w2:p1', tab: 'w2:t1'},
];
const REPOS: RepoFacts = {orchestrators: ORCH, keeps: [{root: '/r/e', value: '25', from: 'repository'}]};
const snapOf = (lanes: readonly Lane[], repos?: RepoFacts): ViewSnapshot => ({...FIXTURE, needs: [], lanes, ...(repos ? {repos} : {})});
type Header = Extract<Row, {kind: 'header'}>;
const closedHeader = (rows: readonly Row[]): Header | undefined => rows.find((r): r is Header => r.kind === 'header' && r.section === 'closed');
function ctxFor(snap: ViewSnapshot, width = 90): Context {
  const rows = buildRows(snap, {flipped: INITIAL.flipped, allClosed: INITIAL.allClosed, filter: INITIAL.filter, width});
  return {rows, lanes: new Map(), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: width, detail: null}, now: '2026-12-04T18:30:12Z', panelTab: '', ...(snap.repos ? {repos: snap.repos} : {})};
}

test('parseRepos: orchestrators and keeps; a bad entry is dropped; not an object is null', () => {
  const r = parseRepos(JSON.stringify({view_version: 1, orchestrators: [...ORCH, {name: ''}, 3],
    repos: [{root: '/r/e', closed_keep: {value: '25', from: 'repository'}}, {root: '/r/f'}, {closed_keep: {value: '3'}}]}));
  assert.deepEqual(r, {orchestrators: ORCH, keeps: [{root: '/r/e', value: '25', from: 'repository'}, {root: '/r/f', value: 'all', from: 'default'}]});
  assert.equal(parseRepos('[]'), null);
  assert.equal(parseRepos('nope'), null);
});

test('FileSource: view-repos.json beside an empty view.json reaches the snapshot', () => {
  const dir = mkdtempSync(join(tmpdir(), 'closed-repos-'));
  writeFileSync(join(dir, 'view-repos.json'), JSON.stringify({view_version: 1, orchestrators: ORCH, repos: [{root: '/r/e', closed_keep: {value: '25', from: 'repository'}}]}));
  writeFileSync(join(dir, 'view.json'), '[]');
  const source = new FileSource([dir], {debounceMs: 10, pollMs: 60_000, watch: false});
  assert.deepEqual(source.current().lanes, []);
  assert.deepEqual(source.current().repos, REPOS);
});

test('no lane at all: keep 25 and [configure] from view-repos.json; [configure] sends to a live orchestrator', () => {
  const snap = snapOf([], REPOS);
  assert.equal(keepSeen([], REPOS).hint, '25');
  assert.equal(closedAvailable([], 'configure', REPOS), true);
  assert.equal(closedAvailable([], 'all', REPOS), false);
  assert.deepEqual(closedTargets([], '', REPOS), ['graph', 'graph-2']);
  assert.deepEqual(closedTargets([], 'w2:t1', REPOS), ['graph-2', 'graph']);
  const ctx = ctxFor(snap);
  const h = closedHeader(ctx.rows) as Header;
  assert.ok(h, 'a CLOSED header with no lane');
  const p = closedHeaderParts(h, 90);
  assert.equal([p.left, ...p.right.map((b) => b.text)].join('|'), 'CLOSED (0) · keep 25');
  const bar = ctx.rows.find((r) => r.kind === 'closedbar');
  assert.equal(bar?.kind === 'closedbar' && closedButtonParts(bar.remove, 90, 0).map((b) => b.text).join('|'), '[configure]', '[configure] at the bottom right');
  const [armed] = update(INITIAL, {type: 'closedButton', button: 'configure'}, ctx);
  const [, eff] = update(armed as PanelState, {type: 'closedButton', button: 'configure'}, ctx);
  const e = eff as Extract<Effect, {type: 'closedRequest'}>;
  assert.equal(e?.type, 'closedRequest');
  assert.deepEqual(e.targets, ['graph', 'graph-2']);
  assert.match(e.message, /closed-keep seen: smallest 25, largest 25/);
  assert.equal(e.what, 'set the CLOSED limit (keep 25 now)');
});

test('a repository in view-repos.json wins over the copy on its lanes; a lane of another repository still counts', () => {
  const lane = {...(FIXTURE.lanes.find((l) => l.section === 'working') as Lane), root: '/r/e', closed_keep: {value: '90', from: 'repository'}};
  const other = {...lane, lane: 'o', root: '/r/o', closed_keep: {value: '10', from: 'repository'}};
  const k = keepSeen([lane, other], REPOS);
  assert.deepEqual(k, {smallest: '10', largest: '25', hint: '10'});
  assert.deepEqual(keepSeen([lane]), {smallest: '90', largest: '90', hint: '90'}, 'no repository facts: the lanes, as before');
});
