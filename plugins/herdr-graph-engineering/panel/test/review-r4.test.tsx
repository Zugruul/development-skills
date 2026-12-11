// Review round 4 of PR 1 (panel-ux-impl-review-r4.md): the answer message says which kind of
// request it answers and the orchestrator's instructions match each kind; a live ask carries a
// generation, so a new ask of the same agent is never hidden by an older addressed one; the live
// stale check reads the lane file and view.json only (lane.sh item), never drift.sh or a tick.
import assert from 'node:assert/strict';
import {readFileSync, realpathSync} from 'node:fs';
import {test} from 'node:test';
import {addressedKey, applyAddressed, reconcile} from '../src/model/addressed.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {askGen, openRequests, refKey, type RequestRef} from '../src/model/requests.js';
import {buildRows} from '../src/model/rows.js';
import {startMessage} from '../src/model/start-message.js';
import type {Lane, LiveAsk, ViewSnapshot} from '../src/model/types.js';
import {answerPrompt} from '../src/source/effects.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, settle, update, type Context, type Effect} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {panelLayout} from '../src/model/layout.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const NOW = Date.parse(FIXTURE.now);

function laneWith(asks: LiveAsk[], recorded = false): Lane {
  return {...base, section: 'needs', base_section: 'working', manual: false, attention: [], asks,
    questions: recorded ? [{id: 7, node: 'impl', kind: 'decision', asked_at: null, title: 'Retry?', text: 'Retry or fail the capture?'}] : [],
    question: recorded ? 'Retry or fail the capture?' : asks.map((a) => `${a.node} (${a.agent}) asks: ${a.text}`).join('; '),
    question_live: !recorded && asks.length > 0,
    nodes: base.nodes.map((n) => ({...n, status: n.status === 'blocked' ? 'waiting' : n.status, live: ''}))};
}
const snapOf = (l: Lane): ViewSnapshot => ({...FIXTURE, needs: [], lanes: [l]});
function ctxOf(snap: ViewSnapshot): Context {
  const rows = buildRows(snap, {flipped: INITIAL.flipped, allClosed: INITIAL.allClosed, filter: INITIAL.filter, width: 118});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(120, 60, INITIAL.mode), needs: snap.needs, now: snap.now};
}
/** Answer the lane's live ask of node/agent and settle it as exited 0. */
function answerLive(l: Lane): Effect {
  const ctx = ctxOf(snapOf(l));
  const row = ctx.rows.find((r) => r.kind === 'title' && r.ref?.kind === 'live');
  const [opened] = update({...INITIAL, cursorId: row?.id ?? null}, {type: 'answer'}, ctx);
  const [, send] = update({...opened, popup: opened.popup?.kind === 'answer' ? {...opened.popup, draft: '8080'} : null}, {type: 'submit'}, ctx);
  assert.equal(send?.type, 'sendAnswer');
  return send as Effect;
}

// ---- 1. the answer message names its kind; the receiving instructions match each kind ----

const REPO = '/repo/x';
const lane1 = {...laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?', gen: 'g1'}], true), root: REPO};
const VARIANTS: {kind: string; ref: RequestRef; title: string; lane: Lane}[] = [
  {kind: 'recorded', ref: {kind: 'question', id: 7}, title: 'Retry?', lane: lane1},
  {kind: 'live', ref: {kind: 'live', node: 'impl', agent: 'claude-impl', gen: 'g1'}, title: 'Which port?', lane: lane1},
  {kind: 'legacy', ref: {kind: 'line'}, title: 'Old line?', lane: {...lane1, questions: [], asks: undefined, question: 'impl asks: Old line?', question_live: true}},
];
// the plugin folder: through node_modules, which a copied panel (tests/section-panel-ink.sh) links to the real one
const DOCS = new URL('../../', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`);
const SKILL = readFileSync(new URL('skills/orchestrate/SKILL.md', DOCS), 'utf8');
const START = readFileSync(new URL('references/start-item.md', DOCS), 'utf8');
/** The receiver's rules: one bullet per answer kind, "- `Answer for lane <lane>, ...`: what to do". */
const rules = [...START.matchAll(/^- `(Answer for lane <lane>, [^`]+)`[^\n]*: (.*)$/gm)].map((m) => ({label: m[1] ?? '', todo: m[2] ?? ''}));
const asPattern = (label: string): RegExp => new RegExp(`^${label.split(/<[^>]+>/).map((s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('\\S+')}`);

test('answer contract: each kind has its own message start, and exactly one receiver rule matches it', () => {
  assert.equal(rules.length, 3, `start-item.md lists 3 answer kinds: ${JSON.stringify(rules)}`);
  for (const v of VARIANTS) {
    const prompt = answerPrompt(v.lane, v.ref, v.title, '8080');
    const hit = rules.filter((r) => asPattern(r.label).test(prompt));
    assert.equal(hit.length, 1, `${v.kind}: one rule matches "${prompt}"`);
    const rule = hit[0]?.todo ?? '';
    if (v.kind === 'recorded') {
      assert.match(prompt, /^Answer for lane checkout-retry, recorded question 7 /);
      assert.ok(prompt.includes(`lane.sh answer --repo ${REPO} --lane checkout-retry --id 7`), prompt);
      assert.ok(rule.includes('lane.sh answer --repo <root> --lane <lane> --id <id>'), rule);
    } else {
      // a live ask or a legacy item is no recorded question: never lane.sh answer
      assert.doesNotMatch(prompt, /lane\.sh answer --/);
      assert.ok(prompt.includes(`lane.sh note --repo ${REPO} --lane checkout-retry`), prompt);
      assert.match(rule, /never `lane\.sh answer`/);
      assert.ok(rule.includes('lane.sh note --repo <root> --lane <lane>'), rule);
    }
    if (v.kind === 'live') {
      assert.match(prompt, /^Answer for lane checkout-retry, live ask of node impl, agent claude-impl, ask g1 /);
      assert.ok(prompt.includes('herdr agent prompt claude-impl'), prompt);
      assert.ok(rule.includes('--node <node>') && rule.includes('that agent only'), rule);
    }
    if (v.kind === 'legacy') assert.match(prompt, /^Answer for lane checkout-retry, legacy item /);
  }
});

test('answer contract: the orchestrate skill sends lane.sh answer only for a recorded question', () => {
  const line = SKILL.split('\n').find((l) => l.includes('An answer typed in the panel')) ?? '';
  assert.ok(line, 'SKILL.md names panel answers');
  assert.ok(line.includes('recorded question <id>') && line.includes('lane.sh answer --id <id>'), line);
  assert.ok(line.includes('live ask') && line.includes('legacy item'), line);
  assert.doesNotMatch(line, /`Answer for lane <lane>`: record it \(`lane\.sh answer`\) before any other step/);
  assert.ok(Buffer.byteLength(SKILL) < 25_000, `SKILL.md is ${Buffer.byteLength(SKILL)} bytes`);
});

// ---- 2. a live ask carries a generation ----

test('generation: the view gives it; an older view without one gets a hash of the ask text', () => {
  assert.equal(askGen({node: 'impl', agent: 'a', text: 'Which port?', gen: 'v7'}), 'v7');
  const h1 = askGen({node: 'impl', agent: 'a', text: 'Which port?'});
  assert.equal(h1, askGen({node: 'impl', agent: 'a', text: 'Which port?'}), 'stable');
  assert.notEqual(h1, askGen({node: 'impl', agent: 'a', text: 'May I delete the data?'}), 'another text, another generation');
  const l = laneWith([{node: 'impl', agent: 'a', text: 'Which port?', gen: 'v7'}]);
  assert.deepEqual(openRequests(l).map((r) => refKey(r.ref)), ['live:impl:a:v7']);
});

test('generation: a new ask of the same node and agent shows at once, with no snapshot between', () => {
  const first = laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?', gen: 'g1'}]);
  const send = answerLive(first);
  const after = settle(INITIAL, send, {ok: true, message: 'sent'}, NOW);
  // the old ask is hidden while it shows
  assert.equal(openRequests(applyAddressed(snapOf(first), after.addressed, NOW).lanes[0] as Lane).length, 0);
  // the next snapshot already carries the agent's next ask: same node, same agent, a new generation
  const next = snapOf(laneWith([{node: 'impl', agent: 'claude-impl', text: 'May I delete the data?', gen: 'g2'}]));
  const kept = reconcile(after.addressed, next);
  assert.equal(kept.has(addressedKey(send) ?? '-'), false, 'the old entry goes once its generation is gone');
  for (const map of [after.addressed, kept]) {
    const shown = applyAddressed(next, map, NOW).lanes[0] as Lane;
    assert.deepEqual(openRequests(shown).map((r) => r.text), ['May I delete the data?']);
    assert.equal(shown.section, 'needs');
  }
});

test('generation: the same text asked again (a new turn: a new generation) shows again; the same generation stays hidden', () => {
  const first = laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?', gen: 'g1'}]);
  const after = settle(INITIAL, answerLive(first), {ok: true, message: 'sent'}, NOW);
  const same = applyAddressed(snapOf(first), after.addressed, NOW).lanes[0] as Lane;
  assert.equal(openRequests(same).length, 0);
  const again = applyAddressed(snapOf(laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?', gen: 'g9'}])), after.addressed, NOW).lanes[0] as Lane;
  assert.equal(openRequests(again).length, 1);
});

test('generation: an older view (no gen) keys the ask by its text, so a new text is a new ask', () => {
  const first = laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?'}]);
  const after = settle(INITIAL, answerLive(first), {ok: true, message: 'sent'}, NOW);
  const next = applyAddressed(snapOf(laneWith([{node: 'impl', agent: 'claude-impl', text: 'May I delete the data?'}])), after.addressed, NOW).lanes[0] as Lane;
  assert.deepEqual(openRequests(next).map((r) => r.text), ['May I delete the data?']);
});

// ---- 3. the live stale check: lane.sh item on the lane file and view.json, no drift.sh, no tick ----

test('start: a live ask is checked with lane.sh item --node --agent --gen, never drift.sh; its id names the generation', () => {
  const l = {...laneWith([{node: 'impl', agent: 'claude-impl', text: 'Which port?', gen: 'g1'}]), root: REPO};
  const msg = startMessage({kind: 'live-ask', id: null, node: 'impl', agent: 'claude-impl', gen: 'g1', lane: l, title: 'Which port?', text: 'Which port?', since: null}, FIXTURE.now);
  assert.match(msg, /^id: node impl, agent claude-impl, ask g1$/m);
  assert.match(msg, new RegExp(`^check: lane\\.sh item --repo ${REPO} --lane checkout-retry --node impl --agent claude-impl --gen g1$`, 'm'));
  assert.doesNotMatch(msg, /drift\.sh|status\.sh|engine\.sh/);
  const needs = startMessage({kind: 'lane-needs', id: null, lane: l, title: 'x', text: 'x', since: null}, FIXTURE.now);
  assert.doesNotMatch(needs, /drift\.sh|status\.sh|engine\.sh/);
});
