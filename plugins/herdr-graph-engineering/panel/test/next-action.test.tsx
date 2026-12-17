// Which lanes have a card, and what the user can do on it (model/lane-next.ts). Only a lane the user can act on has
// one: its first button resolves it or hands it to the orchestrator ([fix], [approve merge], [mark ready]). A lane
// where the engine, CI, an agent or the orchestrator acts next stays in the list only.
// [dismiss] hides a card until what it is about changes; it changes nothing in the lane.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {applyAddressed, reconcile} from '../src/model/addressed.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {cardId, nobody} from '../src/model/lane-next.js';
import {splitWidth} from '../src/model/layout.js';
import {fitButtons} from '../src/model/next-move-cells.js';
import {moveButtons, moves, type Move} from '../src/model/next-move.js';
import {reasonOf} from '../src/model/reason.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {GraphNode, Lane, PullRequest, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {parseView} from '../src/source/parse-view.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as FOLDED, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {createStore} from '../src/state/store.js';
import type {Effect} from '../src/state/update.js';

const INITIAL: PanelState = {...FOLDED, needsOpen: true, cardOpen: true};
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const {flow: baseFlow, ...bare} = base;
const mk = (section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...bare, lane: 'a', root: '/work/app', owner: 'graph', section, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, gh: null, state_since: '2026-11-30T12:00:00Z', closed: null, waiting_merge: '', next_step: null, finish: null, manual: false, ...extra,
});
const node = (name: string, status: GraphNode['status'], extra: Partial<GraphNode> = {}): GraphNode => ({...(base.nodes[0] as GraphNode), node: name, status, ref: '', role: '', live: '', runs_total: 1, loops: [], started_at: null, ended_at: null, gate: null, ...extra});
const bad = (name: string) => ({name, status: 'COMPLETED', conclusion: 'FAILURE', detailsUrl: `https://ci.example/${name}`});
const pr = (extra: Partial<PullRequest> = {}): PullRequest => ({number: 963, url: 'https://github.com/example/app/pull/963', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: [], headRefOid: 'abc1234567', ...extra});
const snapOf = (...lanes: Lane[]): ViewSnapshot => ({...FIXTURE, needs: [], lanes});
const one = (l: Lane): Move => moves(snapOf(l), '')[0] as Move;
const NO_MARKS = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};
const texts = (l: Lane): string[] => moveButtons(one(l), NO_MARKS).map((b) => b.text);
const post = (station: string, waits_for: string): Partial<Lane> => ({prs: [pr()], next_step: {station, kind: 'post', waits_for}});
const land = (station: string, waits: string, extra: Partial<Lane> = {}): Lane => mk('landable', {...post(station, waits), ...extra});
const ctxOf = (s: PanelState, snap: ViewSnapshot, columns = 100, paneRows = 40) =>
  contextFor(s, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows, listWidth: splitWidth(columns).list, rowsFor: createRowsCache()});
const cardText = (s: PanelState, snap: ViewSnapshot, columns = 100, paneRows = 40): string[] => ctxOf(s, snap, columns, paneRows).card.lines.map((l) => l.map((x) => x.text).join(''));
const RECENT = '2026-11-30T21:40:00Z';
const LONG_AGO = '2026-11-30T12:00:00Z';
const NOPR = 'a pull request of the lane (lane.sh set --key pr)';
const failing = mk('reviewing', {prs: [pr({checks: [bad('lint'), bad('build')]})]});

// the user's example: failed checks that the orchestrator handles now
test('failed checks that somebody handles: no card and no place in the counter; the lane stays in the list', () => {
  const fresh = {...failing, state_since: RECENT};
  const waits = land('merge', 'you: auto-merge is off', {lane: 'b'});
  assert.deepEqual(moves(snapOf(fresh), ''), []);
  assert.deepEqual(cardText(INITIAL, snapOf(fresh)), ['✓ nothing needs you · 1 lane goes on: a']);
  assert.match(cardText(INITIAL, snapOf(fresh, waits))[0] ?? '', /1 of 1/);
  const row = ctxOf({...INITIAL, flipped: new Set([laneKey(fresh)])}, snapOf(fresh)).rows.filter((r) => r.kind === 'lane' || r.kind === 'pr');
  assert.ok(row.some((r) => r.kind === 'lane' && r.lane.lane === 'a') && row.some((r) => r.kind === 'pr' && /fail/.test(r.label)), 'in the list, with its state');
});

test('nobody handles a problem: no agent works, and no sign of work for longer than the stuck limit', () => {
  const card = (extra: Partial<Lane>): boolean => moves(snapOf({...failing, ...extra}), '').length === 1;
  assert.ok(card({}));
  assert.ok(!card({recent: [`${RECENT} note by graph: the fix is on its way`]}), 'a line of the history');
  assert.ok(!card({nodes: [node('impl', 'done', {started_at: LONG_AGO, ended_at: RECENT})]}), 'a run that ended now');
  assert.ok(!card({nodes: [node('impl', 'running', {live: 'working', started_at: LONG_AGO, ended_at: null})]}), 'an agent works');
  assert.ok(card({nodes: [node('impl', 'running', {live: 'idle', started_at: LONG_AGO, ended_at: null})]}), 'an idle agent does not');
  assert.ok(!card({prs: [pr({checks: [{...bad('lint'), completedAt: RECENT}]})]}), 'the check failed now');
  assert.ok(!card({stuck_after: 86_400}), 'the limit of the view counts');
});

test('the card of failed checks: its first button hands them to the orchestrator', () => {
  assert.equal(texts(failing)[0], '[fix]');
  assert.match(reasonOf(one(failing)).text, /^Pull request #963 has failed checks\./);
});

test('the card of a finished lane with no pull request: a first button, and no internal command', () => {
  const l = mk('landable', {next_step: {station: 'pr', kind: 'post', waits_for: NOPR}});
  assert.equal(texts(l)[0], '[fix]');
  assert.doesNotMatch(cardText(INITIAL, snapOf(l)).join(' '), /lane\.sh|--key/);
});

// every state of a lane: the first button and the Reason of its card; ENGINE: never a card
const FIX = '[fix]';
const ENGINE = 'no card';
const auto = (on: boolean): Partial<Lane> => ({flow: {states: [], states_total: 0, post: {...(baseFlow?.post ?? {}), merge: {auto: on, waits: ''}} as never}});
const MANUAL = '‼ needs manual intervention: review finished-pass unhandled after two reminders; the orchestrator acts';
const STATES: readonly (readonly [string, Lane, string, RegExp])[] = [
  ['a failed step', mk('working', {nodes: [node('tests', 'failed')]}), FIX, /^The tests step failed\./],
  ['failed checks, the implementer runs', {...failing, nodes: [node('impl', 'running', {role: 'implementer', live: 'working'})]}, ENGINE, /./],
  ['failed checks, a reviewer runs', {...failing, nodes: [node('review', 'running', {role: 'reviewer', live: 'working'})]}, ENGINE, /./],
  ['no pull request', mk('landable', {next_step: {station: 'pr', kind: 'post', waits_for: NOPR}}), FIX, /no pull request/],
  ['re-opened work with no pull request', land('pr', 'a new pull request of the re-opened work (PR 4 is merged)'), FIX, /no pull request/],
  ['unknown facts', land('pr', 'PR facts unknown: HTTP 502'), FIX, /GitHub/],
  ['a closed pull request', land('pr', 'the pull request is CLOSED'), FIX, /closed and not merged/],
  ['stale facts', land('merge', 'the merge check', {gh: {fetched_at: null, ok_at: null, stale_since: '2026-12-11T09:00:00Z', backoff_until: null, error: 'x'}}), FIX, /GitHub.*old/],
  ['a conflict', land('merge', 'you: auto-merge is off', {conflict: true}), FIX, /merge conflict/],
  ['a conflict that the merge check found', land('merge', 'the pull request has a conflict'), FIX, /merge conflict/],
  ['requested changes', land('reviews', 'changes requested'), FIX, /asked for changes/],
  ['a required review', land('reviews', 'a required review'), FIX, /review/],
  ['a failed check past the ones read', land('ci', 'failed (a check past the ones read)'), FIX, /failed checks/],
  ['CI state unknown', land('ci', 'CI state unknown: 3 checks read, no total and no rollup state'), FIX, /GitHub/],
  ['CI runs', land('ci', '2 running'), ENGINE, /./],
  ['the user approves the merge', land('merge', 'you: auto-merge is off'), '[approve merge]', /You must approve the merge/],
  ['a version bump with auto-merge off', land('bump', 'plugin x: the version is not set', auto(false)), '[approve merge]', /You must approve the merge/],
  ['a version bump with auto-merge on', land('bump', 'plugin x: the version is not set', auto(true)), ENGINE, /./],
  ['the user marks it ready', land('ready', 'you: mark it ready'), '[mark ready]', /draft/],
  ['the engine marks it ready', land('ready', 'the engine marks it ready'), ENGINE, /./],
  ['the merge queue', land('queue', 'place 2/3'), ENGINE, /./],
  ['the engine merges', land('merge', 'ready to merge'), ENGINE, /./],
  ['the merge check is due', land('merge', 'not checked yet (merge.sh check)'), ENGINE, /./],
  ['the merge check refused', land('merge', 'an ask is not met: ask 2: docs'), FIX, /part of the request is not done/],
  ['an unknown refusal', land('merge', 'branch feat/a is not in /work/app'), FIX, /merge check found a problem/],
  ['a graph step runs', mk('landable', {next_step: {station: 'docs', kind: 'node', waits_for: 'runs'}}), ENGINE, /./],
  ['a graph step waits for a person', mk('landable', {next_step: {station: 'look', kind: 'node', waits_for: 'you'}}), FIX, /look step waits for your decision/],
  ['the lane ends at its pull request', land('done', 'the definition ends at the pull request (ready)'), ENGINE, /./],
  ['nothing recorded', mk('landable'), FIX, /not recorded/],
  ['merged', mk('merged', {finish: {by: 'user', why: 'auto-done off'}}), '[move to DONE]', /move it to DONE/],
  ['done', mk('done', {finish: {by: 'user', why: 'auto-close (lane), but agent entries not confirmed'}}), '[move to CLOSED]', /move it to CLOSED/],
  ['needs you, a blocked step', mk('needs', {nodes: [node('impl', 'blocked')]}), '[start]', /waits for you/],
  ['needs you, no question', mk('needs', {manual: true, attention: [MANUAL]}), '[start]', /not recorded yet\. Nobody works on it\. Press start/],
];

// the states where the user acts next: their card does not wait for the stuck limit
const USER = /approves|marks it ready$|version bump with auto-merge off|for a person|^merged|^done|blocked step/;

test('every state: a card only where the user can act, with an action and no internal word', () => {
  for (const [name, l, act, says] of STATES) {
    const ms = moves(snapOf(l), '');
    if (act === ENGINE) { assert.equal(ms.length, 0, `${name}: no card`); continue; }
    const m = ms[0];
    assert.ok(m, `${name}: a card`);
    const r = reasonOf(m).text;
    assert.match(r, says, name);
    assert.ok(r.split(/(?<=[.!?])\s/).length <= 3, `${name}: ${r}`);
    assert.doesNotMatch(r, /lane\.sh|merge\.sh|--\w|\bPR facts\b|entries|rollup|do not need to do/, `${name}: ${r}`);
    const b = moveButtons(m, NO_MARKS);
    assert.equal(b[0]?.text, act, name);
    assert.equal(b.at(-1)?.text, '[dismiss]', name);
    const user = USER.test(name) && !name.startsWith('the engine');
    assert.equal(moves(snapOf({...l, state_since: RECENT}), '').length, user ? 1 : 0, `${name}: ${user ? 'the user acts: at once' : 'the orchestrator acts first'}`);
    assert.equal(r.includes('Nobody works on it.'), !user, name);
  }
});

test('failed checks while ignore-ci is on: no card, or the card of what the lane really waits for', () => {
  const ignored = {...failing, ci_ignored: true};
  assert.equal(moves(snapOf(ignored), '').length, 0, 'a lane in review: no card');
  const l = {...ignored, section: 'landable' as const, next_step: {station: 'merge', kind: 'post' as const, waits_for: 'ready to merge (CI skipped: lint (ignore-ci))'}};
  assert.equal(moves(snapOf(l), '').length, 0, 'the engine merges it next: no card');
  const mine = {...l, next_step: {station: 'merge', kind: 'post' as const, waits_for: 'you: auto-merge is off'}};
  assert.equal(reasonOf(one(mine)).text, 'The failed checks are ignored. Auto-merge is off. You must approve the merge.');
});

const press = (l: Lane, act: 'fix' | 'approve' | 'dismiss'): Intent => ({type: 'card', move: one(l).ref, act});

test('[fix] sends one complete message; the button then waits, and a second press sends nothing', async () => {
  const snap = snapOf(failing);
  const sent: Effect[] = [];
  const store = createStore(INITIAL, (s) => ctxOf(s, snap), {run: async (e) => { sent.push(e); return {ok: true, message: 'sent'}; }}, undefined, {update, markMs: 0});
  store.dispatch(press(failing, 'fix'));
  assert.match(cardText(store.getState(), snap).join('\n'), /\[fix …\]/);
  store.dispatch(press(failing, 'fix'));
  await store.settled();
  await new Promise((r) => { setTimeout(r, 5); });
  assert.match(cardText(store.getState(), snap).join('\n'), /▌ \[waiting\]/);
  assert.match(cardText(store.getState(), snap).join(' '), /Pull request #963 has failed checks\. The orchestrator has it\./);
  assert.doesNotMatch(cardText(store.getState(), snap).join(' '), /Press fix/);
  store.dispatch(press(failing, 'fix'));
  assert.equal(sent.length, 1);
  const e = sent[0] as Extract<Effect, {type: 'startItem'}>;
  assert.equal(e.owner, 'graph');
  for (const part of ['item: lane-next', 'id: failed-checks', 'wanted: fix', 'failed checks: build (https://ci.example/build), lint (https://ci.example/lint)',
    'link: https://github.com/example/app/pull/963', 'check: lane.sh show --repo /work/app --lane a']) assert.ok(e.message.includes(part), `${part}\n${e.message}`);
  // a new head with failed checks is a new problem: the button acts again
  store.reconcile(snapOf({...failing, prs: [pr({headRefOid: 'fff', checks: [bad('lint')]})]}));
  assert.equal(store.getState().handed.size, 0);
});

test('[start] of a NEEDS YOU lane with no question waits the same way', async () => {
  const l = mk('needs', {manual: true, attention: [MANUAL]});
  const snap = snapOf(l);
  let sent = 0;
  const store = createStore(INITIAL, (s) => ctxOf(s, snap), {run: async () => { sent++; return {ok: true, message: 'sent'}; }}, undefined, {update, markMs: 0});
  store.dispatch({type: 'card', move: one(l).ref, act: 'start'});
  await store.settled();
  await new Promise((r) => { setTimeout(r, 5); });
  assert.match(cardText(store.getState(), snap).join(' '), /not recorded yet\. The orchestrator has it\. .*\[waiting\]/);
  store.dispatch({type: 'card', move: one(l).ref, act: 'start'});
  assert.equal(sent, 1);
});

test('a hand-over that failed does not wait: the button acts again', async () => {
  const snap = snapOf(failing);
  const store = createStore(INITIAL, (s) => ctxOf(s, snap), {run: async () => ({ok: false, message: 'no'})}, undefined, {update});
  store.dispatch(press(failing, 'fix'));
  await store.settled();
  assert.match(cardText(store.getState(), snap).join('\n'), /\[fix ✗\]/);
});

test('[approve merge] needs two presses and goes to the orchestrator, never to a merge from the panel', () => {
  const l = land('merge', 'you: auto-merge is off');
  const snap = snapOf(l);
  const [armed, none] = update(INITIAL, press(l, 'approve'), ctxOf(INITIAL, snap));
  assert.equal(none, null);
  assert.match(cardText(armed, snap).join('\n'), /▌ \[confirm\?\]/);
  const [, e] = update(armed, press(l, 'approve'), ctxOf(armed, snap));
  assert.equal(e?.type, 'startItem');
  assert.match(e?.type === 'startItem' ? e.message : '', /wanted: merge[\s\S]*head: abc1234567/);
});

test('keys: s on a row of the lane does the first button, i twice dismisses the card', () => {
  const snap = snapOf(failing);
  const on: PanelState = {...INITIAL, cursorId: `L${laneKey(failing)}`};
  assert.match(cardText(on, snap).join('\n'), /\[s fix\]/);
  assert.equal(update(on, {type: 'start'}, ctxOf(on, snap))[1]?.type, 'startItem');
  const i = keyToIntent('i', {} as never, 'list') as Intent;
  const [armed] = update(on, i, ctxOf(on, snap));
  assert.equal(armed.cardArmed?.act, 'dismiss');
  const [, e] = update(armed, i, ctxOf(armed, snap));
  assert.equal(e?.type === 'dismiss' ? e.target.kind : '', 'card');
  const l = land('merge', 'you: auto-merge is off');
  const s0: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`};
  const [s1, e1] = update(s0, {type: 'start'}, ctxOf(s0, snapOf(l)));
  assert.equal(e1, null);
  assert.equal(update(s1, {type: 'start'}, ctxOf(s1, snapOf(l)))[1]?.type, 'startItem');
});

test('[dismiss] hides the card and its place in the counter, until what it is about changes', () => {
  for (const [name, l] of STATES) {
    const other = {...failing, lane: 'b'};
    const hidden = {...l, dismissed_cards: [cardId(l) as string]};
    if (moves(snapOf(l), '').length === 0) continue; // no card to dismiss
    const ms = moves(snapOf(hidden, other), '');
    assert.deepEqual(ms.map((m) => m.lane?.lane), ['b'], name);
    const ctx = ctxOf(INITIAL, snapOf(hidden));
    assert.ok(ctx.rows.some((r) => r.kind === 'header' && r.section === l.section), `${name}: the lane stays in its section`);
  }
});

test('the identity: time is no change; a new run, a new head or another failed check is one', () => {
  const step = mk('working', {nodes: [node('tests', 'failed')]});
  assert.notEqual(cardId(step), cardId({...step, nodes: [node('tests', 'failed', {runs_total: 2})]}));
  assert.equal(cardId(step), cardId({...step, state_since: '2026-12-12T00:00:00Z'}));
  assert.equal(cardId(failing), cardId({...failing, prs: [pr({checks: [bad('build'), bad('lint')]})]}), 'the order of the checks is no change');
  assert.notEqual(cardId(failing), cardId({...failing, prs: [pr({checks: [bad('lint')]})]}));
  assert.notEqual(cardId(failing), cardId({...failing, prs: [pr({headRefOid: 'new', checks: [bad('lint'), bad('build')]})]}));
  const stuck = (age: string): Lane => mk('needs', {manual: true, attention: [`stuck: 2 rounds, ${age} in flight; last cause: none recorded`, '‼ needs manual intervention: impl gone unhandled after two reminders; you act']});
  assert.equal(cardId(stuck('30h 5m')), cardId(stuck('31h 12m')));
  const late = (age: string): Lane => mk('merged', {finish: {by: 'user', why: `auto-done (lane), but waits since ${age}: the engine did not finish it`}});
  assert.equal(cardId(late('12m')), cardId(late('3h')));
  const runs = (n: number): Lane => land('ci', `${n} running`);
  assert.equal(cardId(runs(3)), cardId(runs(1)));
});

test('a dismissal hides the card at once, and stays from the view after a tick and a restart', () => {
  const snap = snapOf(failing);
  const [armed] = update(INITIAL, press(failing, 'dismiss'), ctxOf(INITIAL, snap));
  const [, e] = update(armed, press(failing, 'dismiss'), ctxOf(armed, snap));
  assert.ok(e?.type === 'dismiss' && e.target.kind === 'card');
  const id = cardId(failing) as string;
  const key = `card:${laneKey(failing)}:${id}`;
  const map = new Map([[key, {at: 1000, how: 'dismissed'}]]);
  assert.equal(moves(applyAddressed(snap, map, 2000), '').length, 0, 'before the engine has it');
  assert.equal(reconcile(map, snap).size, 1);
  const view = parseView(JSON.stringify([{...failing, dismissed_cards: [id], ci_ignored: false}]));
  const l = view.lanes[0] as Lane;
  assert.deepEqual(l.dismissed_cards, [id]);
  assert.equal(moves(snapOf(l), '').length, 0, 'a new panel reads it from the view');
  assert.equal(reconcile(map, snapOf(l)).size, 0, 'the engine has it');
});

test('i is the one dismiss key: it works on every kind of card that has [dismiss]', () => {
  const alert: ViewSnapshot = {...snapOf(), needs: [{session: 'panel', id: 1, title: 'GitHub facts are stale', text: 'GitHub could not be read.', prompts: [], alert: {key: 'gh', since: LONG_AGO}} as never]};
  const ask = snapOf(mk('needs', {asks: [{node: 'impl', agent: 'x', text: 'Which port?', gen: 'g1'}]}));
  const need: ViewSnapshot = {...snapOf(), needs: [{session: 'graph', id: 2, title: 'Reload', text: 'Reload', prompts: []}]};
  for (const snap of [alert, ask, need, snapOf(failing)]) {
    const [armed] = update(INITIAL, {type: 'cardDismiss'}, {...ctxOf(INITIAL, snap), needs: snap.needs});
    assert.equal(armed.cardArmed?.act, 'dismiss');
    assert.equal(update(armed, {type: 'cardDismiss'}, {...ctxOf(armed, snap), needs: snap.needs})[1]?.type, 'dismiss', moves(snap, '')[0]?.kind);
  }
  assert.equal(nobody('fix'), 'Nobody works on it. Press fix to hand it to the orchestrator.');
});

test('narrow and short cards: the first button drops last', () => {
  for (const l of [failing, land('merge', 'you: auto-merge is off'), mk('landable')]) {
    const b = moveButtons(one(l), NO_MARKS);
    assert.deepEqual(fitButtons(b, b[0]?.text.length ?? 0).map((x) => x.text), [b[0]?.text]);
    const armed = moveButtons(one(l), {...NO_MARKS, armed: 'dismiss'});
    assert.deepEqual(fitButtons(armed, `${b[0]?.text} [confirm?]`.length).map((x) => x.text), [b[0]?.text, '[confirm?]'], 'with an armed [confirm?]');
    const short = cardText(INITIAL, snapOf(l), 60, 15);
    assert.equal(short.length, 1);
    assert.ok(short[0]?.includes(b[0]?.text ?? '-'), short[0]);
  }
});
