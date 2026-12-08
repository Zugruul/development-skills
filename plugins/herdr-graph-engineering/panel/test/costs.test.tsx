// The observability tab's costs sub-tab: the estimated cost and tokens per node run in order, the
// orchestrator's share and shared spend, option C bars (rounds, rest, loops, cut at the width), the total, a run not read shown as unknown (never $0), a
// model without a price, and the total of every lane; view.json "costs" parsed by parse-view.ts.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {tokens, usd} from '../src/model/costs.js';
import {costsLines} from '../src/model/costs-cells.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {OBS_TABS} from '../src/model/observe.js';
import {obsSegments} from '../src/model/observe-cells.js';
import type {Lane} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';

const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const shown = (l: Lane, width = 80, peers: readonly Lane[] = FIXTURE.lanes): string => costsLines(l, width, peers).map(lineText).join('\n');

test('costs is the last sub-tab; at 40 columns the row fits', () => {
  assert.equal(OBS_TABS.at(-1), 'costs');
  const segs = obsSegments('costs', 40);
  assert.ok(segs.reduce((n, s) => n + s.text.length, 0) <= 40 && segs.find((s) => s.active)?.text === ' costs ', segs.map((s) => s.text).join('|'));
  const t = detailLines(lane('rate-limit'), 'observe', FIXTURE.now, 80, 0, {obsTab: 'costs'}).map(lineText).join('\n');
  assert.match(t, /^COST \(estimate\)/m);
});

test('cost (option C): one line per run in order with its round, rest, the orchestrator with ▒, an unknown run as ?, the total in the header', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /^COST \(estimate\) +total at least \$8\.49$/m, 'a run not read makes the total a floor');
  const rows = t.split('\n').filter((x) => /^(impl|tests|review|rest|orchestrator) /.test(x)).slice(0, 6);
  assert.deepEqual(rows.map((x) => x.replace(/\s+[█▒]+$/, '').replace(/\s+/g, ' ')),
    ['impl r1 $3.10', 'tests r1 $0.40', 'impl r2 $4.25', 'review r1 ?', 'rest $0.12', 'orchestrator ~$0.62']);
  assert.match(t, /^orchestrator +~\$0\.62  ▒+$/m, 'the orchestrator bar has its own glyph');
  assert.match(t, /^review +r1 +\?$/m, 'an unknown run: ?, no bar');
  assert.match(t, /orchestrator +14 messages name this lane; shared \$1\.80 not split/);
  assert.match(t, /\? review r1 +opencode: OpenCode storage is not read/);
  assert.match(t, /Every \$ is an estimate/);
  assert.match(t, /prices of 2026-11-03/);
  assert.doesNotMatch(t, /review +r1 +\$0\.00/, 'never $0 for a run not read');
});

test('rounds: a retry or loop edge starts a new round per node (r1, r2); a run with no round shows none', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /^impl +r1 /m);
  assert.match(t, /^impl +r2 /m);
  assert.match(t, /^tests +r1 /m);
  const base = lane('rate-limit');
  const c = base.costs!;
  const l: Lane = {...base, costs: {...c, runs: [...c.runs, {...c.runs[0]!, node: 'stray', n: 0}]}};
  assert.match(shown(l, 80, []), /^stray {10,}\$3\.10/m, 'n 0 (usage with no run): no round');
});

test('bars: scaled to the widest line; the widest fills the room up to 40 cells', () => {
  const lines = shown(lane('rate-limit'), 120).split('\n');
  const bar = (re: RegExp): number => (lines.find((x) => re.test(x))?.match(/█+|▒+/)?.[0].length ?? -1);
  assert.equal(bar(/^impl +r2 +\$/), 40, 'the widest line: the whole room');
  assert.equal(bar(/^impl +r1 +\$/), Math.round((3.1 / 4.25) * 40));
  assert.equal(bar(/^tests +r1 +\$/), Math.round((0.4 / 4.25) * 40));
  assert.equal(bar(/^rest +\$/), 1, 'a small cost: at least 1 cell');
  assert.equal(bar(/^orchestrator +~/), Math.round((0.62 / 4.25) * 40));
});

test('cut at the width: every line fits and no row wraps (one line per run)', () => {
  for (const w of [24, 40, 80]) {
    const lines = costsLines(lane('rate-limit'), w, FIXTURE.lanes).map(lineText);
    for (const x of lines) assert.ok(x.length <= w, `${w}: ${x}`);
    assert.equal(lines.filter((x) => /^impl /.test(x)).length, 4, `${w}: impl r1, r2 in COST and TOKENS, each on one line`);
  }
  const narrow = costsLines(lane('rate-limit'), 24, FIXTURE.lanes).map(lineText).join('\n');
  assert.match(narrow, /^↻ impl ⇄ tests ×2 = \$7\.7$/m, 'the loop line is cut, not wrapped');
});

test('loops: one line per retry edge that fired, with its rounds, total and share; none for a loop that did not fire', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /^↻ impl ⇄ tests ×2 = \$7\.75 \(91%\)$/m);
  assert.match(t, /^↻ impl ⇄ tests ×2 = 3\.3M \(76%\)$/m);
  const base = lane('rate-limit');
  const c = base.costs!;
  const l: Lane = {...base, costs: {...c, loops: [{from: 'review', to: 'impl', fired: 0, nodes: ['impl', 'tests', 'review']}, {from: 'review', to: 'tests', fired: 2, nodes: ['tests', 'review']}]}};
  const t2 = shown(l, 80, []);
  assert.doesNotMatch(t2, /↻ impl ⇄ review/, 'a loop that ran once has no line');
  assert.match(t2, /^↻ tests ⇄ review ×3 = \$0\.40\+\? \(5%\)$/m, 'an unknown run in the loop: +?');
});

test('rest: the line after the runs when the lane is DONE, even at $0.00; none while the lane runs with no rest usage', () => {
  const base = lane('rate-limit');
  const c = base.costs!;
  const zero = {tokens: {input: 0, output: 0, cache_read: 0, cache_write: 0}, cost: 0, unpriced: [], messages: 0};
  assert.match(shown({...base, costs: {...c, until: '2026-11-30T21:45:00Z', rest: zero}}, 80, []), /^rest +\$0\.00$/m);
  assert.doesNotMatch(shown({...base, costs: {...c, rest: zero}}, 80, []), /^rest /m);
});

test('tokens: the same lines in tokens, the loop line, then input · output · cache read · cache write per run', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /^TOKENS +total at least 4\.3M$/m);
  assert.match(t, /^impl +r2 +1\.9M  █+$/m);
  assert.match(t, /^review +r1 +\?$/m);
  assert.match(t, /impl r2 +1\.9k · 57k · 1\.7M · 93k/);
  assert.match(t, /total +43k · 92k · 4\.0M · 157k/);
});

test('all lanes: the sum of the lanes with costs; a lane with none says how to collect', () => {
  const t = shown(lane('rate-limit'));
  assert.match(t, /1 lane +at least \$8\.49 estimate/);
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
  assert.match(t, /^impl +r1 +\?$/m);
  assert.match(t, /no price +gpt-x: tokens counted, cost not/);
  assert.match(t, /total at least/);
  assert.match(t, /^↻ impl ⇄ tests ×2 = \?$/m, 'a loop of runs with no price: ?, never $0');
});

test('every line fits 40 columns', () => {
  for (const line of costsLines(lane('rate-limit'), 40, FIXTURE.lanes)) assert.ok(lineText(line).length <= 40, lineText(line));
});

test('parse-view: costs of schema 1 kept, a bad run cost null, another schema left out', () => {
  const raw = (costs: unknown) => JSON.stringify([{lane: 'a', section: 'working', nodes: [], costs}]);
  const ok = parseView(raw({schema: 1, at: 'x', runs: [{node: 'impl', n: 1, cost: 'bad', unknown: true, tokens: {input: 5}}], total: {cost: 2, unknown: true},
    rest: {cost: 0.5, messages: 2}, loops: [{from: 'review', to: 'plan', fired: 1, nodes: ['plan', 'review']}, 'bad']}));
  const c = ok.lanes[0]?.costs;
  assert.ok(c);
  assert.equal(c.rest.cost, 0.5);
  assert.deepEqual(c.loops, [{from: 'review', to: 'plan', fired: 1, nodes: ['plan', 'review']}]);
  const old = parseView(raw({schema: 1, runs: []})).lanes[0]?.costs;
  assert.deepEqual([old?.rest.cost, old?.loops], [0, []], 'an older cache: no rest, no loops');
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
