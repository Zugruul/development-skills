// Fix A: the gate as the engine writes it (scripts/gate.sh heartbeat + gate_facts):
// {ok, fail, elapsed, finished, exit, last, failed[], alive, quiet, busy}. No total, no section.
import assert from 'node:assert/strict';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {chainText, laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {lineText} from '../src/model/lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');

const RUNNING = {lane: 'g', node: 'tests', ok: 12, fail: 1, elapsed: 185, finished: false, exit: null,
  last: 'test api ... ok', failed: ['api::retry'], alive: true, quiet: 4};
const FINISHED = {ok: 340, fail: 0, elapsed: 372, finished: true, exit: 0, last: '', failed: [], alive: false, quiet: 0};

function viewWith(gate: unknown): string {
  return JSON.stringify([{
    view_version: 1, lane: 'gate-lane', repo: '/r', root: '/r', section: 'working', pattern_name: 'pair',
    nodes: [
      {node: 'impl', status: 'done', result: 'pass', started_at: '2026-11-30T21:00:00Z', ended_at: '2026-11-30T21:40:00Z'},
      {node: 'tests', status: 'running', started_at: '2026-11-30T21:47:00Z', needs: ['impl'], gate},
    ],
  }]);
}

test('parse-view turns the engine gate into a GateView', () => {
  const [lane] = parseView(viewWith(RUNNING)).lanes;
  const g = lane?.nodes[1]?.gate;
  assert.deepEqual(g, {ok: 12, fail: 1, elapsedS: 185, finished: false, exit: null, last: 'test api ... ok', failedNames: ['api::retry'], busy: false});
  const [bad] = parseView(viewWith({ok: 'x', fail: null, failed: 'no'})).lanes;
  assert.deepEqual(bad?.nodes[1]?.gate, {ok: 0, fail: 0, elapsedS: null, finished: false, exit: null, last: '', failedNames: [], busy: false});
  const [none] = parseView(viewWith('not a gate')).lanes;
  assert.equal(none?.nodes[1]?.gate, null);
  const many = parseView(viewWith({...RUNNING, failed: Array.from({length: 30}, (_, i) => `t${i}${'x'.repeat(200)}`)})).lanes[0];
  const names = many?.nodes[1]?.gate?.failedNames ?? [];
  assert.equal(names.length, 20);
  assert.ok(names.every((n) => n.length <= 120));
});

test('chainText: a running gate shows its counts, never a total', () => {
  const lane = parseView(viewWith(RUNNING)).lanes[0];
  assert.ok(lane);
  assert.equal(chainText(lane, '2026-11-30T21:50:00Z'), 'impl ✓ 40m → tests ⟳ 3m 12✓ 1✗');
  const done = parseView(viewWith(FINISHED)).lanes[0];
  assert.ok(done);
  assert.match(chainText(done, '2026-11-30T21:50:00Z'), /tests ⟳ 3m 340✓$/);
  const failed = parseView(viewWith({...FINISHED, ok: 338, fail: 2, exit: 1})).lanes[0];
  assert.ok(failed);
  assert.match(chainText(failed, '2026-11-30T21:50:00Z'), /338✓ 2✗ exit 1$/);
});

test('detail: one gate line with counts, time and the last line, then the failing names', () => {
  const lane = parseView(viewWith(RUNNING)).lanes[0];
  assert.ok(lane);
  const text = detailLines(lane, 'graph', '2026-11-30T21:50:00Z', 80).map(lineText).join('\n');
  assert.match(text, /12 ok · 1 fail · 3m 05s · last: test api \.\.\. ok/);
  assert.match(text, /api::retry/);
  assert.doesNotMatch(text, /undefined/);
  const many = parseView(viewWith({...RUNNING, fail: 8, failed: ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']})).lanes[0];
  assert.ok(many);
  assert.match(detailLines(many, 'graph', '2026-11-30T21:50:00Z', 80).map(lineText).join('\n'), /… 3 more/);
});

test('the frame shows no undefined for a lane with the engine gate', () => {
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: parseView(viewWith(RUNNING)).lanes};
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 130, rows: 30}} mouse={false} initial={{flipped: new Set(snap.lanes.map(laneKey))}} />);
  app.stdin.write('j');
  const frame = strip(app.lastFrame());
  assert.doesNotMatch(frame, /undefined/);
  assert.match(frame, /12✓ 1✗/);
  app.unmount();
});
