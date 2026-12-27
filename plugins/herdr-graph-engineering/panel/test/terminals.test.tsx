// TERMINALS (terminal.sh, terminals.json): the steps that wait for the user in a pane below the chat. A waiting
// one is a NEEDS YOU item with [focus]; every other one has its row here, with [close] and [restage]. The panel only
// calls terminal.sh, which opens or finds the pane: it never types into a terminal.
import assert from 'node:assert/strict';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {monitorRows} from '../src/model/rows.js';
import {splitWidth} from '../src/model/layout.js';
import {moves} from '../src/model/next-move.js';
import {reasonOf} from '../src/model/reason.js';
import {terminalLine} from '../src/model/terminals-cells.js';
import {canRestage, parseTerminals} from '../src/model/terminals.js';
import type {Lane, OrchestratorNeed, Terminal, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {effectTarget, INITIAL, interactiveAt, listScroll, update, type Effect, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {mockEffects, realEffects} from '../src/source/effects.js';
import {LiveSource, sessionNeeds} from '../src/source/live-source.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import type {Key} from 'ink';

const root = mkdtempSync(join(tmpdir(), 'panel-terminals-'));
after(() => rmSync(root, {recursive: true, force: true}));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;]*m/g, '');

const term = (id: number, state: Terminal['state'], more: Partial<Terminal> = {}): Terminal => ({id, title: `Command ${id}`, lane: '', pane: `w1:p${id}`, state, exit: null, ...more});
const WAITING = term(1, 'waiting', {title: 'Install the tool'});
const RUNNING = term(2, 'running', {title: 'Restart the service'});
const FAILED = term(3, 'failed', {title: 'Mount the disk', exit: 32});
const LOST = term(4, 'lost', {title: 'Trust the certificate'});
const DECLINED = term(5, 'declined');
const DONE = term(6, 'done', {exit: 0});
const ALL = [WAITING, RUNNING, FAILED, LOST, DECLINED, DONE];
const need = (terminal: number): OrchestratorNeed => ({session: 'graph', id: 40 + terminal, title: 'Your turn: Install the tool', text: 'It needs root.', prompts: [], orchestrator: 'graph', terminal});
const snapOf = (terminals: readonly Terminal[], needs: readonly OrchestratorNeed[] = []): ViewSnapshot => ({...FIXTURE, lanes: [], needs, notes: [], terminals});

/** The panel without a terminal: its state, its context, the last effect. */
function panel(snap: ViewSnapshot, columns = 60, rows = 40) {
  const rowsFor = createRowsCache();
  let state: PanelState = {...INITIAL, strip: false, needsOpen: true};
  let effect: Effect | null = null;
  const ctx = (): FullContext => contextFor(state, {snap, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: rows - 1, listWidth: splitWidth(columns).list, rowsFor});
  const send = (i: Intent): Effect | null => { [state, effect] = update(state, i, ctx()); return effect; };
  const lineOf = (id: number): number => {
    const c = ctx();
    const at = c.rows.findIndex((r) => r.kind === 'terminal' && r.terminal.id === id);
    assert.ok(at >= 0, `no row of terminal ${id}`);
    return c.layout.listTop + at;
  };
  return {
    get state() { return state; },
    ctx, send,
    key: (input: string, key: Partial<Key> = {}): Effect | null => { const i = keyToIntent(input, key as Key, 'list'); return i ? send(i) : null; },
    pick(id: number): void { const row = ctx().rows.find((r) => r.kind === 'terminal' && r.terminal.id === id); assert.ok(row, `no row of terminal ${id}`); state = {...state, cursorId: row.id}; },
    /** A click on a button of a terminal's row. */
    click(id: number, text: string): Effect | null {
      const c = ctx();
      const row = c.rows.find((r) => r.kind === 'terminal' && r.terminal.id === id);
      assert.ok(row?.kind === 'terminal');
      const b = terminalLine(row, true, c.layout.listWidth, state.noteArmed === row.id).buttons.find((x) => x.text === text);
      assert.ok(b, `no ${text} on terminal ${id}`);
      assert.ok(interactiveAt(state, lineOf(id), b.from, c), 'the pointer shows there');
      return send({type: 'click', line: lineOf(id), col: b.from + 1});
    },
  };
}
const frame = (snap: ViewSnapshot, columns: number): string => {
  const {lastFrame, unmount} = render(<App source={new MockSource(snap)} effects={mockEffects} size={{columns, rows: 40}} />);
  const out = strip(lastFrame());
  unmount();
  return out;
};

test('terminals.json: a good entry is read, a bad one is left out, text is cleaned, another version is refused', () => {
  const entry = {id: 1, title: 'In\u001b[31mstall\nit', why: 'w', cwd: '/r', cmd: 'sudo true', rev: 1, lane: 'fix', pane: 'w1:p2', state: 'failed', exit: 2};
  const got = parseTerminals(JSON.stringify({v: 1, next_id: 3, terminals: [entry, {id: 'x'}, {...entry, id: 2, state: 'other'}, {...entry, id: 3, pane: 'w1 p2;', exit: null}]}));
  assert.deepEqual(got.map((t) => [t.id, t.state, t.exit, t.pane, t.lane]), [[1, 'failed', 2, 'w1:p2', 'fix'], [3, 'failed', null, '', 'fix']]);
  assert.doesNotMatch(got[0]?.title ?? '', /[\u0000-\u001f]/);
  assert.deepEqual(parseTerminals(JSON.stringify({v: 1, next_id: 3, terminals: [{...entry, setup: 'example-chat', step: 2}]})), [], 'a step of a guided set-up is in the pane of the set-up, and has no row');
  assert.throws(() => parseTerminals('{"v":2,"terminals":[]}'));
  assert.throws(() => parseTerminals('[]'));
});

test('the section: hidden with no terminal; the header counts the states, each row has its mark, name, state and buttons', () => {
  assert.doesNotMatch(frame(snapOf([]), 60), /TERMINALS/);
  const out = frame(snapOf([RUNNING, FAILED, LOST, DECLINED, DONE]), 80);
  assert.match(out, /TERMINALS \(5\) +1 running · 1 failed · 1 lost · 1 declined · 1 done/);
  assert.match(out, /Restart the service +running \[close\]/);
  assert.match(out, /Mount the disk +failed 32 \[restage\] \[close\]/);
  assert.match(out, /Trust the certificate +lost \[restage\] \[close\]/);
  assert.match(out, /Command 5 +declined \[close\]/);
  assert.match(out, /Command 6 +done \[close\]/);
});

test('a waiting terminal is in one place: under NEEDS YOU, or in TERMINALS when its item was dismissed', () => {
  const rows = (s: ViewSnapshot): string[] => panel(s).ctx().rows.flatMap((r) => (r.kind === 'terminal' ? [String(r.terminal.id)] : r.kind === 'title' ? ['need'] : []));
  assert.deepEqual(rows(snapOf([WAITING], [need(1)])), ['need']);
  assert.deepEqual(rows(snapOf([WAITING])), ['1']);
  assert.deepEqual(rows(snapOf([WAITING, FAILED], [need(1)])), ['need', '3']);
  assert.deepEqual(rows(snapOf([RUNNING], [need(2)])), ['need', '2'], 'only a waiting one is held back');
});

test('the section comes before SERVERS, the filter finds a title or a lane, and the epics screen does not show it', () => {
  const snap = {...snapOf([FAILED, {...LOST, lane: 'fix-login'}]), servers: {servers: [], results: []}};
  const kinds = panel(snap).ctx().rows.map((r) => r.kind);
  assert.ok(kinds.indexOf('terminalshead') < kinds.indexOf('servershead'));
  const opt = {flipped: new Set<string>(), allClosed: false, width: 60};
  assert.equal(monitorRows(snap, {...opt, filter: ''}).some((r) => r.kind === 'terminal' || r.kind === 'terminalshead'), false);
  const p = panel(snap);
  p.key('/');
  for (const c of 'fix-login') p.send({type: 'text', text: c} as Intent);
  assert.deepEqual(p.ctx().rows.flatMap((r) => (r.kind === 'terminal' ? [r.terminal.id] : [])), [4]);
});

test('- and + on a terminal fold nothing: not the lanes above, not SERVERS below; SERVERS folds alone', () => {
  const snap = {...snapOf([DONE]), lanes: FIXTURE.lanes, servers: {servers: [], results: []}};
  const p = panel(snap, 60, 200);
  p.pick(6);
  assert.equal(p.key('-'), null);
  assert.equal(p.key('+'), null);
  assert.equal(p.state.flipped.size, 0);
  assert.equal(p.state.serversOpen, true);
  const head = p.ctx().rows.find((r) => r.kind === 'servershead');
  assert.ok(head);
  p.send({type: 'click', line: p.ctx().layout.listTop + p.ctx().rows.indexOf(head) - listScroll(p.state, p.ctx()), col: 2});
  assert.equal(p.state.serversOpen, false);
  assert.deepEqual(p.ctx().rows.filter((r) => /^(terminal|server)/.test(r.kind)).map((r) => r.kind), ['terminalshead', 'terminal', 'servershead']);
});

test('a side pane: its row is as the others, but it is never restaged', () => {
  const [t] = parseTerminals(JSON.stringify({v: 1, terminals: [{id: 4, state: 'failed', exit: 1, title: 'Dev server', lane: 'fix', pane: 'w2:p51', side: true}]}));
  assert.ok(t);
  assert.equal(canRestage(t), false);
  assert.equal(canRestage({...t, side: false}), true);
});

test('close: one press for a terminal that does not run, two for a running one; any other key cancels', () => {
  const p = panel(snapOf([RUNNING, FAILED]));
  p.pick(3);
  assert.deepEqual(p.key('x'), {type: 'terminalClose', id: 3, title: 'Mount the disk', running: false});
  p.pick(2);
  assert.equal(p.key('x'), null);
  assert.match(p.state.message, /runs/);
  p.key('', {downArrow: true});
  assert.equal(p.state.noteArmed, null);
  p.pick(2);
  assert.equal(p.key('x'), null);
  assert.deepEqual(p.key('x'), {type: 'terminalClose', id: 2, title: 'Restart the service', running: true});
});

test('clicks: [close], [restage] and the confirmation act; the row alone acts on nothing', () => {
  const p = panel(snapOf([RUNNING, FAILED]));
  assert.deepEqual(p.click(3, '[close]'), {type: 'terminalClose', id: 3, title: 'Mount the disk', running: false});
  assert.deepEqual(p.click(3, '[restage]'), {type: 'terminalRestage', id: 3, title: 'Mount the disk'});
  assert.equal(p.click(2, '[close]'), null);
  assert.deepEqual(p.click(2, '[confirm close?]'), {type: 'terminalClose', id: 2, title: 'Restart the service', running: true});
});

test('s restages a failed or lost terminal, never a declined one; Enter and f show its pane', () => {
  const p = panel(snapOf(ALL));
  p.pick(4);
  assert.deepEqual(p.key('s'), {type: 'terminalRestage', id: 4, title: 'Trust the certificate'});
  for (const id of [1, 2, 5, 6]) {
    p.pick(id);
    assert.equal(p.key('s'), null, `terminal ${id}`);
  }
  p.pick(2);
  const shown = p.key('f');
  assert.deepEqual(shown, {type: 'terminalShow', id: 2, title: 'Restart the service'});
  assert.deepEqual(p.key('', {return: true}), shown);
  const none = panel(snapOf([{...FAILED, pane: ''}]));
  none.pick(3);
  assert.equal(none.key('f'), null);
  assert.match(none.state.message, /pane is closed/);
  const held = panel(snapOf([{...WAITING, pane: ''}]));
  held.pick(1);
  assert.deepEqual(held.key('f'), {type: 'terminalShow', id: 1, title: 'Install the tool'}, 'one that waits with no pane is opened');
});

test('its NEEDS YOU item: [focus], Enter, s and f show the pane below the chat; nothing is typed, and no orchestrator is asked', () => {
  const snap = snapOf([WAITING], [need(1)]);
  for (const press of [['', {return: true}], ['s', {}], ['f', {}]] as const) {
    const p = panel(snap);
    p.send({type: 'edge', to: 'first'});
    p.key('', {downArrow: true});
    const e = p.key(press[0], press[1]);
    assert.deepEqual(e, {type: 'terminalShow', id: 1, title: 'Install the tool'}, `key ${press[0] || 'Enter'}`);
  }
  const out = frame(snap, 80);
  assert.match(out, /\[focus\] \[dismiss\]/);
  assert.doesNotMatch(out, /\[start\]|You can start it/, 'no orchestrator can do it');
  const p = panel(snap);
  assert.equal(p.key('N'), null, 'address all leaves it to the user');
  assert.deepEqual(sessionNeeds('graph', JSON.stringify({needs: [{id: 1, person: 'access', text: 't', terminal: 7}, {id: 2, person: 'access', text: 't', terminal: '7'}]})).map((n) => n.terminal), [7, undefined]);
});

test('the effects run terminal.sh: close, close --yes for a running one, restage; a refusal shows its reason', async () => {
  const scripts = join(root, 'scripts');
  const calls = join(root, 'calls');
  mkdirSync(scripts, {recursive: true});
  const stub = join(scripts, 'terminal.sh');
  writeFileSync(stub, `#!/bin/bash\nprintf '[%s]' "$@" >>"${calls}"\n[ "$3" != 9 ] || { echo "NOT CLOSED: terminal 9 runs" >&2; exit 6; }\n`);
  chmodSync(stub, 0o755);
  const said = (): string => { const s = readFileSync(calls, 'utf8'); rmSync(calls); return s; };
  const e = realEffects({scriptsDir: scripts, sessionDir: join(root, 'sessions')} as Parameters<typeof realEffects>[0]);
  assert.equal((await e.run({type: 'terminalClose', id: 3, title: 'T', running: false})).ok, true);
  assert.equal(said(), '[close][--id][3][--panel]');
  await e.run({type: 'terminalClose', id: 2, title: 'T', running: true});
  assert.equal(said(), '[close][--id][2][--panel][--yes]');
  await e.run({type: 'terminalRestage', id: 3, title: 'T'});
  assert.equal(said(), '[restage][--id][3][--panel]');
  const late = await e.run({type: 'terminalClose', id: 9, title: 'T', running: false});
  assert.equal(late.ok, false);
  assert.match(late.message, /terminal 9 runs/);
  assert.notEqual(effectTarget({type: 'terminalClose', id: 3, title: 'T', running: false}), effectTarget({type: 'terminalClose', id: 4, title: 'T', running: false}));
});

test('terminalShow: a pane that opens has the focus already; one that is open gets it; a refusal shows its reason', async () => {
  const scripts = join(root, 'show');
  mkdirSync(scripts, {recursive: true});
  const calls = join(root, 'show-calls');
  const put = (name: string, body: string): string => { const f = join(scripts, name); writeFileSync(f, `#!/bin/bash\nprintf '%s ' ${name} "$@" >>"${calls}"\n${body}\n`); chmodSync(f, 0o755); return f; };
  put('terminal.sh', 'case "$3" in 1) echo "OPENED w1:p7 below the chat" ;; 2) echo "FOCUS w1:p2" ;; *) echo "not opened: terminal 1 (Install the tool) is open first" >&2; exit 6 ;; esac');
  put('hx.sh', 'case "$1 $2" in "agent focus") exit 1 ;; "pane get") printf "%s" "\\"tab_id\\": \\"w1:t3\\"" ;; esac');
  const e = realEffects({scriptsDir: scripts, sessionDir: join(root, 'sessions')} as Parameters<typeof realEffects>[0]);
  const run = async (id: number): Promise<[boolean, string, string]> => {
    const r = await e.run({type: 'terminalShow', id, title: 'T'});
    const s = readFileSync(calls, 'utf8');
    rmSync(calls);
    return [r.ok, r.message, s.trim()];
  };
  const opened = await run(1);
  assert.deepEqual([opened[0], opened[2]], [true, 'terminal.sh show --id 1 --panel']);
  const focused = await run(2);
  assert.equal(focused[0], true);
  assert.match(focused[2], /terminal\.sh show --id 2 --panel .*tab focus w1:t3/);
  const refused = await run(3);
  assert.equal(refused[0], false);
  assert.match(refused[1], /is open first/);
});

test('the file: a change shows, a file that cannot be read keeps the last list and says so, a removed file empties it', async () => {
  const dir = join(root, 'live');
  mkdirSync(join(dir, 'sessions'), {recursive: true});
  const file = join(dir, 'terminals.json');
  const put = (text: string): void => { writeFileSync(`${file}.tmp`, text); renameSync(`${file}.tmp`, file); };
  put(JSON.stringify({v: 1, next_id: 2, terminals: [WAITING]}));
  const live = new LiveSource({laneDirs: [], sessionDir: join(dir, 'sessions'), ghStatusPath: join(dir, 'gh', 'status.json'), sessionToJson: async () => '{}', pollMs: 30, debounceMs: 5, watch: false, clockMs: 60_000, terminalsPath: file});
  const states = (): string => (live.current().terminals ?? []).map((t) => t.state).join(' ');
  const until = async (ok: () => boolean, what: string): Promise<void> => { for (let i = 0; i < 200; i++) { if (ok()) return; await new Promise((r) => { setTimeout(r, 20); }); } assert.fail(what); };
  const problem = (): boolean => (live.current().problems ?? []).some((p) => p.includes('terminals.json'));
  try {
    assert.equal(states(), 'waiting', 'the first snapshot has it');
    put(JSON.stringify({v: 1, next_id: 2, terminals: [{...WAITING, state: 'running'}]}));
    await until(() => states() === 'running', 'the start shows');
    put('{"v":1,"term');
    await until(problem, 'the problem shows');
    assert.equal(states(), 'running', 'the last good list stays');
    rmSync(file);
    await until(() => states() === '' && !problem(), 'the list is empty');
  } finally { live.close(); }
});

test('the card of an ended step does not say that the user must do it', () => {
  const text = (title: string): string => {
    const [m] = moves(snapOf([], [{...need(3), title}]), '');
    assert.ok(m);
    return reasonOf(m).text;
  };
  assert.match(text('Your turn: Mount the disk'), /Only you can do it: go to its pane\./);
  for (const title of ['Failed: Mount the disk (exit 32)', 'Done: Mount the disk']) assert.equal(text(title), 'It needs root.');
});
