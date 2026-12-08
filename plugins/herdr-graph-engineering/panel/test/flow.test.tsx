// Panel-ux PR 6: the lane flow. The graph tab's map (wide: a horizontal track map; tall: one row a
// station, V1b-xn) and its time view (t) show the lane's whole state machine from its first node
// to MERGED and DONE, with a dim slot for "deployed". Every count comes from view.json as the
// engine counted it (loops[].taken: recorded retries only), every bounded list says what it
// omits, and an unknown is drawn as "?" with its reason, never as a blank or a 0.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, writeFileSync, readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {flowOf, roundsTitle} from '../src/model/flow.js';
import {mapLines, roundsLines, whyLines, wideFits} from '../src/model/flow-cells.js';
import {timeLines} from '../src/model/time-lines.js';
import {detailLines, mapLayoutLine} from '../src/model/detail-lines.js';
import {lineText, type Line} from '../src/model/lines.js';
import type {Lane} from '../src/model/types.js';
import {nowText} from '../src/model/derive.js';
import {parseView} from '../src/source/parse-view.js';
import {readGraphView, readMapLayout, uiStatePath, writeGraphView, writeMapLayout} from '../src/source/ui-state.js';
import {INITIAL, update, type Context, type PanelState} from '../src/state/hit.js';
import {keyToIntent} from '../src/input/keys.js';
import type {Key} from 'ink';
import {budget} from './budget.js';

process.env.TZ = 'UTC';
const NOW = '2026-12-01T14:30:00Z';
const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const t = (h: number, m = 0): string => `2026-12-01T${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:00Z`;

function rounds(results: readonly string[], node: string, startH = 8): Record<string, unknown>[] {
  // oldest first in, newest first out (view.json order), numbered over the whole history
  const at = (min: number): string => new Date(Date.parse(t(startH)) + min * 60_000).toISOString();
  return results.map((result, i) => ({n: i + 1, s: at(i * 5), e: at(i * 5 + 4), result, cause: result === 'pass' ? '' : `${node} round ${i + 1} cause`})).reverse();
}

function entry(extra: Record<string, unknown> = {}, flow: Record<string, unknown> = {}, post: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    view_version: 1, lane: 'flow', repo: '/r/app', root: '/r/app', pattern_name: 'preview', section: 'working', state: 'working', branch: 'feat/flow', idea: 'x',
    owner: 'orch', question: '', questions: [], attention: [], recent: [], prs: [{number: 900, url: 'https://github.com/o/app/pull/900', state: 'OPEN', isDraft: true, reviewDecision: 'REVIEW_REQUIRED', mergedAt: null}],
    lane_file: '/r/app/.git/herdr-graph/lanes/flow.yaml',
    nodes: [
      {node: 'plan', role: 'planner', plan: true, status: 'done', result: 'pass', retries: 3, needs: [], ref: '/r/app/.git/herdr-graph/reports/plan.md',
        runs: rounds(['pass', 'pass', 'pass', 'pass'], 'plan'), runs_total: 4, loops: []},
      {node: 'plan-review', role: 'reviewer', status: 'done', result: 'pass', needs: ['plan'], retry: {to: 'plan', on: 'changes'},
        runs: rounds(['changes', 'changes', 'changes', 'pass'], 'plan-review', 9), runs_total: 4,
        loops: [{to: 'plan', on: 'changes', taken: 3, last_at: t(9, 15), pending: false, stopped: null}]},
      {node: 'impl', role: 'implementer', status: 'running', needs: ['plan-review'], agent: 'claude-flow-impl', live: 'working', started_at: t(13), progress: 'step build pass',
        runs: [{n: 2, s: t(13), e: null, result: 'running', cause: 'tests round 1 cause'}, {n: 1, s: t(10), e: t(11), result: 'pass', cause: ''}], runs_total: 2, loops: []},
      {node: 'tests', role: 'gate', status: 'waiting', needs: ['impl'], retry: {to: 'impl', on: 'fail'},
        runs: [{n: 1, s: t(11), e: t(12), result: 'fail', cause: '2 FAIL panel.test.ts'}], runs_total: 1,
        loops: [{to: 'impl', on: 'fail', taken: 1, last_at: t(12, 1), pending: false, stopped: null}]},
      {node: 'review', role: 'reviewer', status: 'waiting', needs: ['tests'], when: 'pass', retry: {to: 'impl', on: 'changes'}, runs: [], runs_total: 0,
        loops: [{to: 'impl', on: 'changes', taken: 0, last_at: null, pending: false, stopped: null}]},
    ],
    flow: {
      states: [{state: 'planning', since: t(8), until: t(10)}, {state: 'working', since: t(10), until: t(11, 30)}, {state: 'reviewing', since: t(11, 30), until: t(12)}, {state: 'working', since: t(12), until: null}],
      states_total: 4,
      post: {
        pr: {number: 900, url: 'https://github.com/o/app/pull/900', draft: true, state: 'OPEN', opened_at: t(12, 30), merged_at: null},
        error: null,
        events: [], events_total: 0,
        checks: [
          {name: 'lint', state: 'COMPLETED', conclusion: 'SUCCESS', url: 'https://ci/lint', started_at: t(12, 31), completed_at: t(12, 32), created_at: null},
          {name: 'shellcheck', state: 'IN_PROGRESS', conclusion: null, url: 'https://ci/sc', started_at: t(12, 31), completed_at: null, created_at: null},
          {name: 'build', state: 'QUEUED', conclusion: null, url: 'https://ci/build', started_at: null, completed_at: null, created_at: null},
          {name: 'ci/legacy', state: 'SUCCESS', conclusion: null, url: 'https://ci/legacy', started_at: null, completed_at: null, created_at: t(12, 40)},
        ],
        checks_total: 4,
        reviews: {decision: 'REVIEW_REQUIRED', by: [{login: 'bot[bot]', state: 'COMMENTED', at: t(12, 50)}], reviewers_total: 1, reviews_fetched: 1, reviews_total: 1},
        threads: {unresolved: 2, total: 5, fetched: 5},
        ready: {draft: true, waits: 'user'},
        queue: null,
        bump: {state: 'pending', level: 'patch'},
        merge: {auto: false, waits: 'not checked yet (merge.sh check)'},
        deploy: null,
        ...post,
      },
      ...flow,
    },
    why: 'flow: working since 2026-12-01T12:00:00Z; impl runs; before the merge: tests, review',
    next_step: {station: 'tests', waits_for: 'impl to pass'},
    ...extra,
  };
}
const one = (e: Record<string, unknown>): Lane => parseView(JSON.stringify([e])).lanes[0] as Lane;

test('flowOf: graph nodes in needs order, then PR, CI, reviews, ready, queue, bump, merge, done, deployed; now and next', () => {
  const f = flowOf(one(entry()), NOW);
  assert.deepEqual(f.stations.map((s) => s.name), ['plan', 'plan-review', 'impl', 'tests', 'review', 'PR', 'CI', 'reviews', 'ready', 'queue', 'bump', 'merge', 'done', 'deployed']);
  assert.equal(f.stations.find((s) => s.name === 'impl')?.status, 'now');
  assert.equal(f.stations.find((s) => s.name === 'tests')?.status, 'next');
  assert.equal(f.stations.find((s) => s.name === 'plan')?.status, 'done');
  assert.equal(f.stations.find((s) => s.name === 'deployed')?.status, 'slot');
  assert.deepEqual(f.loops.map((l) => [l.from, l.to, l.taken, l.kind]), [['plan-review', 'plan', 3, 'review'], ['tests', 'impl', 1, 'gate'], ['review', 'impl', 0, 'review']]);
  assert.match(f.next, /tests.*impl to pass/);
});

test('tall map (48 × 40): name, state and PR on top, ▶ now and ▷ next in rows 2 and 3, round marks, loop counts on the bracket corners', () => {
  const lines = mapLines(one(entry()), NOW, 48, 40).map(lineText);
  for (const l of lines) assert.ok(l.length <= 48, `fits 48: "${l}"`);
  assert.match(lines[0] ?? '', /flow.*working.*#900/);
  assert.match(lines[0] ?? '', /map │ time/);
  assert.match(lines[1] ?? '', /^▶ now/);
  assert.match(lines[2] ?? '', /^▷ next.*tests/);
  const all = lines.join('\n');
  assert.match(all, /PLANNING/);
  assert.match(lines.find((l) => /plan-review/.test(l)) ?? '', /✗✗✗✓$/, 'round results, oldest first');
  assert.match(all, /└3/, 'the plan-review loop count on its bracket corner');
  assert.match(all, /┌.*▶.*plan\b/, 'the bracket opens on the target row');
  assert.match(lines.find((l) => /\bimpl\b/.test(l)) ?? '', /impl/);
  assert.match(all, /▸ next/);
  assert.match(all, /lint/, 'the CI checks of the head commit');
  assert.match(all, /legend/i);
});

test('tall map (48 × 24): a short pane drops the why line, then the CI line, then folds the legend; now and next stay', () => {
  const tall = mapLines(one(entry()), NOW, 48, 40).map(lineText).join('\n');
  const short = mapLines(one(entry()), NOW, 48, 24).map(lineText);
  assert.ok(short.length <= 24, `fits 24 rows: ${short.length}`);
  assert.match(tall, /why/);
  assert.doesNotMatch(short.join('\n'), /^why/m, 'the why line goes first');
  assert.match(short[1] ?? '', /^▶ now/);
  assert.match(short[2] ?? '', /^▷ next/);
  assert.match(short.join('\n'), /\? legend/);
});

test('tall map: 15 rounds show the last 8 marks with +7; a pending retry draws ┆ and does not count; a limit stop says limit n reached', () => {
  const many = rounds(Array.from({length: 15}, (_, i) => (i === 14 ? 'pass' : 'fail')), 'tests').slice(0, 10);
  const lane = one(entry({nodes: [
    {node: 'impl', role: 'implementer', status: 'waiting', needs: [], runs: [], runs_total: 0, loops: []},
    {node: 'tests', role: 'gate', status: 'failed', result: 'fail', needs: ['impl'], retry: {to: 'impl', on: 'fail', max: 2}, runs: many, runs_total: 15,
      loops: [{to: 'impl', on: 'fail', taken: 2, last_at: t(9), pending: true, stopped: {at: t(10), max: 2}}]},
  ]}));
  const lines = mapLines(lane, NOW, 48, 40).map(lineText);
  const row = lines.find((l) => /tests/.test(l) && !/^[▶▷]/.test(l)) ?? '';
  assert.match(row, /\+7 /);
  assert.equal((row.match(/[✓✗]/g) ?? []).length, 8, `8 marks: ${row}`);
  const all = lines.join('\n');
  assert.match(all, /┆/);
  assert.match(all, /retry pending/);
  assert.match(all, /limit 2 reached/);
  assert.match(all, /└2/, 'the count stays 2');
  assert.doesNotMatch(all, /└3/);
});

test('wide map (124 columns): a ruler of lane states, one track, review loops above with their counts, gate loops below, a dim deployed slot', () => {
  const lane = one(entry());
  assert.ok(wideFits(lane, 124));
  assert.ok(!wideFits(lane, 60));
  const lines = mapLines(lane, NOW, 124, 30).map(lineText);
  for (const l of lines) assert.ok(l.length <= 124, `fits 124: "${l}"`);
  const all = lines.join('\n');
  assert.match(all, /QUEUED.*PLANNING.*WORKING ⇄ REVIEWING.*LANDABLE.*MERGED.*DONE.*DEPLOYED/);
  const track = lines.findIndex((l) => /━/.test(l) && /─/.test(l));
  assert.ok(track > 0, `a track row:\n${all}`);
  assert.match(lines[track] ?? '', /┄/, 'the deployed slot is dotted');
  const above = lines.slice(0, track).join('\n');
  const below = lines.slice(track + 1).join('\n');
  assert.match(above, /×3/, 'the plan-review loop above the track');
  assert.match(below, /×1/, 'the tests loop below the track');
  assert.match(all, /×0/, 'an edge never taken shows ×0');
  assert.match(all, /^NOW /m);
  assert.match(all, /^NEXT /m);
  assert.match(all, /^WHY /m);
});

test('forks: two branches stack under the split; four show as a list', () => {
  const two = one(entry({nodes: [
    {node: 'impl', status: 'done', result: 'pass', needs: [], runs: [], runs_total: 0, loops: []},
    {node: 'tests', status: 'running', needs: ['impl'], runs: [], runs_total: 0, loops: []},
    {node: 'lint', status: 'running', needs: ['impl'], runs: [], runs_total: 0, loops: []},
    {node: 'review', status: 'waiting', needs: ['tests', 'lint'], runs: [], runs_total: 0, loops: []},
  ]}));
  const f = flowOf(two, NOW);
  assert.deepEqual(f.forks.map((k) => [k.from, k.branches]), [['impl', ['tests', 'lint']]]);
  const wide = mapLines(two, NOW, 124, 30).map(lineText).join('\n');
  assert.match(wide, /┳/);
  assert.match(wide, /┛/);
  const four = one(entry({nodes: [
    {node: 'impl', status: 'done', result: 'pass', needs: [], runs: [], runs_total: 0, loops: []},
    ...['a', 'b', 'c', 'd'].map((n) => ({node: n, status: 'waiting', needs: ['impl'], runs: [], runs_total: 0, loops: []})),
    {node: 'review', status: 'waiting', needs: ['a', 'b', 'c', 'd'], runs: [], runs_total: 0, loops: []},
  ]}));
  const w4 = mapLines(four, NOW, 124, 30).map(lineText).join('\n');
  assert.match(w4, /4 branches: a, b, c, d/);
});

test('a closed lane shows ✗ closed where it stopped; a queued lane shows its start condition as NEXT; a merged lane heads to DONE', () => {
  const closed = one(entry({section: 'closed', state: 'closed'}));
  assert.match(text(mapLines(closed, NOW, 48, 40)), /✗ closed/);
  const queued = one(entry({section: 'queued', state: 'queued', start: {after: 'lane:auth', text: 'lane auth merges', brief: '', error: ''},
    nodes: [{node: 'impl', status: 'waiting', needs: [], runs: [], runs_total: 0, loops: []}], next_step: null}));
  assert.match(mapLines(queued, NOW, 48, 40).map(lineText)[2] ?? '', /▷ next.*lane auth merges/);
  const merged = one(entry({section: 'merged', state: 'merged', next_step: null,
    nodes: [{node: 'impl', status: 'done', result: 'pass', needs: [], runs: [], runs_total: 0, loops: []}]},
    {}, {pr: {number: 900, url: 'https://github.com/o/app/pull/900', draft: false, state: 'MERGED', opened_at: t(9), merged_at: t(12)}, bump: {state: 'done', level: 'patch'}}));
  const f = flowOf(merged, NOW);
  assert.equal(f.stations.find((s) => s.name === 'merge')?.status, 'done');
  assert.equal(f.stations.find((s) => s.name === 'done')?.status, 'next');
});

test('unknown states: failed facts on every post-PR station; an old view.json says n/a: engine too old, never 0', () => {
  const failed = one(entry({}, {}, {error: 'HTTP 502', pr: null, checks: [], checks_total: null}));
  const tall = text(mapLines(failed, NOW, 48, 40));
  assert.match(tall, /\? PR facts unknown: HTTP 502/);
  const old = one({...entry(), flow: undefined, why: undefined, next_step: undefined,
    nodes: [{node: 'impl', status: 'running', needs: [], started_at: t(13)}, {node: 'tests', status: 'waiting', needs: ['impl'], retry: {to: 'impl', on: 'fail'}}]});
  const o = text(mapLines(old, NOW, 48, 40));
  assert.match(o, /n\/a: engine too old/);
  assert.doesNotMatch(o, /└0|×0/);
  assert.doesNotMatch(o, /deployed/);
});

test('reviews: a capped review list says from the last 30 of 41 reviews and the reviewer count ≥ n', () => {
  const lane = one(entry({}, {}, {reviews: {decision: 'CHANGES_REQUESTED', by: Array.from({length: 10}, (_, i) => ({login: `u${i}`, state: 'COMMENTED', at: t(12, i)})), reviewers_total: 12, reviews_fetched: 30, reviews_total: 41}}));
  const all = text(mapLines(lane, NOW, 48, 60)) + '\n' + text(timeLines(lane, NOW, 124));
  assert.match(all, /from the last 30 of 41 reviews/);
  assert.match(all, /≥ ?12 reviewers/);
});

test('time view (124 and 48): a state band, a check bar from its recorded times, a queued check, a point mark for a review, a ready step with no post line', () => {
  const lane = one(entry({}, {states_total: 25}));
  for (const width of [124, 48]) {
    const lines = timeLines(lane, NOW, width).map(lineText);
    for (const l of lines) assert.ok(l.length <= width, `fits ${width}: "${l}"`);
    const all = lines.join('\n');
    assert.match(all, /◂ 21 earlier states/);
    assert.match(all, /checks: head commit only/);
    assert.match(all, /\? no time recorded/, 'ready has no post line');
  }
  const wide = timeLines(lane, NOW, 124).map(lineText);
  assert.match(wide.find((l) => /lint/.test(l)) ?? '', /█/, 'a check with both times is a bar');
  assert.match(wide.find((l) => /build/.test(l)) ?? '', /○ queued · no start time/);
  assert.match(wide.find((l) => /reviews?/.test(l) && /●/.test(l)) ?? '', /●/, 'a review is a point mark');
  assert.match(wide.join('\n'), /▸ next: tests/);
  // a narrow pane merges the CI rows into one row
  const narrow = timeLines(lane, NOW, 48).map(lineText);
  assert.equal(narrow.filter((l) => /lint|shellcheck/.test(l)).length <= 1, true);
});

test('l: the rounds popup says what it shows, lists each round with its time, result and cause, and ends with [open lane history]', () => {
  const many = rounds(Array.from({length: 15}, (_, i) => (i === 14 ? 'pass' : 'fail')), 'tests').slice(0, 10);
  const lane = one(entry({nodes: [
    {node: 'impl', status: 'waiting', needs: [], runs: [], runs_total: 0, loops: []},
    {node: 'tests', role: 'gate', status: 'done', result: 'pass', needs: ['impl'], retry: {to: 'impl', on: 'fail'}, runs: many, runs_total: 15,
      loops: [{to: 'impl', on: 'fail', taken: 14, last_at: t(9), pending: false, stopped: null}]},
  ]}));
  const st = flowOf(lane, NOW).stations.find((s) => s.name === 'tests');
  assert.ok(st);
  assert.equal(roundsTitle(st), 'rounds 6–15 of 15 · 5 earlier rounds not in view.json');
  const body = text(roundsLines(lane, st, 60));
  assert.match(body, /round 6, \d\d:\d\d: fail tests round 6 cause/);
  assert.match(body, /round 15, \d\d:\d\d: pass/);
  assert.match(body, /14 retries recorded/);
  assert.match(body, /\[open lane history\]/);
});

test('w: the why popup shows the engine why line and the merge wait', () => {
  const body = text(whyLines(one(entry()), 60)).replace(/\n/g, ' ');
  assert.match(body, /before the merge: tests, review/);
  assert.match(body, /not checked yet/);
});

// ---- keys and the remembered view ----

const KEY = {} as Key;
function ctxFor(lane: Lane, width = 48, height = 40): Context {
  return {
    rows: [{kind: 'lane', id: 'L', key: '/r/app#flow', lane} as never], lanes: new Map([['/r/app#flow', lane]]), listHeight: height,
    detail: {total: 200, rows: height}, popup: {total: 0, rows: 10},
    layout: {listRows: 0, detail: {top: 0, left: 0, width, height: height + 4}} as never,
  };
}

test('t toggles map and time, keeps the view across lanes, and asks to save it (D7); the graph tab opens on the map', () => {
  assert.equal(INITIAL.graphView, 'map');
  const lane = one(entry());
  const ctx = ctxFor(lane);
  const s0: PanelState = {...INITIAL, mode: 'detail', tab: 'graph', cursorId: 'L'};
  const tIntent = keyToIntent('t', KEY, 'list');
  assert.ok(tIntent);
  const [s1, e1] = update(s0, tIntent, ctx);
  assert.equal(s1.graphView, 'time');
  assert.deepEqual(e1, {type: 'saveView', view: 'time'});
  const [s2, e2] = update(s1, tIntent, ctx);
  assert.equal(s2.graphView, 'map');
  assert.deepEqual(e2, {type: 'saveView', view: 'map'});
});

test('station keys: ↓ moves the station cursor, Enter opens the station target, w and l open their popups', () => {
  const lane = one(entry());
  const ctx = ctxFor(lane);
  let s: PanelState = {...INITIAL, mode: 'detail', tab: 'graph', cursorId: 'L', station: 0};
  // the cursor on plan: Enter opens its ref
  let [next, eff] = update(s, {type: 'activate'}, ctx);
  assert.deepEqual(eff, {type: 'openUrl', url: '/r/app/.git/herdr-graph/reports/plan.md'});
  for (let i = 0; i < 5; i++) [s] = update(s, {type: 'move', delta: 1}, ctx);
  assert.equal(s.station, 5, 'on the PR station');
  [next, eff] = update(s, {type: 'activate'}, ctx);
  assert.deepEqual(eff, {type: 'openUrl', url: 'https://github.com/o/app/pull/900'});
  [s] = update({...s, station: 1}, {type: 'why'}, ctx);
  assert.equal(s.popup?.kind, 'why');
  [s] = update({...s, popup: null, station: 1}, {type: 'rounds'}, ctx);
  assert.equal(s.popup?.kind, 'rounds');
  // Enter in the rounds popup opens the lane file
  [next, eff] = update(s, {type: 'submit'}, ctx);
  assert.deepEqual(eff, {type: 'openUrl', url: '/r/app/.git/herdr-graph/lanes/flow.yaml'});
  assert.equal(next.popup, null);
  assert.deepEqual(keyToIntent('w', KEY, 'list'), {type: 'why'});
  assert.deepEqual(keyToIntent('l', KEY, 'list'), {type: 'rounds'});
});

test('D7: the view comes back from the state file; a missing or broken file gives map; a write is atomic', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-ui-'));
  assert.equal(uiStatePath({XDG_STATE_HOME: dir}), join(dir, 'herdr-graph', 'panel-ui.json'));
  assert.equal(uiStatePath({HOME: '/h'}), '/h/.local/state/herdr-graph/panel-ui.json');
  const path = uiStatePath({XDG_STATE_HOME: dir});
  assert.equal(readGraphView(path), 'map', 'missing');
  writeGraphView(path, 'time');
  assert.equal(readGraphView(path), 'time');
  assert.deepEqual(JSON.parse(readFileSync(path, 'utf8')), {graph_view: 'time', map_layout: 'auto'});
  assert.deepEqual(readdirSync(join(dir, 'herdr-graph')), ['panel-ui.json'], 'no temporary file left');
  writeFileSync(path, '{broken');
  assert.equal(readGraphView(path), 'map', 'broken');
  writeFileSync(path, '{"graph_view": "boxes"}');
  assert.equal(readGraphView(path), 'map', 'only map or time');
});

test('the graph tab: map by default (tall at 48 columns), the time view behind t; the old node rows stay readable', () => {
  const lane = one(entry());
  const map = text(detailLines(lane, 'graph', NOW, 48, 0, {graphView: 'map', height: 40}));
  assert.match(map, /▶ now/);
  assert.match(map, /impl/);
  const time = text(detailLines(lane, 'graph', NOW, 48, 0, {graphView: 'time', height: 40}));
  assert.match(time, /span /);
});

test('a 30-node lane: the map and the time view render in at most 10 ms each (after one warm-up)', () => {
  const nodes = Array.from({length: 30}, (_, i) => ({node: `n${i}`, status: i < 10 ? 'done' : i === 10 ? 'running' : 'waiting', result: i < 10 ? 'pass' : '',
    needs: i ? [`n${i - 1}`] : [], started_at: i <= 10 ? t(8, i) : null, retry: i % 5 === 4 ? {to: `n${i - 2}`, on: 'fail'} : null,
    runs: i <= 10 ? rounds(['fail', 'pass'], `n${i}`) : [], runs_total: i <= 10 ? 2 : 0,
    loops: i % 5 === 4 ? [{to: `n${i - 2}`, on: 'fail', taken: 1, last_at: t(9), pending: false, stopped: null}] : []}));
  const lane = one(entry({nodes}));
  for (const width of [48, 160]) {
    mapLines(lane, NOW, width, 40);
    timeLines(lane, NOW, width);
    const a = performance.now();
    const lane2 = one(entry({nodes})); // a new view.json slice: no memo
    mapLines(lane2, NOW, width, 40);
    const b = performance.now();
    timeLines(lane2, NOW, width);
    const c = performance.now();
    assert.ok(b - a <= budget(10), `map at ${width}: ${(b - a).toFixed(1)} ms`);
    assert.ok(c - b <= budget(10), `time view at ${width}: ${(c - b).toFixed(1)} ms`);
  }
});

test('station keys: ↑ at the first station and ↓ at the last scroll the detail as before', () => {
  const lane = one(entry());
  const ctx = ctxFor(lane);
  const [up] = update({...INITIAL, mode: 'detail', tab: 'graph', cursorId: 'L', station: 0, detailScroll: 3}, {type: 'move', delta: -1}, ctx);
  assert.equal(up.station, 0);
  assert.equal(up.detailScroll, 2, 'scrolls up one line');
  const [down] = update({...INITIAL, mode: 'detail', tab: 'graph', cursorId: 'L', station: 13, detailScroll: 3}, {type: 'move', delta: 1}, ctx);
  assert.equal(down.station, 13);
  assert.equal(down.detailScroll, 4, 'scrolls down one line');
});

// ---- review round 1: next-station identity, the CI rollup, bounded thread counts ----

const prNode = (status: string): Record<string, unknown> => ({node: 'pr', status, result: status === 'done' ? 'pass' : '', needs: ['impl'], runs: [], runs_total: 0, loops: []});
const fastLane = (prStatus: string, next: Record<string, unknown>, post: Record<string, unknown> = {}): Lane => one(entry({
  nodes: [{node: 'impl', status: 'done', result: 'pass', needs: [], runs: [], runs_total: 0, loops: []}, prNode(prStatus),
    {node: 'tests', role: 'gate', status: 'waiting', needs: ['pr'], runs: [], runs_total: 0, loops: []}],
  next_step: next}, {}, post));
const statusOf = (lane: Lane, id: string): string | undefined => flowOf(lane, NOW).stations.find((s) => s.id === id)?.status;

test('next step: a graph node named pr (fast, hotfix) is the node, kind post is the post-PR step', () => {
  const node = fastLane('waiting', {station: 'pr', kind: 'node', waits_for: 'its start'});
  assert.equal(statusOf(node, 'pr'), 'next');
  assert.notEqual(statusOf(node, 'post:pr'), 'next');
  const post = fastLane('done', {station: 'pr', kind: 'post', waits_for: 'a pull request of the lane'}, {pr: null, checks: [], checks_total: null});
  assert.equal(statusOf(post, 'post:pr'), 'next');
  assert.equal(statusOf(post, 'pr'), 'done');
  // an older engine without kind: an unmet node of that name wins
  assert.equal(statusOf(fastLane('waiting', {station: 'pr', waits_for: 'its start'}), 'pr'), 'next');
});

test('next step: a running or failed next node keeps its status and no other station is marked next', () => {
  for (const status of ['running', 'failed']) {
    const lane = fastLane(status, {station: 'pr', kind: 'node', waits_for: status === 'running' ? 'runs' : 'failed: a retry or your answer'});
    const f = flowOf(lane, NOW);
    assert.deepEqual(f.stations.filter((s) => s.status === 'next').map((s) => s.id), [], status);
    assert.equal(f.stations.find((s) => s.id === 'pr')?.status, status === 'running' ? 'now' : 'failed');
    assert.match(f.next, /^pr: /, status);
  }
});

const allPass = (n: number): Record<string, unknown>[] => Array.from({length: n}, (_, i) => ({name: `c${i}`, state: 'COMPLETED', conclusion: 'SUCCESS', url: `u${i}`, started_at: null, completed_at: null, created_at: null}));

test('CI: the commit rollup decides; a cut sample without a rollup is unknown, never a green pass', () => {
  const ci = (post: Record<string, unknown>): string | undefined => statusOf(one(entry({}, {}, post)), 'post:ci');
  // 31 checks, the first 30 shown pass, check 31 failed: the rollup says FAILURE
  assert.equal(ci({checks: allPass(30), checks_total: 31, ci_state: 'FAILURE'}), 'failed');
  assert.equal(ci({checks: allPass(30), checks_total: 120, ci_state: 'ERROR'}), 'failed');
  assert.equal(ci({checks: allPass(30), checks_total: 31, ci_state: 'PENDING'}), 'now');
  assert.equal(ci({checks: allPass(30), checks_total: 31, ci_state: 'SUCCESS'}), 'done');
  // no rollup (an old cache): the sample decides only when it is whole
  assert.equal(ci({checks: allPass(30), checks_total: 31, ci_state: null}), 'unknown');
  assert.equal(ci({checks: allPass(3), checks_total: 3, ci_state: null}), 'done');
  const label = flowOf(one(entry({}, {}, {checks: allPass(30), checks_total: 31, ci_state: null})), NOW).stations.find((s) => s.id === 'post:ci')?.label ?? '';
  assert.match(label, /CI state unknown/);
  // the time view's CI line says the same
  assert.match(text(timeLines(one(entry({}, {}, {checks: allPass(30), checks_total: 31, ci_state: 'FAILURE'})), NOW, 124)), /rollup FAILURE/);
});

test('threads: 50 fetched all resolved of 60 is a lower bound, ≥ 0, in the map and the time view', () => {
  const lane = one(entry({}, {}, {threads: {unresolved: 0, total: 60, fetched: 50}}));
  assert.match(flowOf(lane, NOW).stations.find((s) => s.id === 'post:reviews')?.label ?? '', /≥ 0\/60 open/);
  assert.match(text(timeLines(lane, NOW, 124)), /≥ 0 of 60 unresolved/);
  // all fetched: an exact count
  assert.match(flowOf(one(entry({}, {}, {threads: {unresolved: 0, total: 5, fetched: 5}})), NOW).stations.find((s) => s.id === 'post:reviews')?.label ?? '', /(^|· )0\/5 open/);
});

// ---- review round 2: an unknown check total, missing review facts ----

test('CI: no rollup and no total: a sample of checks is incomplete; a known failure or a pending check still shows', () => {
  const ci = (post: Record<string, unknown>): string | undefined => statusOf(one(entry({}, {}, post)), 'post:ci');
  assert.equal(ci({checks: allPass(30), checks_total: null, ci_state: null}), 'unknown');
  assert.equal(ci({checks: allPass(3), checks_total: null, ci_state: null}), 'unknown');
  assert.equal(ci({checks: [...allPass(29), {...allPass(1)[0], name: 'bad', conclusion: 'FAILURE'}], checks_total: null, ci_state: null}), 'failed');
  assert.equal(ci({checks: [...allPass(29), {...allPass(1)[0], name: 'slow', state: 'IN_PROGRESS', conclusion: null}], checks_total: null, ci_state: null}), 'now');
  assert.match(flowOf(one(entry({}, {}, {checks: allPass(30), checks_total: null, ci_state: null})), NOW).stations.find((s) => s.id === 'post:ci')?.label ?? '', /CI state unknown/);
});

test('reviews: a list not read is unknown, a list with no total is a lower bound, a complete empty list is 0', () => {
  const label = (reviews: Record<string, unknown>): string => flowOf(one(entry({}, {}, {reviews})), NOW).stations.find((s) => s.id === 'post:reviews')?.label ?? '';
  const unread = {decision: 'REVIEW_REQUIRED', by: [], reviewers_total: null, reviews_fetched: null, reviews_total: null};
  assert.match(label(unread), /\? reviews not read/);
  assert.doesNotMatch(label(unread), /0 reviewers/);
  assert.match(text(timeLines(one(entry({}, {}, {reviews: unread})), NOW, 124)), /\? reviews not read/);
  const noTotal = {decision: '', by: [{login: 'a', state: 'COMMENTED', at: t(12)}], reviewers_total: 1, reviews_fetched: 1, reviews_total: null};
  assert.match(label(noTotal), /≥ 1 reviewer/);
  assert.match(text(timeLines(one(entry({}, {}, {reviews: noTotal})), NOW, 124)), /total unknown/);
  assert.match(label({decision: '', by: [], reviewers_total: 0, reviews_fetched: 0, reviews_total: 0}), /(^|· )0 reviewers/);
});

test('time view: 12 reviewers, 30 reviews (3 by u0): a point at each review, the reviewers past 10 said; an older view says how many are drawn', () => {
  const by = Array.from({length: 10}, (_, i) => ({login: `u${i}`, state: 'COMMENTED', at: t(13, 30 + i)}));
  const events = Array.from({length: 30}, (_, i) => ({login: `u${i % 12}`, state: 'COMMENTED', at: t(8 + Math.floor((i * 12) / 60), (i * 12) % 60)}));
  const reviews = {decision: '', by, reviewers_total: 12, reviews_fetched: 30, reviews_total: 30};
  const row = (lane: Lane): string => timeLines(lane, NOW, 124).map(lineText).find((l) => /^ {2}reviews /.test(l)) ?? '';
  const all = (lane: Lane): string => text(timeLines(lane, NOW, 124));
  const now = one(entry({}, {}, {reviews: {...reviews, events}}));
  assert.equal(now.flow?.post?.reviews?.events?.filter((e) => e.login === 'u0').length, 3);
  assert.ok((row(now).match(/●/g) ?? []).length > 10, `more points than the 10 in by: "${row(now)}"`);
  assert.match(all(now), /\+2 more reviewers/);
  assert.doesNotMatch(all(now), /fetched reviews drawn/);
  const old = one(entry({}, {}, {reviews}));
  assert.match(all(old), /10 of 30 fetched reviews drawn · the latest of each reviewer only/);
});

// ---- the map layout control (auto, tall, wide): a click at the bottom of the map, no key ----

const isWide = (lines: readonly Line[]): boolean => /^QUEUED\b/m.test(text(lines.slice(0, 2)));

test('map layout auto (the default) picks by the width as before; tall forces the tall map in a wide detail', () => {
  const lane = one(entry());
  assert.equal(INITIAL.mapLayout, 'auto');
  assert.deepEqual(mapLines(lane, NOW, 124, 30, -1, 'auto'), mapLines(lane, NOW, 124, 30));
  assert.ok(isWide(mapLines(lane, NOW, 124, 30, -1, 'auto')), 'auto at 124: wide');
  assert.ok(!isWide(mapLines(lane, NOW, 48, 40, -1, 'auto')), 'auto at 48: tall');
  const tall = mapLines(lane, NOW, 124, 30, -1, 'tall');
  assert.ok(!isWide(tall), 'tall at 124: no ruler');
  assert.match(text(tall), /▶ now/);
  assert.ok(!wideFits(lane, 124, 'tall'));
  for (const l of tall) assert.ok(lineText(l).length <= 124);
});

test('map layout wide in a narrow detail (48 columns): the wide map, its lines cut at the width, never wrapped', () => {
  const lane = one(entry());
  assert.ok(wideFits(lane, 48, 'wide'));
  const wide = mapLines(lane, NOW, 48, 40, -1, 'wide');
  assert.ok(isWide(wide), 'the ruler of lane states on the first line');
  assert.match(text(wide), /^NOW /m);
  assert.match(lineText(wide[0] ?? []), /map │ time$/, 'the map │ time switch stays at the right edge');
  assert.equal(lineText(wide[0] ?? []).length, 48);
  for (const l of wide) assert.ok(lineText(l).length <= 48, `fits 48: "${lineText(l)}"`);
  // the same lines as the wide map, no extra wrapped lines
  assert.equal(wide.length, mapLines(lane, NOW, 124, 30, -1, 'wide').length);
  for (const width of [20, 30]) for (const l of mapLines(lane, NOW, width, 40, -1, 'wide')) assert.ok(lineText(l).length <= width);
});

test('map layout control: the last line of the map view, current choice highlighted; not in the time view', () => {
  const lane = one(entry());
  const map = detailLines(lane, 'graph', NOW, 48, 0, {graphView: 'map', height: 40, mapLayout: 'tall'});
  assert.equal(lineText(map[map.length - 1] ?? []), 'map layout: auto  [tall]  wide');
  assert.ok((map[map.length - 1] ?? []).some((s) => s.text === '[tall]' && s.inverse && s.layout === 'tall'), 'the current choice is inverted');
  // an 11-column detail wraps it: every line fits
  for (const l of detailLines(lane, 'graph', NOW, 11, 0, {graphView: 'map', height: 40}).slice(-3)) assert.ok(lineText(l).length <= 11);
  assert.ok(mapLayoutLine('auto').some((s) => s.text === '[auto]' && s.inverse));
  const time = text(detailLines(lane, 'graph', NOW, 48, 0, {graphView: 'time', height: 40}));
  assert.doesNotMatch(time, /map layout:/);
});

test('map layout control: a click on each choice sets the layout and asks to save it; a click on the current one does nothing', () => {
  const lane = one(entry());
  const ctx = {...ctxFor(lane, 48, 36), now: NOW};
  const rows = 36;
  let s: PanelState = {...INITIAL, mode: 'detail', tab: 'graph', cursorId: 'L'};
  for (const layout of ['tall', 'wide', 'auto'] as const) {
    const lines = detailLines(lane, 'graph', NOW, 48, 0, {graphView: 'map', mapLayout: s.mapLayout, height: rows, station: s.station});
    const scroll = Math.max(0, lines.length - rows);
    s = {...s, detailScroll: scroll};
    const at = lines.length - 1;
    const col = lineText(lines[at] ?? []).indexOf(layout === s.mapLayout ? `[${layout}]` : layout) + 1;
    const [next, eff] = update(s, {type: 'click', line: 3 + at - scroll, col}, ctx);
    assert.equal(next.mapLayout, layout, `click on ${layout}`);
    assert.deepEqual(eff, {type: 'saveLayout', layout});
    const [same, none] = update(next, {type: 'click', line: 3 + at - scroll, col}, ctx);
    assert.equal(same.mapLayout, layout);
    assert.equal(none, null);
    s = next;
  }
});

test('map layout: saved and read back, the graph view kept beside it; missing, broken or invalid gives auto', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-ui-'));
  const path = uiStatePath({XDG_STATE_HOME: dir});
  assert.equal(readMapLayout(path), 'auto', 'missing');
  writeGraphView(path, 'time');
  writeMapLayout(path, 'wide');
  assert.equal(readMapLayout(path), 'wide');
  assert.equal(readGraphView(path), 'time', 'the view is kept');
  writeGraphView(path, 'map');
  assert.equal(readMapLayout(path), 'wide', 'the layout is kept');
  assert.deepEqual(JSON.parse(readFileSync(path, 'utf8')), {graph_view: 'map', map_layout: 'wide'});
  assert.deepEqual(readdirSync(join(dir, 'herdr-graph')), ['panel-ui.json'], 'no temporary file left');
  writeFileSync(path, '{"map_layout": "diagonal"}');
  assert.equal(readMapLayout(path), 'auto', 'invalid');
  writeFileSync(path, '{broken');
  assert.equal(readMapLayout(path), 'auto', 'broken');
  writeFileSync(path, '["wide"]');
  assert.equal(readMapLayout(path), 'auto', 'not an object');
});

// ---- the time view's label column and the times on the bars (hotfix: labels cut with … while the line had room) ----

const ciCheck = (name: string): Record<string, unknown> => ({name, state: 'COMPLETED', conclusion: 'SUCCESS', url: 'https://ci/x', started_at: t(12, 31), completed_at: '2026-12-01T12:41:04Z', created_at: null});
const shards = Array.from({length: 8}, (_, i) => `herdr-graph-engineering / shard ${i + 1} (ubuntu)`);

test('time view labels: the label column fits the longest label, full names at 80 and 120, distinct cut names at 40', () => {
  const short = one(entry({}, {}, {checks: [ciCheck('herdr-graph-engineering (ubuntu)'), ciCheck('herdr-graph-engineering (macos)'), ciCheck('validate')], checks_total: 3}));
  for (const width of [80, 120]) {
    const lines = timeLines(short, NOW, width).map(lineText);
    for (const l of lines) assert.ok(l.length <= width, `fits ${width}: "${l}"`);
    for (const name of ['herdr-graph-engineering (ubuntu)', 'herdr-graph-engineering (macos)', 'validate']) {
      const row = lines.filter((l) => l.includes(name));
      assert.equal(row.length, 1, `${width}: ${name} shows whole, on one row`);
      assert.match(row[0] ?? '', /✓ 10m 04s/, `${width}: ${name} has its time on its own row`);
    }
    assert.ok(!lines.some((l) => /^\s*✓ 10m 04s\s*$/.test(l)), `${width}: no time on a second line`);
  }
  const long = one(entry({}, {}, {checks: shards.map(ciCheck), checks_total: 8}));
  const wide = timeLines(long, NOW, 120).map(lineText);
  for (const name of shards) assert.equal(wide.filter((l) => l.includes(name) && /✓ 10m 04s/.test(l)).length, 1, `120: ${name} whole, with its time`);
  assert.doesNotMatch(wide.filter((l) => l.includes('shard')).join('\n'), /…/, '120: no check name is cut');
  for (const width of [80, 70]) {
    const rows = timeLines(long, NOW, width).map(lineText).filter((l) => /shard|…\d/.test(l));
    assert.equal(rows.length, 8, `${width}: one row a check`);
    const labels = rows.map((l) => l.slice(0, l.indexOf('█')).trim());
    assert.equal(new Set(labels).size, 8, `${width}: cut names stay distinct: ${labels.join(' | ')}`);
    for (const [i, l] of labels.entries()) assert.match(l, new RegExp(`${i + 1} \\(ubuntu\\)`), `${width}: the part that differs shows`);
  }
  // 40 columns: the check rows merge into one CI row; the node names still fit
  for (const l of timeLines(long, NOW, 40).map(lineText)) assert.ok(l.length <= 40, `fits 40: "${l}"`);
});

test('time view bars: they start right after the label column, stay aligned, and carry the time inside or just after the bar', () => {
  const lane = one(entry({}, {}, {checks: [ciCheck('herdr-graph-engineering (ubuntu)'), ciCheck('validate')], checks_total: 2}));
  for (const width of [40, 80, 120]) {
    const lines = timeLines(lane, NOW, width);
    const texts = lines.map(lineText);
    // plan ran first: its bar starts the axis, right after the label column
    const plan = texts.find((l) => /^\S plan /.test(l)) ?? '';
    // the label column is as wide as its longest label: the indented check name from 70 columns, else plan-review
    const longest = width >= 70 ? ' herdr-graph-engineering (ubuntu)'.length : 'plan-review'.length;
    assert.equal(plan.indexOf('█'), 2 + longest + 1, `${width}: no gap between the label column and the first bar: "${plan}"`);
    // one now column for every row: the bars share one axis
    const nows = texts.filter((l) => l.length === width && l.endsWith('│'));
    assert.ok(nows.length >= 5, `${width}: rows end at the now column`);
    // the time of impl's running bar sits inside it, in reverse video on the bar's colour
    const impl = lines.find((l) => /impl/.test(lineText(l))) ?? [];
    const onBar = impl.find((s) => s.inverse && /\d+h \d+m/.test(s.text));
    assert.ok(onBar, `${width}: impl's time is on its bar: "${lineText(impl)}"`);
    assert.equal(onBar?.color, 'blue', 'on the running bar colour');
  }
  // a check bar too short for its time: the time follows the bar end on the same row
  const row = lineText(timeLines(lane, NOW, 120).find((l) => /validate/.test(lineText(l))) ?? []);
  assert.match(row, /█+ ✓ 10m 04s|█[^│]*✓ 10m 04s/, `the time is on or just after the bar: "${row}"`);
});

// Hotfix: the engine writes status "starting" while a node's agent starts (lane.sh). The panel had
// no mark for it, so drawing that lane's map threw and ended the panel process on the click.
test('a node in "starting" draws as running, and an unknown node status draws as ?, in both maps', () => {
  const withStatus = (status: string): Lane => {
    const e = entry();
    return one({...e, nodes: (e['nodes'] as Record<string, unknown>[]).map((n) => (n['node'] === 'impl' ? {...n, status} : n))});
  };
  const starting = withStatus('starting');
  assert.equal(flowOf(starting, NOW).stations.find((s) => s.name === 'impl')?.status, 'now');
  assert.match(text(mapLines(starting, NOW, 48, 40)), /impl/, 'the tall map draws');
  assert.match(text(mapLines(starting, NOW, 124, 40)), /impl/, 'the wide map draws');
  const unknown = withStatus('owned');
  assert.equal(flowOf(unknown, NOW).stations.find((s) => s.name === 'impl')?.status, 'unknown');
  assert.match(text(mapLines(unknown, NOW, 48, 40)), /impl/, 'an unknown status never throws');
});

test('a step node shows its name and its run mode (task lanes, references/steps.md)', () => {
  const lane = one(entry({pattern_name: 'task', prs: [], nodes: [
    {node: 'survey', role: 'task-surveyor', plan: true, status: 'done', result: 'pass', needs: [], runs: [], runs_total: 0, loops: []},
    {node: 'download-models', role: 'step wait', mode: 'wait', status: 'running', needs: ['survey'], started_at: t(13), runs: [], runs_total: 0, loops: []},
    {node: 'test-queue', role: 'browser-validator', mode: 'agent', status: 'waiting', needs: ['download-models'], runs: [], runs_total: 0, loops: []}]}));
  const st = flowOf(lane, NOW).stations;
  assert.match(st.find((s) => s.id === 'download-models')?.label ?? '', /^wait\b/, 'the label starts with the run mode');
  assert.match(st.find((s) => s.id === 'test-queue')?.label ?? '', /^agent\b/);
  assert.equal(st.find((s) => s.id === 'survey')?.label ?? '', '', 'a node that is no step shows no mode');
  assert.match(text(mapLines(lane, NOW, 124, 40)), /download-models/, 'the map shows the step name');
});

test('a node whose agent is done but runs a background shell shows as running (background), not done', () => {
  const lane = one(entry({nodes: [
    {node: 'impl', role: 'implementer', status: 'running', needs: [], agent: 'claude-flow-impl', live: 'done', background: true, started_at: t(13), progress: 'working: background shell', runs: [], runs_total: 0, loops: []}]}));
  const f = flowOf(lane, NOW);
  assert.match(f.stations.find((s) => s.id === 'impl')?.label ?? '', /background/, 'the station says background');
  assert.match(f.now, /claude-flow-impl, running \(background\)/, 'the map now line');
  assert.doesNotMatch(f.now, /claude-flow-impl, done/);
  assert.match(nowText(lane), /claude-flow-impl running \(background\)/, 'the row now line');
});
