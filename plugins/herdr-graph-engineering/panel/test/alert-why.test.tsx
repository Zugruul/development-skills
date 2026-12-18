// [why] and [fix] on a panel alert (model/alert-why.ts): [why] shows the raw error texts, the times of
// the tries, the class of the fault, what waits and what the user can do; [fix] sends that to an
// orchestrator, which finds the cause with the user. The panel itself runs no fix.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {alertFixMessage, alertWhyText, faultClass} from '../src/model/alert-why.js';
import {FIXTURE} from '../src/model/fixture.js';
import {moveButtons, moves} from '../src/model/next-move.js';
import {buildRows} from '../src/model/rows.js';
import type {OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {ghStaleOf} from '../src/source/gh-stale.js';
import {INITIAL, openHanded, update, type Context, type PanelState} from '../src/state/update.js';

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 70};
const DNS = 'error connecting to api.github.com: dial tcp: lookup api.github.com: no such host';
const FIRST = 'Could not resolve hostname github.com';
const STATUS = {stale_since: '2026-12-18T02:54:00Z', backoff_until: '2026-12-18T03:18:00Z', kind: 'network', error: DNS, first_error: FIRST,
  tries: [{at: '2026-12-18T02:54:00Z', error: FIRST}, {at: '2026-12-18T03:16:00Z', error: DNS}]};

const alertNeed = (status: object): OrchestratorNeed => {
  const st = ghStaleOf(status)!;
  return {session: '(panel)', id: 1, title: 'GitHub facts are stale', text: st.text, prompts: [], at: st.since, alert: {key: 'gh-facts', of: st.since, detail: st.detail}};
};
const snapOf = (n: OrchestratorNeed): ViewSnapshot => ({...FIXTURE, needs: [n], now: '2026-12-18T03:17:00Z',
  repos: {orchestrators: [{name: 'graph', tab: 't1'}]}} as unknown as ViewSnapshot);
const ctxOf = (snap: ViewSnapshot): Context => ({rows: buildRows(snap, OPT), lanes: new Map(snap.lanes.map((l) => [`${l.root}#${l.lane}`, l])), needs: snap.needs,
  moves: moves(snap, ''), now: snap.now, panelTab: 't1', repos: snap.repos} as unknown as Context);
const alertMove = (snap: ViewSnapshot) => moves(snap, '').find((m) => m.kind === 'alert')!;
const inp = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};

test('the class of a fault comes from its error text; an unknown text is other', () => {
  const cases: [string, string][] = [
    [DNS, 'dns'], [FIRST, 'dns'], ['Temporary failure in name resolution', 'dns'], ['getaddrinfo ENOTFOUND api.github.com', 'dns'],
    ['error connecting to api.github.com check your internet connection or https://githubstatus.com', 'connection'], ['connect: connection refused', 'connection'],
    ['context deadline exceeded (Client.Timeout exceeded)', 'timeout'], ['i/o timeout', 'timeout'],
    ['HTTP 401: Bad credentials', 'auth'], ['To get started with GitHub CLI, please run: gh auth login', 'auth'],
    ['API rate limit exceeded for user', 'ratelimit'], ['HTTP 429: Too Many Requests', 'ratelimit'],
    ['HTTP 502: Bad Gateway', 'outage'], ['HTTP 503: Service Unavailable', 'outage'],
    ['something odd happened', 'other'], ['', 'other'],
  ];
  for (const [text, cls] of cases) assert.equal(faultClass(text).id, cls, text);
  assert.equal(faultClass('x', 'ratelimit').id, 'ratelimit', 'the fetcher kind when no pattern matches');
});

test('an alert with a stored DNS error has [why] and [fix]; [why] names the class, the raw texts, the tries, what waits and what to do', () => {
  const snap = snapOf(alertNeed(STATUS));
  const m = alertMove(snap);
  assert.deepEqual(moveButtons(m, inp).map((b) => b.act), ['why', 'fix', 'dismiss']);
  const [st, effect] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'why'}, ctxOf(snap));
  assert.equal(effect, null, '[why] only shows');
  assert.equal(st.popup?.kind, 'note');
  const text = st.popup?.kind === 'note' ? st.popup.text : '';
  for (const part of ['DNS', DNS, FIRST, '02:54', '03:16', 'getent hosts github.com', 'merges wait']) assert.ok(text.includes(part) || text.includes(part.replace(/:\d\d$/, '')), `${part}: ${text}`);
  assert.equal(text, alertWhyText(m.need!, snap.lanes));
});

test('an unknown error shows as other, with its raw text', () => {
  const text = alertWhyText(alertNeed({...STATUS, kind: 'error', error: 'weird thing 42', first_error: 'weird thing 42', tries: []}), FIXTURE.lanes);
  assert.match(text, /class: other/);
  assert.ok(text.includes('weird thing 42'));
});

test('[fix] sends one prompt to the orchestrator with the class, the raw text, the times and a safe first check; then it reads fix asked', () => {
  const snap = snapOf(alertNeed(STATUS));
  const m = alertMove(snap);
  const [st, effect] = update(INITIAL as PanelState, {type: 'card', move: m.ref, act: 'fix'}, ctxOf(snap));
  assert.equal(effect?.type, 'alertFix');
  const msg = effect?.type === 'alertFix' ? effect.message : '';
  assert.deepEqual(effect?.type === 'alertFix' ? effect.targets : [], ['graph']);
  for (const part of ['Panel alert fix request v1', 'class: dns', DNS, FIRST, '2026-12-18T02:54:00Z', 'getent hosts github.com', '/etc/resolv.conf', 'The panel ran no fix']) assert.ok(msg.includes(part), `${part}: ${msg}`);
  assert.equal(msg, alertFixMessage(m.need!, snap.lanes));
  // the send is done: the button reads fix asked while the alert lasts, and the mark goes with the alert
  const key = 'alert-fix:gh-facts:2026-12-18T02:54:00Z';
  const handed = new Map([[key, 0]]);
  const sent = {...st, handed} as PanelState;
  assert.deepEqual(moveButtons(m, {...inp, handed}).map((b) => b.text), ['[why]', '[fix asked]', '[dismiss]']);
  assert.equal(openHanded(handed, snap.lanes, 10 ** 13, false, [key]), handed, 'kept while the alert is there, however long');
  assert.equal(openHanded(handed, snap.lanes, 10 ** 13, false, []).size, 0, 'gone with the alert');
  assert.equal(update(sent, {type: 'card', move: m.ref, act: 'fix'}, ctxOf(snap))[1], null, 'never sent twice');
});

test('[fix] and the DNS check also in the prompt of a login and a limit fault', () => {
  const login = alertFixMessage(alertNeed({...STATUS, kind: 'error', error: 'HTTP 401: Bad credentials', first_error: 'HTTP 401: Bad credentials'}), FIXTURE.lanes);
  assert.match(login, /class: auth/);
  assert.match(login, /gh auth status/);
  const limit = alertFixMessage(alertNeed({...STATUS, kind: 'ratelimit', error: 'API rate limit exceeded', first_error: 'API rate limit exceeded'}), FIXTURE.lanes);
  assert.match(limit, /wait for the reset/);
});

test('the next try: the backoff time while it is ahead, the next fetch once it passed', () => {
  const ahead = ghStaleOf({...STATUS, backoff_until: '2999-01-01T00:00:00Z'})!;
  assert.doesNotMatch(ahead.text, /next fetch/);
  const passed = ghStaleOf({...STATUS, backoff_until: '2000-01-01T00:00:00Z'})!;
  assert.match(passed.text, /The next try is at the next fetch, within a minute\./);
  assert.match(passed.line, /next try \d\d:\d\d\)$/, 'the footer line stays the one of ghfacts.sh stale-line');
});
