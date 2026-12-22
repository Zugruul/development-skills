// [address all] on the NEEDS YOU header, left of [collapse][expand] (and key N): one message per orchestrator,
// with every open NEEDS YOU item it owns as a "Start NEEDS YOU item v1" block. An orchestrator entry
// with a prompt (only the user can type it) is left out. It is sent by herdr agent prompt, which submits.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {ADDRESS_ALL_MARK, addressAllButton, buildRows, groupButtons, type Row} from '../src/model/rows.js';
import {addressAllMessage} from '../src/model/start-message.js';
import type {OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {realEffects} from '../src/source/effects.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const RELOAD: OrchestratorNeed = {session: 'graph', id: 4, title: 'reload plugins (1.2.3)', text: 'Run /reload-plugins so the new version runs', prompts: ['/reload-plugins'], orchestrator: 'graph-main'};
const PLAIN: OrchestratorNeed = {session: 'graph', id: 5, title: 'Pick a release day', text: 'Pick a release day', prompts: [], orchestrator: 'graph-main'};
const SNAP: ViewSnapshot = {...FIXTURE, needs: [RELOAD, PLAIN]};

function ctxFor(state: PanelState, columns = 80): Context {
  const rows = buildRows(SNAP, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(SNAP.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, 40, state.mode), needs: SNAP.needs, now: SNAP.now};
}
const header = (rows: readonly Row[]) => rows.find((r): r is Extract<Row, {kind: 'header'}> => r.kind === 'header' && r.section === 'needs');
type AddressAll = Extract<Effect, {type: 'addressAll'}>;

test('header: [address all] on the NEEDS YOU header only, left of [collapse][expand]', () => {
  const ctx = ctxFor(INITIAL);
  const w = ctx.layout.listWidth;
  const h = header(ctx.rows);
  assert.ok(h);
  assert.equal(ADDRESS_ALL_MARK, '[N address all]', 'key and word');
  const all = addressAllButton(h, w);
  const fold = groupButtons(h, w);
  assert.ok(all && fold.length > 0, 'both show');
  assert.equal(fold[fold.length - 1]?.to, w, 'the fold buttons end the header');
  assert.deepEqual(all, {text: ADDRESS_ALL_MARK, from: fold[0]!.from - 1 - ADDRESS_ALL_MARK.length, to: fold[0]!.from - 1}, 'it sits left of them, one space between');
  assert.deepEqual(addressAllButton({...h, collapse: false, expand: false}, w), {text: ADDRESS_ALL_MARK, from: w - ADDRESS_ALL_MARK.length, to: w}, 'no fold buttons: it ends the header');
  for (const r of ctx.rows) if (r.kind === 'header' && r.section !== 'needs') assert.equal(addressAllButton(r, w), null, r.section);
  assert.equal(addressAllButton(h, 'NEEDS YOU (9)'.length + 5), null, 'too narrow: it does not show');
});

test('intent: a click on it and key N send every open item, one message per orchestrator; a prompt entry is left out', () => {
  const ctx = ctxFor(INITIAL);
  const h = header(ctx.rows);
  assert.ok(h);
  const btn = addressAllButton(h, ctx.layout.listWidth);
  assert.ok(btn);
  const [, click] = update(INITIAL, {type: 'click', line: ctx.rows.indexOf(h), col: btn.from + 1}, ctx);
  const [, key] = update(INITIAL, {type: 'addressAll'}, ctx);
  assert.deepEqual(click, key);
  const e = key as AddressAll;
  assert.equal(e.type, 'addressAll');
  const owners = new Set(e.sends.map((s) => s.owner));
  assert.equal(owners.size, e.sends.length, 'one message per orchestrator');
  const all = e.sends.map((s) => s.message).join('\n');
  assert.ok(all.includes('id: 5'), 'the plain orchestrator entry is in it');
  assert.ok(!all.includes('/reload-plugins so'), 'the entry with a prompt is left for the user');
  const needsLanes = SNAP.lanes.filter((l) => l.section === 'needs');
  for (const l of needsLanes) assert.ok(all.includes(`lane: ${l.lane} (`), l.lane);
  const total = e.sends.reduce((n, s) => n + s.count, 0);
  assert.equal(all.split('Start NEEDS YOU item v1').length - 1, total, 'one block per item');
  for (const s of e.sends) assert.ok(s.message.startsWith(`Address all NEEDS YOU items v1\ncount: ${s.count}\n`));
});

test('message: the cap leaves items out and says how many', () => {
  const ctx = ctxFor(INITIAL);
  const l = SNAP.lanes.find((x) => x.section === 'needs');
  assert.ok(l);
  const big = 'x'.repeat(3000);
  const items = Array.from({length: 40}, (_, i) => ({kind: 'lane-question' as const, id: i + 1, lane: l, title: `q${i}`, text: big, since: null}));
  const m = addressAllMessage(items, ctx.now ?? '');
  assert.ok(Buffer.byteLength(m) <= 64 * 1024 + 200);
  assert.match(m, /\d+ more item\(s\) not in this message/);
});

test('effect: each message goes by hx.sh agent prompt (which submits), and a failure stops the rest', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'address-all-'));
  try {
    // a stand-in hx.sh: logs each call; owner "bad" fails
    writeFileSync(join(dir, 'hx.sh'), 'printf "%s|%s|%s|%s\\n" "$1" "$2" "$3" "$4" >>"$(dirname "$0")/log"; [ "$3" != bad ]\n');
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: process.env});
    const r = await fx.run({type: 'addressAll', sends: [{owner: 'a', count: 2, message: 'M1'}, {owner: 'b', count: 1, message: 'M2'}]});
    assert.deepEqual(r, {ok: true, message: 'address all: 2 items sent to a, 1 item sent to b'});
    assert.deepEqual(readFileSync(join(dir, 'log'), 'utf8').trim().split('\n'), ['agent|prompt|a|M1', 'agent|prompt|b|M2']);
    rmSync(join(dir, 'log'));
    const f = await fx.run({type: 'addressAll', sends: [{owner: 'a', count: 1, message: 'M1'}, {owner: 'bad', count: 1, message: 'M2'}, {owner: 'c', count: 1, message: 'M3'}]});
    assert.equal(f.ok, false);
    assert.match(f.message, /^1 item sent to a; could not reach bad/);
    assert.deepEqual(readFileSync(join(dir, 'log'), 'utf8').trim().split('\n'), ['agent|prompt|a|M1', 'agent|prompt|bad|M2'], 'nothing after the failure');
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('screen: the NEEDS YOU header shows [address all] left of [collapse], and N sends', async () => {
  const sent: Effect[] = [];
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(SNAP)} effects={{run: async (x) => { sent.push(x); return OK; }}} size={{columns: 80, rows: 30}} mouse={false} />);
  await new Promise((r) => setTimeout(r, 5));
  assert.match(strip(app.lastFrame()), /NEEDS YOU \(\d+\) ▾.*\[N address all\] \[collapse\]/);
  app.stdin.write('N');
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(sent[0]?.type, 'addressAll');
  app.unmount();
});

test('screens: key N sends the same message on the epics and the standup screen as on the control screen', () => {
  const [, control] = update(INITIAL, {type: 'addressAll'}, ctxFor(INITIAL));
  assert.equal(control?.type, 'addressAll');
  for (const screen of ['epics', 'standup'] as const) {
    const st: PanelState = {...INITIAL, screen};
    const [next, e] = update(st, {type: 'addressAll'}, ctxFor(st));
    assert.deepEqual(e, control, screen);
    assert.doesNotMatch(next.message, /acts on the control screen/, screen);
  }
});

test('screen: on the epics screen, N sends the address-all message', async () => {
  const sent: Effect[] = [];
  const app = render(<App initial={{needsOpen: true, screen: 'epics'}} source={new MockSource(SNAP)} effects={{run: async (x) => { sent.push(x); return OK; }}} size={{columns: 80, rows: 30}} mouse={false} />);
  await new Promise((r) => setTimeout(r, 5));
  app.stdin.write('N');
  await new Promise((r) => setTimeout(r, 10));
  assert.doesNotMatch(strip(app.lastFrame()), /acts on the control screen/);
  const e = sent.find((x): x is AddressAll => x.type === 'addressAll');
  assert.ok(e, 'an addressAll effect is sent');
  assert.ok(e.sends.every((s) => s.message.startsWith('Address all NEEDS YOU items v1\n')));
  app.unmount();
});
