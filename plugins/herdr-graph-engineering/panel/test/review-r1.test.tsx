// Review round 1 of PR 1 (panel-ux-impl-review-20261202T024956.md): the identity of a [start]
// item in every command; one quiet-question rule; a live ask is its own reason; tabs and the
// action bar fit their width.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {applyAddressed, type Addressed} from '../src/model/addressed.js';
import {laneKey, waitsForUser} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows} from '../src/model/rows.js';
import {startMessage} from '../src/model/start-message.js';
import {actionButtons, tabSegments, targetAt} from '../src/model/targets-cells.js';
import type {Lane, OrchestratorNeed, Question, ViewSnapshot} from '../src/model/types.js';
import {answerPrompt} from '../src/source/effects.js';
import {DETAIL_TABS} from '../src/state/intent.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const q = (id: number, node: string, extra: Partial<Question> = {}): Question => ({id, node, kind: 'decision', asked_at: '2026-11-30T21:31:00Z', title: `Q${id}?`, text: `Question ${id}?`, ...extra});
const NOW = Date.parse(FIXTURE.now);

// ---- finding 1: the identity of the item in every read and write ----

test('the start message names every command with its session or repository', () => {
  const l: Lane = {...base, questions: [q(7, 'impl')]};
  const lq = startMessage({kind: 'lane-question', id: 7, lane: l, title: 'Q7?', text: 'Question 7?', since: null}, FIXTURE.now);
  assert.match(lq, /^check: lane\.sh item --repo \/work\/example-app --lane checkout-retry --id 7$/m);
  assert.match(lq, /^record: lane\.sh answer --repo \/work\/example-app --lane checkout-retry --id 7 --text "<the answer>"$/m);
  assert.match(lq, /^clear if stale: lane\.sh withdraw --repo \/work\/example-app --lane checkout-retry --id 7 --reason "stale: <why>"$/m);
  const sn = startMessage({kind: 'session-need', id: 1, session: 'other', title: 't', text: 't', since: null}, FIXTURE.now);
  assert.match(sn, /^check: session\.sh show --session other --json$/m);
  assert.match(sn, /^record: session\.sh del --session other --list needs --id 1$/m);
  const ln = startMessage({kind: 'lane-needs', id: null, lane: base, title: base.lane, text: 'x', since: null}, FIXTURE.now);
  assert.match(ln, /^check: lane\.sh item --repo \/work\/example-app --lane checkout-retry$/m);
  assert.match(ln, /^record: lane\.sh note --repo \/work\/example-app --lane checkout-retry --text "<the answer>"$/m);
  const spaced = startMessage({kind: 'lane-needs', id: null, lane: {...base, root: "/work/my app's"}, title: 'x', text: 'x', since: null}, FIXTURE.now);
  assert.match(spaced, /^check: lane\.sh item --repo '\/work\/my app'\\''s' --lane checkout-retry$/m, 'a path with a space or quote is quoted for the shell');
});

test('the answer prompt names the repository', () => {
  assert.match(answerPrompt({...base, questions: [q(7, 'impl')]}, {kind: 'question', id: 7}, 'Q7?', 'yes'), /lane\.sh answer --repo \/work\/example-app --lane checkout-retry --id 7 --text "<the answer>"/);
});

const NEEDS: OrchestratorNeed[] = [
  {session: 'graph', id: 1, title: 'Graph one', text: 'graph text', prompts: []},
  {session: 'other', id: 1, title: 'Other one', text: 'other text', prompts: [], orchestrator: 'other-main'},
];
const DUP_A: Lane = {...base, lane: 'dup', root: '/r1', repo: '/r1', owner: 'o1', questions: [q(1, 'impl', {title: 'In r1?'})], question_live: false};
const DUP_B: Lane = {...base, lane: 'dup', root: '/r2', repo: '/r2', owner: 'o2', questions: [q(1, 'impl', {title: 'In r2?'})], question_live: false};
const DUP: ViewSnapshot = {...FIXTURE, needs: NEEDS, lanes: [DUP_A, DUP_B]};

function ctxOf(snap: ViewSnapshot, state: PanelState = INITIAL, columns = 80): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, 40, state.mode, 0, state.zoom), needs: snap.needs, now: snap.now};
}

test('the same need id in two sessions, the same lane name in two repositories: [start] keeps each identity', () => {
  const ctx = ctxOf(DUP);
  const start = (pred: (r: (typeof ctx.rows)[number]) => boolean): string => {
    const row = ctx.rows.find(pred);
    assert.ok(row);
    const [, e] = update({...INITIAL, cursorId: row.id}, {type: 'start'}, ctx);
    assert.equal(e?.type, 'startItem');
    return e?.type === 'startItem' ? `${e.owner}\n${e.message}` : '';
  };
  const other = start((r) => r.kind === 'title' && r.title === 'Other one');
  assert.match(other, /^other-main\n/);
  assert.match(other, /--session other --list needs --id 1/);
  assert.doesNotMatch(other, /--session graph/);
  const r2 = start((r) => r.kind === 'title' && r.title === 'In r2?');
  assert.match(r2, /^o2\n/);
  assert.match(r2, /--repo \/r2 --lane dup --id 1/);
  assert.doesNotMatch(r2, /\/r1/);
});

// ---- finding 3: one quiet-question rule ----

test('waitsForUser: the engine\'s waits flag decides; without it the same rule as the engine', () => {
  for (const kind of ['close', 'advice', 'cleanup', 'merged-early']) assert.equal(waitsForUser(q(1, '', {kind})), false, kind);
  assert.equal(waitsForUser(q(1, '', {kind: '', text: 'Cleanup the worktree?'})), false, 'a legacy cleanup question');
  assert.equal(waitsForUser(q(1, '', {kind: 'human'})), true);
  assert.equal(waitsForUser(q(1, '', {afk: true})), false);
  assert.equal(waitsForUser(q(1, '', {kind: 'human', waits: false})), false, 'the engine says no');
  assert.equal(waitsForUser(q(1, '', {kind: 'advice', waits: true})), true, 'the engine says yes');
});

// ---- finding 4: a live ask is its own reason ----

const key = (l: Lane, id: number): string => `lane-question:${laneKey(l)}:${id}`;
const sent = (...keys: string[]): Addressed => new Map(keys.map((k) => [k, {at: NOW - 5000, how: 'answered'}]));
const shown = (l: Lane, map: Addressed): Lane | undefined => applyAddressed({...FIXTURE, lanes: [l]}, map, NOW).lanes[0];
const CR: Lane = {...base, base_section: 'working', question_live: false, questions: [q(7, 'impl')]};

test('a live ask on the same node keeps the lane in NEEDS YOU', () => {
  const l: Lane = {...CR, asks: [{node: 'impl', agent: 'claude-checkout-retry-impl', text: 'Retry or fail?'}]};
  const s = shown(l, sent(key(l, 7)));
  assert.deepEqual(s?.questions, []);
  assert.equal(s?.section, 'needs');
  assert.deepEqual(s?.asks, l.asks);
});

test('a live ask on another node keeps it too', () => {
  const l: Lane = {...CR, asks: [{node: 'tests', agent: 'claude-x-tests', text: 'Which env?'}]};
  assert.equal(shown(l, sent(key(l, 7)))?.section, 'needs');
});

test('an old view without asks: question_live keeps it, and stays set', () => {
  const l: Lane = {...CR, question_live: true};
  const s = shown(l, sent(key(l, 7)));
  assert.equal(s?.section, 'needs');
  assert.equal(s?.question_live, true);
});

test('the node\'s agent blocked on screen is a live request: it keeps the lane', () => {
  const l: Lane = {...CR, nodes: CR.nodes.map((n) => (n.node === 'impl' ? {...n, status: 'running', live: 'blocked'} : n))};
  assert.equal(shown(l, sent(key(l, 7)))?.section, 'needs');
});

test('several recorded questions, all answered, no live ask: the lane moves', () => {
  const l: Lane = {...CR, questions: [q(7, 'impl'), q(8, 'impl')], nodes: CR.nodes.map((n) => (n.node === 'impl' ? {...n, status: 'blocked', live: ''} : n))};
  assert.equal(shown(l, sent(key(l, 7)))?.section, 'needs', 'one of two answered');
  assert.equal(shown(l, sent(key(l, 7), key(l, 8)))?.section, 'working', 'both answered');
});

// ---- finding 5: tabs and actions fit their width ----

const BIG: Lane = {...CR, section: 'done', recent: Array.from({length: 123}, (_, i) => `2026-11-30T21:${String(i % 60).padStart(2, '0')}:00Z line ${i}`),
  nodes: CR.nodes.map((n, i) => ({...n, ref: `reports/r${i}.md`})), prs: CR.prs.length ? CR.prs : FIXTURE.lanes.flatMap((x) => x.prs).slice(0, 1)};

test('the tab bar fits its width with every tab reachable, around the threshold and with large badges', () => {
  for (const lane of [CR, BIG]) {
    for (let width = 14; width <= 60; width += 1) {
      for (const tab of DETAIL_TABS) {
        const segs = tabSegments(lane, tab, width);
        const cells = segs.reduce((n, s) => n + s.text.length, 0);
        assert.ok(cells <= width, `${lane.lane} ${tab} at ${width}: ${cells} cells: ${segs.map((s) => s.text).join('|')}`);
        assert.deepEqual(DETAIL_TABS.filter((t) => segs.some((s) => s.tab === t)), [...DETAIL_TABS], `every tab at ${width}`);
      }
    }
  }
  const full = tabSegments(CR, 'graph', 80).map((s) => s.text);
  assert.deepEqual(full.slice(0, 1), [' 1 graph● '], 'the full bar when it fits');
});

test('the action bar fits its width with key and word on every button, dropping whole buttons from the right; a click reaches each', () => {
  const k = laneKey(BIG);
  const pending = new Map([[`focus:${k}`, 'focusAgent']]);
  const outcomes = new Map([[`open:${BIG.prs[0]?.url ?? ''}`, {ok: false, message: 'x'}]]);
  const all = actionButtons(BIG, true, new Map(), new Map(), 200).map((b) => b.intent.type);
  assert.deepEqual(all, ['answer', 'goTo', 'openPr', 'close', 'zoom']);
  const full = actionButtons(BIG, true, pending, outcomes).map((b) => b.text);
  for (let width = 0; width <= 100; width += 1) {
    const buttons = actionButtons(BIG, true, pending, outcomes, width);
    const cells = buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);
    assert.ok(cells <= width, `at ${width}: ${buttons.map((b) => b.text).join(' ')}`);
    for (const b of buttons) assert.match(b.text, /^\[\S+ \S/, `key and word at ${width}: ${b.text}`);
    assert.deepEqual(buttons.map((b) => b.text), full.slice(0, buttons.length), `whole buttons drop from the right at ${width}`);
    const next = full[buttons.length];
    if (next) assert.ok(cells + 1 + next.length > width, `the next whole button does not fit at ${width}`);
  }
  const s: PanelState = {...INITIAL, mode: 'detail', cursorId: `L${k}`};
  const ctx = ctxOf({...FIXTURE, lanes: [BIG]}, s, 40);
  const d = ctx.layout.detail;
  assert.ok(d);
  let x = d.left;
  for (const b of actionButtons(BIG, true, new Map(), new Map(), d.width)) {
    assert.equal(targetAt(s, {layout: ctx.layout, lane: BIG}, d.top + d.height - 1, x)?.intent.type, b.intent.type, b.text);
    x += b.text.length + 1;
  }
});
