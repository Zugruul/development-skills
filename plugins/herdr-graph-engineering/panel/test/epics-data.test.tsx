// The data of the epics in the panel: the lane fields that the epics need (epic, created, priority)
// and the parser of `epic.sh show --json` (model/epics.ts). Every name here is invented.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {parseView} from '../src/source/parse-view.js';

const lane = (over: Record<string, unknown>): Record<string, unknown> => ({
  view_version: 1, lane: 'paint-fence', repo: 'garden', root: '/r/garden', section: 'working', nodes: [], prs: [], ...over,
});

test('a lane entry keeps its epic, its start time and its priority; an older view has none of them', () => {
  const [a, b, c] = parseView(JSON.stringify([
    lane({epic: 'green-garden', created: '2026-01-02T03:04:05Z', priority: 'emergency'}),
    lane({lane: 'old-view'}),
    lane({lane: 'nothing-set', epic: '', created: '', priority: ''}),
  ])).lanes;
  assert.deepEqual([a?.epic, a?.created, a?.priority], ['green-garden', '2026-01-02T03:04:05Z', 'emergency']);
  for (const l of [b, c]) for (const k of ['epic', 'created', 'priority']) assert.equal(k in (l ?? {}), false, `${l?.lane} ${k}`);
});
