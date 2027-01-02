// Reaching an agy orchestrator (or any orchestrator whose Herdr name was dropped after a restart
// or manual resume without a SessionStart hook): every panel-to-orchestrator send recovers the
// unnamed agent in its recorded session pane without risking a pane owned by another named agent.
import assert from 'node:assert/strict';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {after, test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {startMessage, type StartItem} from '../src/model/start-message.js';
import type {Lane} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update} from '../src/state/hit.js';

const root = mkdtempSync(join(tmpdir(), 'panel-agy-orch-'));
after(() => rmSync(root, {recursive: true, force: true}));

const bin = join(root, 'bin');
const scripts = join(root, 'scripts');
const state = join(root, 'state');
const sessions = join(state, 'herdr-graph', 'sessions');
const stubDir = join(root, 'stub');
for (const d of [bin, scripts, sessions, stubDir]) mkdirSync(d, {recursive: true});

const HX_SH = fileURLToPath(new URL('../../scripts/hx.sh', import.meta.url));

// Self-contained stub herdr matching Herdr's agent get/rename/prompt JSON protocol (works when
// section-panel-ink.sh copies panel/ into a scratch folder without tests/fixtures/).
writeFileSync(join(bin, 'herdr'), `#!/usr/bin/env bash
set -uo pipefail
st="${stubDir}/state.json"
printf '%s\\n' "$*" >>"${stubDir}/calls.log"
find_key() {
  jq -r --arg t "$1" '.agents | to_entries[] | select(.value.name == $t or .value.pane_id == $t) | .key' "$st" | head -1
}
case "\${1:-} \${2:-}" in
  "agent get")
    k="$(find_key "\${3:-}")"
    [ -n "$k" ] || { echo '{"id":"stub","error":{"code":"agent_not_found","message":"no agent"}}' >&2; exit 1; }
    [ ! -f "${stubDir}/get-warn" ] || echo "warning: transient stderr note" >&2
    jq -c --arg k "$k" '{id:"stub",result:{type:"agent",agent:.agents[$k]}}' "$st"
    exit 0 ;;
  "agent rename")
    if [ -f "${stubDir}/rename-fail" ]; then
      echo '{"id":"stub","error":{"code":"rename_failed","message":"refused"}}' >&2
      exit 1
    fi
    k="$(find_key "\${3:-}")"
    [ -n "$k" ] || { echo '{"id":"stub","error":{"code":"agent_not_found","message":"no agent"}}' >&2; exit 1; }
    jq -c --arg k "$k" --arg n "\${4:-}" '.agents[$k].name = $n' "$st" >"$st.tmp" && mv "$st.tmp" "$st"
    echo '{"id":"stub","result":{"type":"agent_renamed"}}'
    exit 0 ;;
  "agent prompt")
    k="$(find_key "\${3:-}")"
    [ -n "$k" ] || { echo '{"id":"stub","error":{"code":"agent_not_found","message":"no agent"}}' >&2; exit 1; }
    mode="$(jq -r '.prompt // "ok"' "$st")"
    [ "$mode" != blocked ] || { echo '{"id":"stub","error":{"code":"agent_blocked","message":"blocked"}}' >&2; exit 1; }
    jq -c --arg k "$k" --arg t "\${4:-}" '.agents[$k].last_prompt = $t' "$st" >"$st.tmp" && mv "$st.tmp" "$st"
    echo '{"id":"stub","result":{"type":"prompt_submitted"}}'
    exit 0 ;;
esac
echo '{"id":"stub","error":{"code":"stub_unsupported","message":"unsupported"}}' >&2
exit 1
`);
chmodSync(join(bin, 'herdr'), 0o755);
writeFileSync(join(scripts, 'hx.sh'), `#!/usr/bin/env bash\nexec bash "${HX_SH}" "$@"\n`);
chmodSync(join(scripts, 'hx.sh'), 0o755);

const outer = Object.fromEntries(Object.entries(process.env).filter(([k]) => !['HERDR_SOCKET_PATH', 'HERDR_SESSION', 'HERDR_GRAPH_SOCKET', 'HC_SOCKET', 'HC_SESSION'].includes(k)));
const env: NodeJS.ProcessEnv = {...outer, PATH: `${bin}:${process.env['PATH'] ?? ''}`, XDG_STATE_HOME: state};
const fx = realEffects({scriptsDir: scripts, sessionDir: sessions, env});

const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const needItem: StartItem = {kind: 'session-need', id: 1265, session: 'graph', title: 'Start Docker Desktop', text: 'Can you start Docker Desktop?', since: null};

function setup(agents: Record<string, unknown>, extra: Record<string, unknown> = {}): void {
  writeFileSync(join(stubDir, 'state.json'), JSON.stringify({agents, ...extra}));
  writeFileSync(join(stubDir, 'calls.log'), '');
  rmSync(join(stubDir, 'rename-fail'), {force: true});
  rmSync(join(stubDir, 'get-warn'), {force: true});
  rmSync(join(state, 'herdr-graph', 'panes'), {recursive: true, force: true});
  for (const f of ['graph.json', 'graph.yaml', 'other.json', 'other.yaml', 'graph-2.json', 'graph-2.yaml', 'main.json', 'main.yaml']) rmSync(join(sessions, f), {force: true});
}
const readState = (): {agents: Record<string, {name?: string | null; last_prompt?: string}>} => JSON.parse(readFileSync(join(stubDir, 'state.json'), 'utf8'));
const calls = (): string[] => readFileSync(join(stubDir, 'calls.log'), 'utf8').split('\n').filter((l) => l !== '');

test('startItem: unnamed idle agy orchestrator in its recorded pane is renamed and receives the prompt', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  const msg = startMessage(needItem, FIXTURE.now);
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: msg});
  assert.deepEqual(res, {ok: true, message: 'started "Start Docker Desktop" with graph'});
  assert.equal(readState().agents['orch']?.name, 'graph', 'the orchestrator gets its Herdr name back');
  assert.equal(readState().agents['orch']?.last_prompt, msg, 'the exact start message arrived');
});

test('startItem: unnamed working agy orchestrator receives the prompt (queued) without failing', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'working', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1\nitem: session-need'});
  assert.deepEqual(res, {ok: true, message: 'started "Start Docker Desktop" with graph'});
  assert.equal(readState().agents['orch']?.name, 'graph');
  assert.equal(readState().agents['orch']?.last_prompt, 'Start NEEDS YOU item v1\nitem: session-need');
});

test('startItem: if agent rename fails, falls back to prompting by pane id', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  writeFileSync(join(stubDir, 'rename-fail'), '');
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1'});
  assert.deepEqual(res, {ok: true, message: 'started "Start Docker Desktop" with graph'});
  assert.equal(readState().agents['orch']?.last_prompt, 'Start NEEDS YOU item v1');
});

test('startItem: reads pane from session YAML when no JSON mirror exists', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.yaml'), 'pane: w8:pJA\norchestrator: graph\n');
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1'});
  assert.deepEqual(res, {ok: true, message: 'started "Start Docker Desktop" with graph'});
  assert.equal(readState().agents['orch']?.name, 'graph');
});

test('every other panel-to-orchestrator send recovers an unnamed agy orchestrator', async () => {
  const l = lane('checkout-retry');
  const done = lane('sync-timeouts');
  const merged: Lane = {...done, section: 'merged', state: 'merged'};
  const cases = [
    {name: 'addressAll', effect: {type: 'addressAll' as const, sends: [{owner: 'graph', count: 2, message: 'Address all NEEDS YOU items v1'}]}},
    {name: 'sendAnswer', effect: {type: 'sendAnswer' as const, lane: l, ref: {kind: 'question' as const, id: 1}, title: 'Retry or fail?', text: 'retry'}},
    {name: 'closeLane', effect: {type: 'closeLane' as const, lane: done}},
    {name: 'doneLane', effect: {type: 'doneLane' as const, lane: merged}},
    {name: 'closedRequest', effect: {type: 'closedRequest' as const, button: 'all' as const, request: 'remove-all' as const, targets: ['graph'], message: 'Closed lanes request v1', what: 'remove all CLOSED lanes'}},
    {name: 'alertFix', effect: {type: 'alertFix' as const, key: 'gh-facts', targets: ['graph'], message: 'Fix alert', title: 'Stale facts'}},
    {name: 'epicsSetup', effect: {type: 'epicsSetup' as const, targets: ['graph'], message: 'Epics setup request v1', text: ''}},
    {name: 'afkOff', effect: {type: 'afkOff' as const, targets: ['graph'], message: 'AFK off request v1'}},
  ];
  for (const c of cases) {
    setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
    writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
    const res = await fx.run(c.effect);
    assert.equal(res.ok, true, `${c.name}: ${res.message}`);
    assert.equal(readState().agents['orch']?.name, 'graph', `${c.name}: renamed`);
    assert.ok((readState().agents['orch']?.last_prompt ?? '').length > 0, `${c.name}: delivered`);
  }
});

test('addressAll: key N sends a grouped need and a lane question to an agy orchestrator, named or not, in one message', async () => {
  const session = {pane: 'w8:pJA', orchestrator: 'graph', needs: [{id: 1280, person: 'access', title: '4 action items from lane arc-rivals-init', text: 'The report', group: true, prompts: ['a', 'b', 'c', 'd']}]};
  const lanes = [{...lane('checkout-retry'), owner: 'graph'}];
  const snap = {...FIXTURE, needs: sessionNeeds('graph', JSON.stringify(session)), lanes};
  const ctx = contextFor(INITIAL, {snap, lanes: new Map(lanes.map((l) => [laneKey(l), l])), columns: 120, paneRows: 40, listWidth: splitWidth(120).list, rowsFor: createRowsCache()});
  const [, effect] = update(INITIAL, {type: 'addressAll'}, ctx);
  assert.ok(effect?.type === 'addressAll');
  const message = effect.sends[0]?.message ?? '';
  assert.match(message, /^Address all NEEDS YOU items v1\n/);
  assert.match(message, /#1280 4 action items from lane arc-rivals-init/);
  for (const name of ['graph', null]) {
    setup({orch: {name, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
    writeFileSync(join(sessions, 'graph.json'), JSON.stringify(session));
    const res = await fx.run(effect);
    assert.equal(res.ok, true, res.message);
    assert.match(res.message, /^address all: \d+ items sent to graph$/);
    assert.equal(readState().agents['orch']?.name, 'graph');
    assert.equal(readState().agents['orch']?.last_prompt, message, 'the whole message arrived');
  }
});

test('safety: refuses to touch a pane that now hosts a differently named agent', async () => {
  setup({other: {name: 'claude-other', agent: 'claude', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1'});
  assert.deepEqual(res, {ok: false, message: 'could not reach graph (exit 1): agent not found; start it in its chat'});
  assert.equal(readState().agents['other']?.name, 'claude-other', 'the other agent keeps its name');
  assert.equal(readState().agents['other']?.last_prompt, undefined, 'nothing sent to the other agent');
});

test('safety: refuses when two sessions claim the same pane with different orchestrator names', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  writeFileSync(join(sessions, 'other.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph-2'}));
  const res = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1'});
  assert.equal(res.ok, false);
  assert.equal(readState().agents['orch']?.name, null, 'ambiguous pane is left untouched');
  assert.equal(readState().agents['orch']?.last_prompt, undefined);
});

test('sendAnswer: stale second session on the same pane is disambiguated by panes/<pane>.orch', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'idle', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  writeFileSync(join(sessions, 'graph-2.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph-2'}));
  mkdirSync(join(state, 'herdr-graph', 'panes'), {recursive: true});
  writeFileSync(join(state, 'herdr-graph', 'panes', 'w8_pJA.orch'), 'graph\n');
  const l = lane('checkout-retry');
  // The stale session (graph-2) is still refused
  const stale = await fx.run({type: 'sendAnswer', lane: {...l, owner: 'graph-2'}, ref: {kind: 'live', node: 'impl', agent: 'claude-checkout-retry-impl', gen: '1'}, title: 'Upload?', text: 'yes'});
  assert.equal(stale.ok, false, 'stale owner is refused');
  assert.equal(readState().agents['orch']?.name, null, 'stale owner does not rename pane');
  // The authoritative owner (graph) recovers and delivers the live-ask answer
  const res = await fx.run({type: 'sendAnswer', lane: l, ref: {kind: 'live', node: 'impl', agent: 'claude-checkout-retry-impl', gen: '1'}, title: 'Upload?', text: 'yes'});
  assert.deepEqual(res, {ok: true, message: 'answer sent to graph for checkout-retry'});
  assert.equal(readState().agents['orch']?.name, 'graph', 'authoritative owner gets its Herdr name back');
  assert.match(readState().agents['orch']?.last_prompt ?? '', /Answer for lane checkout-retry, live ask of node impl/);
});

test('sendAnswer and other sends: agent_blocked reports blocked on a dialog and never retries', async () => {
  setup({orch: {name: 'graph', agent: 'agy', agent_status: 'blocked', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}}, {prompt: 'blocked'});
  writeFileSync(join(sessions, 'graph.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  const l = lane('checkout-retry');
  const ans = await fx.run({type: 'sendAnswer', lane: l, ref: {kind: 'live', node: 'impl', agent: 'claude-checkout-retry-impl', gen: '1'}, title: 'Upload?', text: 'yes'});
  assert.deepEqual(ans, {ok: false, message: 'could not reach graph (exit 1): blocked on a dialog; answer in its chat'});
  const st = await fx.run({type: 'startItem', item: needItem, owner: 'graph', message: 'Start NEEDS YOU item v1'});
  assert.deepEqual(st, {ok: false, message: 'could not reach graph (exit 1): blocked on a dialog; start it in its chat'});
  assert.equal(calls().filter((l) => l.startsWith('agent prompt ')).length, 2, 'each send tried at most once');
});

test('sendAnswer: custom session name via panes/<pane>.orch and stderr noise on agent get still recover', async () => {
  setup({orch: {name: null, agent: 'agy', agent_status: 'working', pane_id: 'w8:pJA', tab_id: 'w8:t11', workspace_id: 'w8'}});
  writeFileSync(join(sessions, 'main.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph'}));
  writeFileSync(join(sessions, 'graph-2.json'), JSON.stringify({pane: 'w8:pJA', orchestrator: 'graph-2'}));
  mkdirSync(join(state, 'herdr-graph', 'panes'), {recursive: true});
  writeFileSync(join(state, 'herdr-graph', 'panes', 'w8_pJA.orch'), 'main\n');
  writeFileSync(join(stubDir, 'get-warn'), '');
  const res = await fx.run({type: 'sendAnswer', lane: lane('checkout-retry'), ref: {kind: 'question', id: 1}, title: 'Retry or fail?', text: 'retry'});
  assert.deepEqual(res, {ok: true, message: 'answer sent to graph for checkout-retry'});
  assert.equal(readState().agents['orch']?.name, 'graph');
});
