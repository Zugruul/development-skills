// The observability tab's costs sub-tab: the estimated cost and tokens per node run in order, the
// orchestrator's share and shared spend, the total, a run not read shown as unknown (never $0), a
// model without a price, and the total of every lane; view.json "costs" parsed by parse-view.ts.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {costsLines, tokens, usd} from '../src/model/costs.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {OBS_TABS, obsSegments} from '../src/model/observe.js';
import type {Lane} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';

const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const shown = (l: Lane, width = 80, peers: readonly Lane[] = FIXTURE.lanes): string => costsLines(l, width, peers).map(lineText).join('\n');

test('costs is the last sub-tab; at 40 columns the row fits', () => {
  assert.equal(OBS_TABS.at(-1), 'costs');
  const segs = obsSegments('costs', 40);
  assert.ok(segs.reduce((n, s) => n + s.text.length, 0) <= 40 && segs.find((s) => s.active)?.text === ' costs ', segs.map((s) => s.text).join('|'));
  const t = detailLines(lane('rate-limit'), 'observe', FIXTURE.now, 80, 0, {obsTab: 'costs'}).map(lineText).join('\n');
  assert.match(t, /^Cost$/m);
});

test('cost: the runs in order with arrows, a retry as its own run, an unknown run as ?, the totals marked as estimates', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /impl 1 \$3\.10 → tests \$0\.40 → impl 2 \$4\.25 → review \?/);
  assert.match(t, /agents +at least \$7\.75/, 'a run not read makes the total a floor');
  assert.match(t, /orchestrator +\$0\.62 \(14 messages name this lane\)/);
  assert.match(t, /total +at least \$8\.37/);
  assert.match(t, /shared +\$1\.80 not split: orchestrator messages/);
  assert.match(t, /\? review +opencode: OpenCode storage is not read/);
  assert.match(t, /Every \$ is an estimate/);
  assert.match(t, /prices of 2026-11-03/);
  assert.doesNotMatch(t, /review \$0\.00/, 'never $0 for a run not read');
});

test('tokens: the same chain, one line per run (input · output · cache read · cache write), the total', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /^Tokens$/m);
  assert.match(t, /impl 1 1\.2M → tests 150k → impl 2 1\.9M → review \?/);
  assert.match(t, /impl 2 +1\.9k · 57k · 1\.7M · 93k/);
  assert.match(t, /total +43k · 90k · 3\.9M · 157k/);
});

test('all lanes: the sum of the lanes with costs; a lane with none says how to collect', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /1 lane +at least \$8\.37 estimate/);
  const none = shown(lane('cache-headers'));
  assert.match(none, /No costs yet/);
  assert.match(none, /costs\.sh collect\s+--lane cache-headers/);
});

test('a model without a price: its tokens count, its cost shows as ? and names the model', () => {
  const base = lane('rate-limit');
  const c = base.costs!;
  const run = {...c.runs[0]!, kind: 'codex', cost: 0, unpriced: ['gpt-x']};
  const l: Lane = {...base, costs: {...c, runs: [run], total: {...c.total, unknown: false, unpriced: ['gpt-x']}}};
  const t = shown(l, 80, []);
  assert.match(t, /^  impl \?$/m);
  assert.match(t, /no price +gpt-x: tokens counted, cost not/);
  assert.match(t, /agents +at least/);
});

test('every line fits 40 columns', () => {
  for (const line of costsLines(lane('rate-limit'), 40, FIXTURE.lanes)) assert.ok(lineText(line).length <= 40, lineText(line));
});

test('parse-view: costs of schema 1 kept, a bad run cost null, another schema left out', () => {
  const raw = (costs: unknown) => JSON.stringify([{lane: 'a', section: 'working', nodes: [], costs}]);
  const ok = parseView(raw({schema: 1, at: 'x', runs: [{node: 'impl', n: 1, cost: 'bad', unknown: true, tokens: {input: 5}}], total: {cost: 2, unknown: true}}));
  const c = ok.lanes[0]?.costs;
  assert.ok(c);
  assert.equal(c.runs[0]?.cost, null);
  assert.equal(c.runs[0]?.tokens.input, 5);
  assert.equal(c.total.cost, 2);
  assert.equal(parseView(raw({schema: 2})).lanes[0]?.costs, undefined);
});

test('number forms', () => {
  assert.equal(usd(0.004), '$0.00');
  assert.equal(usd(13.329), '$13.33');
  assert.deepEqual([tokens(950), tokens(12_345), tokens(4_500_000), tokens(53_000_000)], ['950', '12k', '4.5M', '53M']);
});
