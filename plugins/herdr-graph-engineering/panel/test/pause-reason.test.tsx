// A paused lane: its details start with the pause and its reason, and no view says that it runs.
// The lanes, agents and reasons are invented. UPDATE_GOLDENS=1 writes test/goldens/pause/ again.
import assert from 'node:assert/strict';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {detailLines, reportView} from '../src/model/detail-lines.js';
import {lineText} from '../src/model/lines.js';
import {epicsScreen} from '../src/model/epics.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {whyLines} from '../src/model/flow-cells.js';
import {TODAY} from '../src/model/look.js';
import {laneLook, setDrawLook} from '../src/model/look-cells.js';
import {panelLayout} from '../src/model/layout.js';
import {laneKey} from '../src/model/derive.js';
import {buildRows} from '../src/model/rows.js';
import {targetAt} from '../src/model/targets-cells.js';
import type {FlowPost, GraphNode, Lane} from '../src/model/types.js';
import {DETAIL_TABS} from '../src/state/intent.js';
import {INK_MAP} from '../src/state/hit.js';
import {parseView} from '../src/source/parse-view.js';
import {epic, lane, lanesOf, NOW, read, ref, SNAP} from './epics-fixture.js';

const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/pause/', import.meta.url));
const LONG = 'waits for the quota of the agent, back at 05:21; the two sketches that are ready stay as they are, and the third one starts after that';
const POST: FlowPost = {pr: null, error: null, events: [], events_total: 0, checks: [], checks_total: null, ci_state: null, reviews: null, threads: null, ready: null, queue: null, bump: null, merge: null};

const sketch = (extra: Partial<GraphNode> = {}): GraphNode => ({
  node: 'sketch', status: 'running', result: 'fail', retries: 0, needs: [], when: '', retry: null, agent: 'claude-maze-sketch', live: 'done', ref: '', human: null, gate: null, progress: '',
  started_at: '2026-03-20T09:30:00Z', ended_at: null, role: 'implementer', loops: [], runs_total: 2,
  runs: [{s: '2026-03-20T09:30:00Z', e: null, result: 'running', n: 2}, {s: '2026-03-20T08:00:00Z', e: '2026-03-20T08:40:00Z', result: 'failed', n: 1}], ...extra,
});
const choose: GraphNode = {...sketch(), node: 'choose', status: 'waiting', result: '', needs: ['sketch'], agent: '', live: '', human: 'choose', started_at: null, role: 'human', runs: [], runs_total: 0};

/** A paused lane of the garden, as view.json gives it. */
const held = (paused: Lane['paused'], node: Partial<GraphNode> = {}, extra: Partial<Lane> = {}): Lane => lane('draw-maze', 'paused', {
  pattern_name: 'custom', state: 'working', paused, nodes: [sketch(node), choose],
  flow: {states: [{state: 'working', since: '2026-03-20T09:03:00Z', until: null}], states_total: 1, post: POST},
  next_step: {station: 'sketch', kind: 'node', waits_for: 'runs'},
  why: 'draw-maze: paused since 2026-03-20T09:03:00Z; current node sketch; before the merge: node sketch not passed (running)', ...extra,
});
const AT = '2026-03-20T09:03:00Z';
const CASES: Record<string, Lane> = {
  'long-reason': held({by: 'orchestrator', text: LONG, at: AT}),
  'no-reason': held({by: '', text: '', at: AT}),
  'agent-works': held({by: 'orchestrator', text: 'the gardener looks at the first sketch', at: AT}, {live: 'working'}),
  'agent-finished': held({by: '', text: 'the gardener looks at the first sketch', at: AT, until: {lane: 'dig-pond'}}),
};
const text = (l: Lane, tab: (typeof DETAIL_TABS)[number], width = 108, opts: Parameters<typeof detailLines>[5] = {}): string[] => detailLines(l, tab, NOW, width, 0, opts).map((x) => lineText(x).trimEnd());

function golden(name: string, got: string): void {
  const file = `${GOLDEN_DIR}${name}.txt`;
  if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, got); }
  assert.equal(got, readFileSync(file, 'utf8'));
}

for (const [what, l] of Object.entries(CASES)) {
  for (const cols of [48, 110]) {
    test(`golden: the details of a paused lane, ${what}, at ${cols} columns`, () => {
      const lines = text(l, 'graph', cols - 2, {height: 40});
      // the legend of the wide map is longer than this on every lane; the view cuts it
      for (const x of lines) assert.ok(x.length <= cols - 2 || x.startsWith('legend'), `too wide: ${x}`);
      golden(`${what}-${cols}`, `${lines.join('\n')}\n`);
    });
  }
}

test('each detail tab starts with the pause: how long, who, the whole reason, what ends it', () => {
  for (const tab of DETAIL_TABS) {
    const lines = text(CASES['long-reason'] as Lane, tab, 46);
    assert.equal(lines[0], '‖ PAUSED 2h 57m  by the orchestrator', tab);
    const block = lines.slice(1, lines.indexOf(''));
    assert.equal(block.map((x) => x.trim()).join(' '), `Reason: ${LONG} Goes on: when someone resumes it`, tab);
  }
  const head = detailLines(CASES['long-reason'] as Lane, 'info', NOW, 46)[0];
  assert.ok(head?.every((s) => !s.text.trim() || s.color === 'grey' || (s.color === 'amber' && s.bold)), 'bold, in the colour of the state paused');
});

test('who paused it and what ends it: only what the data has', () => {
  const block = (p: Lane['paused']): string => { const t = text(held(p), 'info', 100); return t.slice(0, t.indexOf('')).join('\n'); };
  assert.match(block({by: '', text: '', at: AT}), /^‖ PAUSED 2h 57m\n {2}Reason: not given\n {2}Goes on: when someone resumes it$/);
  // an engine before this one stored "user" for each pause, and these words when no reason was given
  assert.match(block({by: 'user', text: 'paused by the user', at: AT}), /^‖ PAUSED 2h 57m\n {2}Reason: not given\n/);
  assert.match(block({by: 'user', text: 'wait for rain', at: AT}), /^‖ PAUSED 2h 57m\n {2}Reason: wait for rain\n/);
  assert.match(block({by: 'user', text: 'kept by the user', at: AT}), /^‖ PAUSED 2h 57m {2}by the user\n/);
  assert.match(block({by: 'epic', text: 'epic maze is parked', at: AT}), /^‖ PAUSED 2h 57m {2}its epic is parked\n {2}Reason: epic maze is parked\n {2}Goes on: when epic maze is opened again$/);
  assert.match(block({by: '', text: 'x', at: AT, until: {lane: 'dig-pond'}}), /Goes on: when dig-pond merges and someone resumes it$/);
  assert.match(block(undefined), /^‖ PAUSED\n {2}Reason: not given\n/, 'an older view has no pause data');
});

test('no view of a paused lane says that it runs', () => {
  setDrawLook({...TODAY, motion: 'spinner'}, 3);
  try {
    for (const l of Object.values(CASES)) {
      for (const width of [46, 108]) {
        for (const opts of [{}, {mapLayout: 'wide'}, {graphView: 'time'}] as const) {
          const t = text(l, 'graph', width, opts).join('\n');
          assert.doesNotMatch(t.replaceAll('was running', ''), /⟳|⠋|\bruns\b|\brunning\b|working now|^ *WORKING/m, `${width} ${JSON.stringify(opts)}`);
          assert.match(t, /was running/);
        }
      }
      assert.doesNotMatch(whyLines(l, 100).map(lineText).join('\n').replaceAll('was running', ''), /\bruns\b|running/);
      assert.equal(laneLook(l), '', 'no spinner on its row');
      assert.equal(laneLook({...l, section: 'needs', paused: {by: '', text: '', at: AT}}), '', 'also when it waits for an answer');
    }
  } finally { setDrawLook(TODAY, 3); }
  assert.match(text(CASES['agent-works'] as Lane, 'graph').join('\n'), /status +‖ paused \(was running\) · agent works/);
  assert.doesNotMatch(text(CASES['agent-finished'] as Lane, 'graph').join('\n'), /agent works/);
});

test('a result of an earlier run is named so; the result of the run that ended stays', () => {
  const runs = {...held(undefined), section: 'working' as const};
  assert.match(text(runs, 'graph').join('\n'), /result +last run: fail/);
  const ended = {...runs, nodes: [sketch({status: 'failed', ended_at: NOW}), choose]};
  assert.match(text(ended, 'graph', 108, {graphNode: 'sketch'}).join('\n'), /result +fail/);
});

test('a click under the pause still hits what it is on', () => {
  const l = {...(CASES['long-reason'] as Lane), nodes: [sketch({ref: 'reports/sketch.md'}), choose]};
  const layout = panelLayout(50, 60, 'detail', 0, true);
  const d = layout.detail!;
  const find = (tab: 'graph' | 'report' | 'standup', word: string, state: object = {}) => {
    const lines = tab === 'report' ? reportView(l, d.width, 0, null, {now: NOW}).lines : detailLines(l, tab, NOW, d.width, 0, {height: d.height - 4});
    const at = lines.findIndex((x) => lineText(x).includes(word));
    return targetAt({mode: 'detail', tab, detailScroll: 0, ...state}, {layout, lane: l, now: NOW}, d.top + 3 + at, d.left + lineText(lines[at]!).indexOf(word))?.intent;
  };
  assert.deepEqual(find('graph', 'time'), {type: 'graphView', view: 'time'});
  assert.equal(find('report', 'sketch.md')?.type, 'open');
  const station = INK_MAP.stationLine(l, NOW, d.width, d.height - 4, 0, 'tall');
  assert.match(lineText(detailLines(l, 'graph', NOW, d.width, 0, {height: d.height - 4, mapLayout: 'tall'})[station]!), /sketch paused/);
});

test('golden: the epics rows of paused lanes say paused (their details and the control screen say why)', () => {
  const names = ['long-reason', 'no-reason'];
  const lanes = names.map((n) => ({...(CASES[n] as Lane), lane: n}));
  const show = {epics: [epic('maze', 'Hedge maze', names.map((n) => ref(n, 'paused')))]};
  for (const cols of [48, 110]) {
    const out = epicsLines(epicsScreen(read(show), lanesOf(lanes), new Set(), '', NOW), cols - 2, 0, NOW).lines.map((x) => lineText(x).trimEnd());
    for (const x of out) assert.ok(x.length <= cols - 2, `too wide: ${x}`);
    golden(`epics-${cols}`, `${out.join('\n')}\n`);
  }
});

test('the control screen says why a lane is paused, on one line', () => {
  const rows = buildRows({...SNAP, lanes: [CASES['agent-works'] as Lane], needs: []}, {flipped: new Set([laneKey(CASES['agent-works'] as Lane)]), allClosed: false, filter: '', width: 60})
    .flatMap((r) => ('text' in r ? [r.text] : []));
  assert.ok(rows.includes('paused: the gardener looks at the first sketch'), rows.join('\n'));
  assert.ok(rows.includes('now: sketch (agent works)'), rows.join('\n'));
  assert.ok(!rows.some((r) => r.includes('⟳')));
});

test('the pause of view.json reaches the lane; a bad one is dropped', () => {
  const one = (paused: unknown): Lane['paused'] => parseView(JSON.stringify([{view_version: 1, lane: 'a', section: 'paused', paused}])).lanes[0]?.paused;
  assert.deepEqual(one({by: 'orchestrator', text: 'x', at: AT, until: {pr: 'https://forge.invalid/garden/pull/3'}}), {by: 'orchestrator', text: 'x', at: AT, until: {pr: 'https://forge.invalid/garden/pull/3'}});
  assert.deepEqual(one({text: 'x', at: AT}), {by: '', text: 'x', at: AT});
  assert.equal(one(null), undefined);
});
