// The AFK card: while AFK is on (view-repos.json orchestrators[].afk), a small card at the right end of the
// next move card's rows ("AFK ON", then [turn off]); the next move card is narrower by its width. A narrow
// pane puts it under the card on one line. [turn off] (a click, or u) asks the orchestrator to run
// /herdr-graph-engineering:afk off; the panel never writes the session file.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {splitWidth} from '../src/model/layout.js';
import {afkOffMessage, afkTargets} from '../src/model/afk.js';
import {AFK_SIDE_W} from '../src/model/afk-card-cells.js';
import {cardTargetAt} from '../src/model/next-move-cells.js';
import type {Lane, OrchestratorNeed, Orchestrator, RepoFacts, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent, KEY_HELP} from '../src/input/keys.js';
import {parseRepos} from '../src/source/parse-view.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {AFK_OFF_TARGET, effectTarget, HANDED_MS, openHanded, settle, type Effect} from '../src/state/update.js';

const orch = (name: string, afk: boolean, extra: Partial<Orchestrator> = {}): Orchestrator => ({name, session: name, status: 'idle', pane: `w1:${name}`, tab: '', afk, ...extra});
const repos = (...o: Orchestrator[]): RepoFacts => ({orchestrators: o, keeps: []});
const need = (id: number, title: string): OrchestratorNeed => ({session: 'graph', id, title, text: `${title} now`, prompts: []});
const WITH_NEEDS: ViewSnapshot = {...FIXTURE, needs: [need(1, 'Bump the version'), need(2, 'Plugins updated')]};
const ON: ViewSnapshot = {...WITH_NEEDS, repos: repos(orch('graph', true))};
const OFF: ViewSnapshot = {...WITH_NEEDS, repos: repos(orch('graph', false))};
const EMPTY_ON: ViewSnapshot = {...FIXTURE, needs: [], lanes: [], repos: repos(orch('graph', true))};

function ctxFor(snap: ViewSnapshot, columns = 100, rows = 40, state: PanelState = INITIAL) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l: Lane) => [laneKey(l), l])), columns, paneRows: rows,
    listWidth: splitWidth(columns).list, rowsFor: createRowsCache()});
}
const text = (snap: ViewSnapshot, columns = 100, rows = 40): string[] => ctxFor(snap, columns, rows).card.lines.map((l) => l.map((s) => s.text).join(''));

test('view-repos.json: an orchestrator keeps its afk; a missing or false one is off', () => {
  const r = parseRepos(JSON.stringify({view_version: 1, repos: [], orchestrators: [
    {name: 'graph', session: 'graph', status: 'idle', pane: 'p1', tab: 't1', afk: true},
    {name: 'graph-2', session: 'two', status: 'idle', pane: 'p2', tab: 't2'},
  ]}));
  assert.deepEqual(r?.orchestrators.map((o) => [o.name, o.afk === true]), [['graph', true], ['graph-2', false]]);
});

test('afkTargets: only the orchestrators with AFK on, the one in the panel tab first', () => {
  const r = repos(orch('graph', true), orch('graph-2', false), orch('graph-3', true, {tab: 't3'}));
  assert.deepEqual(afkTargets([], 't3', r), ['graph-3', 'graph']);
  assert.deepEqual(afkTargets([], '', repos(orch('graph', false))), []);
  assert.deepEqual(afkTargets([], '', undefined), []);
});

test('AFK on: the card sits at the right end of the first two card rows; the next move card is narrower by its width', () => {
  const lines = text(ON);
  const width = 98;
  assert.ok(lines.length >= 4, 'the full card');
  assert.ok(lines.every((l) => l.length === width), `every line is ${width} wide: ${lines.map((l) => l.length).join(',')}`);
  assert.match(lines[0] ?? '', /NEEDS YOU/);
  assert.equal(lines[0]?.slice(width - AFK_SIDE_W), ' ▌ AFK ON    ');
  assert.equal(lines[1]?.slice(width - AFK_SIDE_W), ' ▌ [turn off]');
  // the pager of the next move card ends where the AFK card starts
  assert.match(lines[0]?.slice(0, width - AFK_SIDE_W) ?? '', /\[‹\]\[›\]$/);
  assert.match(lines.at(-1) ?? '', /^╌+$/, 'the rule still spans the whole width');
  const bold = ctxFor(ON).card.lines[0]?.find((s) => s.text === 'AFK ON');
  assert.equal(bold?.bold, true, 'its first line is bold');
});

test('AFK off: no AFK card, the next move card has its full width', () => {
  const lines = text(OFF);
  assert.ok(lines.every((l) => !l.includes('AFK ON') && !l.includes('[turn off]')));
  assert.match(lines[0] ?? '', /\[‹\]\[›\]$/, 'the pager at the right end of the pane');
  assert.equal(lines[0]?.length, 98);
});

test('no NEXT item: the AFK card still shows in the same place', () => {
  const lines = text(EMPTY_ON);
  assert.equal(lines.length, 2);
  assert.match(lines[0] ?? '', /^✓ nothing needs you/);
  assert.equal(lines[0]?.slice(98 - AFK_SIDE_W), ' ▌ AFK ON    ');
  assert.equal(lines[1]?.slice(98 - AFK_SIDE_W), ' ▌ [turn off]');
  assert.equal(ctxFor(EMPTY_ON).card.rows, 2, 'the list starts below it');
});

test('a narrow pane: the AFK card drops under the next move card, on one line, and no text is cut', () => {
  const lines = text(ON, 50);
  const at = lines.findIndex((l) => l.includes('AFK ON'));
  assert.ok(at > 0, 'under the card');
  assert.equal(lines[at]?.trimEnd(), '▌ AFK ON [turn off]');
  assert.match(lines.at(-1) ?? '', /^╌+$/, 'above the rule');
  assert.ok(lines.slice(0, at).every((l) => !l.includes('AFK')), 'nothing of it beside the card');
  assert.equal(ctxFor(ON, 50).card.rows, ctxFor(OFF, 50).card.rows + 1);
});

test('a short pane (the one-line card): the AFK card is one line at its right end', () => {
  const lines = text(ON, 100, 15);
  assert.equal(lines.length, 1);
  assert.match(lines[0] ?? '', / ▌ AFK ON \[turn off\]$/);
  assert.equal(lines[0]?.length, 98);
});

test('[turn off]: a click asks the AFK orchestrator to run afk off; the panel writes nothing itself', () => {
  const ctx = ctxFor(ON);
  const line = ctx.card.lines[1] ?? [];
  const col = line.map((s) => s.text).join('').indexOf('[turn off]');
  const intent = cardTargetAt(ctx.card.lines, 1, col + 1);
  assert.deepEqual(intent, {type: 'afkOff'});
  const [state, effect] = update(INITIAL, {type: 'click', line: ctx.card.top + 1, col: col + 1}, ctx);
  assert.equal(effect?.type, 'afkOff');
  const e = effect as Extract<Effect, {type: 'afkOff'}>;
  assert.deepEqual(e.targets, ['graph']);
  assert.match(e.message, /^AFK off request v1\n/);
  assert.match(e.message, /\/herdr-graph-engineering:afk off/);
  assert.equal(effectTarget(e), 'afk-off');
  // while it runs, a second press sends nothing
  const busy: PanelState = {...state, pending: new Map(state.pending).set('afk-off', 'afkOff')};
  const [, again] = update(busy, {type: 'afkOff'}, ctxFor(ON, 100, 40, busy));
  assert.equal(again, null);
  const done = settle(busy, e, {ok: true, message: 'asked graph to turn AFK off'});
  assert.equal(done.pending.has('afk-off'), false);
  // after it is sent, the card stays until the view says AFK is off: a second press sends nothing, the button stays grey
  assert.equal(done.handed.has(AFK_OFF_TARGET), true);
  const [told, twice] = update(done, {type: 'afkOff'}, ctxFor(ON, 100, 40, done));
  assert.equal(twice, null);
  assert.match(told.message, /turning AFK off is asked already: nothing sent again/);
  const btn = ctxFor(ON, 100, 40, done).card.lines[1]?.find((s) => s.text === '[turn off]');
  assert.equal(btn?.tone, 'off', 'the [turn off] button is grey');
  const at = done.handed.get(AFK_OFF_TARGET) ?? 0;
  assert.equal(openHanded(done.handed, [], at + 1000, false, [], true).has(AFK_OFF_TARGET), true, 'kept while AFK is on');
  assert.equal(openHanded(done.handed, [], at + 1000, false, [], false).has(AFK_OFF_TARGET), false, 'gone once the view says AFK is off');
  assert.equal(openHanded(done.handed, [], at + HANDED_MS, false, [], true).has(AFK_OFF_TARGET), false, 'gone after HANDED_MS');
});

test('u is [turn off]; with AFK off it says so and sends nothing', () => {
  assert.deepEqual(keyToIntent('u', {} as Key, 'list'), {type: 'afkOff'});
  assert.match(new Map(KEY_HELP).get('u') ?? '', /\[turn off\] of the AFK card/);
  const [, on] = update(INITIAL, {type: 'afkOff'}, ctxFor(ON));
  assert.equal(on?.type, 'afkOff');
  const [state, off] = update(INITIAL, {type: 'afkOff'}, ctxFor(OFF));
  assert.equal(off, null);
  assert.match(state.message, /AFK is off/);
});

test('afkOffMessage: the request, its time and what the orchestrator does', () => {
  const m = afkOffMessage('2026-12-19T10:00:00Z');
  assert.deepEqual(m.split('\n').slice(0, 2), ['AFK off request v1', 'at: 2026-12-19T10:00:00Z']);
  assert.match(m, /session\.sh afk off/);
  assert.match(m, /digest/);
});
