// A lane row shows its current inner-graph step between pattern and repository:
// "<lane>  <pattern> · <step> · <repo>", omitting <step> cleanly when no node is active.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {currentStep, laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {shownLane} from '../src/model/pause.js';
import {buildRows, laneHeadLine, laneHeadMeta, laneHeadPrs} from '../src/model/rows.js';
import {lineText} from '../src/model/lines.js';
import type {GraphNode, Lane, PullRequest} from '../src/model/types.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {LaneHead} from '../src/ui/LaneHead.js';

const strip = (s: string): string => s.replace(/\x1b\]8;;[^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');

const BASE = FIXTURE.lanes.find((l) => l.lane === 'cache-headers') as Lane;
const node = (name: string, status: GraphNode['status']): GraphNode => ({
  ...(BASE.nodes[0] as GraphNode),
  node: name,
  status,
  result: status === 'done' ? 'pass' : '',
  live: status === 'running' ? 'working' : '',
});
const PR42: PullRequest = {
  number: 42,
  url: 'https://github.com/example/app/pull/42',
  state: 'OPEN',
  isDraft: true,
  reviewDecision: '',
  mergedAt: null,
  checks: null,
  merge_status: 'draft',
};

const make = (nodes: readonly GraphNode[], extra: Partial<Lane> = {}): Lane => ({
  ...BASE,
  lane: 'ga-asphodel-paradise',
  repo: '/work/io.fabcollections',
  root: '/work/io.fabcollections',
  pattern_name: 'solo',
  section: 'working',
  queue: null,
  prs: [],
  nodes,
  ...extra,
});

const frame = (lane: Lane, width = 100, changed = false): string =>
  strip(render(<LaneHead lane={lane} folded selected={false} width={width} changed={changed} />).lastFrame() ?? '');

test('currentStep picks the active inner-graph node and omits when none is active', () => {
  assert.equal(currentStep(make([node('impl', 'running'), node('tests', 'waiting')])), 'impl');
  assert.equal(currentStep(make([node('impl', 'done'), node('tests', 'running'), node('review', 'waiting')])), 'tests');
  assert.equal(currentStep(make([node('impl', 'done'), node('tests', 'done'), node('review', 'starting')])), 'review');
  assert.equal(currentStep(make([node('impl', 'running'), node('plan', 'blocked')])), 'plan', 'blocked takes precedence');
  assert.equal(currentStep(shownLane(make([node('impl', 'running')], {section: 'paused', paused: {by: 'user', text: 'hold', at: FIXTURE.now}}))), 'impl', 'paused lane keeps its interrupted step');
  assert.equal(currentStep(make([node('impl', 'waiting'), node('tests', 'waiting')], {section: 'queued'})), '', 'queued with no running node');
  assert.equal(currentStep(make([], {section: 'queued'})), '', 'no nodes');
  assert.equal(currentStep(make([node('impl', 'done'), node('tests', 'skipped')])), '', 'all nodes done/skipped');
  assert.equal(currentStep(make([node('impl', 'done'), node('tests', 'failed')])), '', 'failed node uses failingTag, not step');
  assert.equal(currentStep(make([node('impl', 'running')], {section: 'done'})), '', 'done section omits step');
  assert.equal(currentStep(make([node('impl', 'running')], {section: 'closed'})), '', 'closed section omits step');
  const mon = make([node('monitor', 'running')], {
    pattern_name: 'monitor',
    monitor: {targets: 'ci', last_check: null, findings_open: 0, stopped: false, until: {text: 'forever', ends_at: null, left_s: null}},
  });
  assert.equal(currentStep(mon), '', 'monitor lane omits step');
});

test('LaneHead renders "<pattern> · <step> · <repo>" for impl and tests, and omits empty step cleanly', () => {
  const onImpl = make([node('impl', 'running'), node('tests', 'waiting')]);
  assert.equal(laneHeadMeta(onImpl), 'solo · impl · io.fabcollections');
  assert.ok(frame(onImpl, 100, true).includes('▸ • ga-asphodel-paradise  solo · impl · io.fabcollections'), frame(onImpl, 100, true));

  const onTests = make([node('impl', 'done'), node('tests', 'running'), node('review', 'waiting')]);
  assert.equal(laneHeadMeta(onTests), 'solo · tests · io.fabcollections');
  assert.ok(frame(onTests, 100, true).includes('▸ • ga-asphodel-paradise  solo · tests · io.fabcollections'), frame(onTests, 100, true));

  const queued = make([node('impl', 'waiting'), node('tests', 'waiting')], {section: 'queued'});
  assert.equal(laneHeadMeta(queued), 'solo · io.fabcollections');
  const qOut = frame(queued, 100);
  assert.ok(qOut.includes('▸ ga-asphodel-paradise  solo · io.fabcollections'), qOut);
  assert.ok(!qOut.includes('·  ·'), `no double separator: ${qOut}`);

  const allDone = make([node('impl', 'done'), node('tests', 'skipped')], {section: 'landable'});
  assert.equal(laneHeadMeta(allDone), 'solo · io.fabcollections');
  assert.ok(!frame(allDone, 100).includes('·  ·'));
});

test('trailing PR link and click hit-testing align after "<pattern> · <step> · <repo>"', () => {
  const width = 100;
  const lane = make([node('impl', 'done'), node('tests', 'running')], {prs: [PR42]});
  const out = frame(lane, width);
  assert.ok(out.includes('solo · tests · io.fabcollections #42'), out);

  const {prs} = laneHeadPrs(lane, width, false, undefined);
  assert.equal(prs.length, 1);
  const p = prs[0]!;
  assert.equal(lineText(laneHeadLine(lane, {folded: true, width})).slice(p.from, p.to), '#42');

  const rows = buildRows({...FIXTURE, lanes: [lane]}, {width, flipped: new Set(), allClosed: false, filter: ''});
  const line = rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === lane.lane);
  const ctx: Context = {rows, lanes: new Map([[laneKey(lane), lane]]), listHeight: rows.length,
    detail: NO_EXTENT, popup: NO_EXTENT, layout: {listTop: 0, listRows: rows.length, listWidth: width, detail: null}};
  const state: PanelState = {...INITIAL, cursorId: null};
  assert.deepEqual(update(state, {type: 'click', line, col: p.from}, ctx)[1], {type: 'openUrl', url: PR42.url});
  assert.deepEqual(update(state, {type: 'click', line, col: p.to - 1}, ctx)[1], {type: 'openUrl', url: PR42.url});
  assert.equal(update(state, {type: 'click', line, col: p.from - 2}, ctx)[1], null);
});

test('narrow widths truncate on one line without cutting PR numbers or right-side badges', () => {
  const lane = make([node('impl', 'done'), node('tests', 'running')], {
    prs: [PR42],
    queue: {place: 2, of: 3},
  });
  for (const width of [30, 45, 65, 90]) {
    const out = frame(lane, width);
    assert.equal(out.split('\n').length, 1, `width ${width}: single line`);
    assert.ok(out.includes('queue 2/3'), `width ${width}: badge preserved in ${out}`);
    const {prs} = laneHeadPrs(lane, width, false, undefined);
    const shown = [...out.matchAll(/#(\d+)/g)].map((m) => `#${m[1]}`);
    assert.deepEqual(shown, prs.map((p) => p.text), `width ${width}: no half-cut PR in ${out}`);
  }
});
