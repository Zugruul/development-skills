// The lane card says which worker runs now (monitor item 9): an idle lane agent while
// the gate runs read as "stuck". One `now:` line names each running node and who works on it.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey, nowText} from '../src/model/derive.js';
import {buildRows} from '../src/model/rows.js';
import {parseView} from '../src/source/parse-view.js';

const ENTRY = {
  view_version: 1, lane: 'panel-ux', repo: '/r/app', root: '/r/app', pattern_name: 'solo', section: 'working',
  branch: 'feat/panel-ux', idea: 'x',
  nodes: [
    {node: 'impl', status: 'done', agent: 'claude-impl', live: 'idle'},
    {node: 'tests', status: 'running', gate: {ok: 12, fail: 0, elapsed: 60, finished: false, exit: null, alive: true}},
  ],
};

const lanesOf = (...entries: object[]) => parseView(JSON.stringify(entries)).lanes;
const textsOf = (entries: object[]): string => {
  const lanes = lanesOf(...entries);
  const rows = buildRows({lanes, needs: [], writtenAt: '2026-12-01T00:00:00Z', now: '2026-12-01T00:00:00Z'}, {flipped: new Set(lanes.map(laneKey)), allClosed: false, filter: '', width: 100});
  return rows.map((r) => ('text' in r ? r.text : '')).join('\n');
};

test('a running gate: the card says the gate works and no agent does', () => {
  const [l] = lanesOf(ENTRY);
  assert.equal(nowText(l!), 'now: tests (the gate runs; no agent works now)');
  assert.match(textsOf([ENTRY]), /now: tests \(the gate runs; no agent works now\)/);
});

test('an agent node names its agent and its state; a gone agent says so', () => {
  const working = {...ENTRY, nodes: [{node: 'impl', status: 'running', agent: 'claude-impl', live: 'working'}]};
  assert.equal(nowText(lanesOf(working)[0]!), 'now: impl (claude-impl working)');
  const idle = {...ENTRY, nodes: [{node: 'review', status: 'running', agent: 'codex-review', live: 'idle'}]};
  assert.equal(nowText(lanesOf(idle)[0]!), 'now: review (codex-review idle)');
  const gone = {...ENTRY, nodes: [{node: 'impl', status: 'running', agent: 'claude-impl', live: ''}]};
  assert.equal(nowText(lanesOf(gone)[0]!), 'now: impl (claude-impl not live)');
  const none = {...ENTRY, nodes: [{node: 'impl', status: 'running'}]};
  assert.equal(nowText(lanesOf(none)[0]!), 'now: impl (no agent recorded)');
  const two = {...ENTRY, nodes: [{node: 'a', status: 'running', agent: 'x', live: 'working'}, {node: 'b', status: 'running', agent: 'y', live: 'idle'}]};
  assert.equal(nowText(lanesOf(two)[0]!), 'now: a (x working); b (y idle)');
});

test('no running node, or a lane that is done: no now line', () => {
  const quiet = {...ENTRY, nodes: [{node: 'impl', status: 'waiting'}]};
  assert.equal(nowText(lanesOf(quiet)[0]!), '');
  assert.doesNotMatch(textsOf([quiet]), /now:/);
  assert.equal(nowText(lanesOf({...ENTRY, section: 'done'})[0]!), '');
  assert.equal(nowText(lanesOf({...ENTRY, section: 'closed'})[0]!), '');
});

test('a node whose agent has no brief yet: the card says it waits for its brief, not that it runs', () => {
  const starting = {...ENTRY, nodes: [{node: 'impl', status: 'starting', agent: 'claude-impl', live: 'idle', progress: 'waits for its brief'}, {node: 'tests', status: 'waiting'}]};
  assert.equal(nowText(lanesOf(starting)[0]!), 'now: impl (waits for its brief)');
  assert.match(textsOf([starting]), /now: impl \(waits for its brief\)/);
  const runs = {...ENTRY, nodes: [{node: 'impl', status: 'starting', progress: 'its start runs; waits for its brief', starting_at: '2026-12-01T00:00:00Z'}]};
  assert.equal(nowText(lanesOf(runs)[0]!, '2026-12-01T00:03:10Z'), 'now: impl (its start runs 3m; waits for its brief)');
  assert.match(textsOf([runs]), /now: impl \(its start runs <1m; waits for its brief\)/);
  const both = {...ENTRY, nodes: [{node: 'a', status: 'running', agent: 'x', live: 'working'}, {node: 'b', status: 'starting', progress: 'waits for its brief'}]};
  assert.equal(nowText(lanesOf(both)[0]!), 'now: a (x working); b (waits for its brief)');
  const old = {...ENTRY, nodes: [{node: 'impl', status: 'starting'}]};
  assert.equal(nowText(lanesOf(old)[0]!), 'now: impl (starts)', 'a view of an older engine has no such line');
});
