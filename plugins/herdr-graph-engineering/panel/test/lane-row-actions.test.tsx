// The button at the end of the selected lane row: [move to DONE] (MERGED), [start] (QUEUED), [move to CLOSED]
// (DONE), [dispose of worktree] (CLOSED). Only the selected row has it; a click acts where it is drawn; the
// ones that end something ask [confirm?] first; the row stays one line at any width.
import assert from 'node:assert/strict';
import {chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, type Row} from '../src/model/rows.js';
import type {Lane, Section, ViewSnapshot} from '../src/model/types.js';
import {mockEffects, realEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL, interactiveAt, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const PR = base.prs[0]!;
const mk = (lane: string, section: Section, extra: Partial<Lane> = {}): Lane =>
  ({...base, lane, section, state: section, nodes: [], attention: [], recent: [], prs: [], goal: null, question: '', questions: [], owner: 'graph', finished: true, closed: section === 'closed' ? '2026-11-30T20:00:00Z' : null, ...extra});
const LANES: readonly Lane[] = [
  mk('q-one', 'queued', {start: {after: 'user', text: 'starts when the user says so', brief: '', error: ''}}), mk('q-two', 'queued'),
  mk('m-one', 'merged'), mk('m-two', 'merged'), mk('d-one', 'done'), mk('d-two', 'done'), mk('c-one', 'closed'), mk('c-two', 'closed'),
];
const CASES = [
  {section: 'merged', one: 'm-one', two: 'm-two', label: '[move to DONE]', effect: 'doneLane', confirm: true},
  {section: 'queued', one: 'q-one', two: 'q-two', label: '[start]', effect: 'startLane', confirm: false},
  {section: 'done', one: 'd-one', two: 'd-two', label: '[move to CLOSED]', effect: 'closeLane', confirm: true},
  {section: 'closed', one: 'c-one', two: 'c-two', label: '[dispose of worktree]', effect: 'disposeWorktree', confirm: true},
] as const;
const snapOf = (lanes: readonly Lane[]): ViewSnapshot => ({...FIXTURE, needs: [], lanes});
const SNAP = snapOf(LANES);

function ctxFor(state: PanelState, snap = SNAP, width = 90): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: width, detail: null}, now: snap.now};
}
const headOf = (rows: readonly Row[], name: string): number => rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === name);
const at = (name: string, snap = SNAP): PanelState => ({...INITIAL, cursorId: ctxFor(INITIAL, snap).rows[headOf(ctxFor(INITIAL, snap).rows, name)]!.id});
/** A click `back` columns from the right end of the row of `name`. */
function click(state: PanelState, name: string, back: number, snap = SNAP, width = 90): [PanelState, Effect | null] {
  const ctx = ctxFor(state, snap, width);
  return update(state, {type: 'click', line: headOf(ctx.rows, name), col: width - back}, ctx);
}
/** The lines of the mounted panel with the cursor on `name`. */
function drawn(name: string, columns = 92, snap = SNAP, extra: Partial<PanelState> = {}): string[] {
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns, rows: 50}} mouse={false} initial={{...at(name, snap), ...extra}} />);
  const lines = strip(app.lastFrame()).split('\n');
  app.unmount();
  return lines;
}
const lineOf = (lines: readonly string[], name: string): string => lines.find((l) => l.includes(`▸ ${name}`) || l.includes(`▾ ${name}`)) ?? '';

for (const c of CASES) {
  test(`${c.section}: only the selected row shows ${c.label}, at its right end`, () => {
    const lines = drawn(c.one);
    assert.ok(lineOf(lines, c.one).trimEnd().endsWith(c.label), lineOf(lines, c.one));
    assert.ok(!lineOf(lines, c.two).includes('['), `not selected: ${lineOf(lines, c.two)}`);
    for (const o of CASES) if (o !== c) assert.ok(!lineOf(lines, o.one).includes('['), `another section: ${lineOf(lines, o.one)}`);
    assert.ok(lineOf(drawn(c.two), c.two).trimEnd().endsWith(c.label), 'the button goes with the selection');
  });

  test(`${c.section}: a click on ${c.label} ${c.confirm ? 'asks [confirm?], a click on that' : 'at once'} runs ${c.effect}`, () => {
    let [s, e] = click(at(c.one), c.one, 2);
    if (c.confirm) {
      assert.equal(e, null, 'the first click only asks');
      assert.match(lineOf(drawn(c.one, 92, SNAP, {noteArmed: s.noteArmed}), c.one).trimEnd(), /\[confirm\?\]$/);
      assert.match(s.message, /\[confirm\?\]/);
      // the first column of [confirm?] is still on it
      [s, e] = click(s, c.one, '[confirm?]'.length);
      assert.equal(s.noteArmed, null);
    }
    assert.equal(e?.type, c.effect);
    assert.equal(e && 'lane' in e ? e.lane?.lane : null, c.one);
  });

  test(`${c.section}: a click there on an unselected row selects it only; one left of the button does not act`, () => {
    const [s, e] = click(at(c.two), c.one, 2);
    assert.equal(e, null);
    assert.equal(s.noteArmed, null);
    assert.equal(s.cursorId, at(c.one).cursorId);
    const [left, none] = click(at(c.one), c.one, c.label.length + 1);
    assert.equal(none, null);
    assert.equal(left.noteArmed, null);
  });

  test(`${c.section}: the pointer is a hand on the button`, () => {
    const s = at(c.one);
    const ctx = ctxFor(s);
    assert.equal(interactiveAt(s, headOf(ctx.rows, c.one), 88, ctx), true);
  });
}

test('an armed button: Esc, x or a click elsewhere cancels it, and the mouse moving keeps it', () => {
  const [armed] = click(at('d-one'), 'd-one', 2);
  assert.ok(armed.noteArmed);
  const ctx = ctxFor(armed);
  assert.equal(update(armed, {type: 'hover', line: 0, col: 0}, ctx)[0].noteArmed, armed.noteArmed);
  assert.deepEqual([update(armed, {type: 'back'}, ctx)[0].noteArmed, update(armed, {type: 'back'}, ctx)[1]], [null, null]);
  const [x, none] = update(armed, {type: 'close'}, ctx);
  assert.equal(none, null, 'x never confirms the button: it asks its own question');
  assert.deepEqual([x.noteArmed, x.popup?.kind], [null, 'confirm']);
  const [other, e] = click(armed, 'm-one', 2);
  assert.deepEqual([other.noteArmed, e], [null, null]);
});

test('a lane that moves on while its button asks: the next click asks again, for the new action', () => {
  const [armed] = click(at('m-one'), 'm-one', 2);
  const moved = snapOf(LANES.map((l) => (l.lane === 'm-one' ? mk('m-one', 'done') : l)));
  const [s, e] = click(armed, 'm-one', 2, moved);
  assert.equal(e, null, 'a yes to [move to DONE] never closes the lane');
  assert.ok(s.noteArmed);
  assert.equal(click(s, 'm-one', 2, moved)[1]?.type, 'closeLane');
});

test('a button that can do nothing is grey and a click says why; [start] needs no orchestrator', () => {
  const snap = snapOf(LANES.map((l) => ({...l, owner: ''})));
  for (const name of ['m-one', 'd-one']) {
    const [s, e] = click(at(name, snap), name, 2, snap);
    assert.deepEqual([e, s.noteArmed], [null, null]);
    assert.match(s.message, new RegExp(`no orchestrator owns ${name}`));
  }
  assert.equal(click(at('q-one', snap), 'q-one', 2, snap)[1]?.type, 'startLane');
});

test('an open and a closed lane of one name: the click acts on the row under it', () => {
  const snap = snapOf([mk('twin', 'queued'), mk('twin', 'closed', {idea: 'the old one'})]);
  const ctx = ctxFor(INITIAL, snap);
  const line = ctx.rows.findIndex((r) => r.kind === 'lane' && r.lane.section === 'closed');
  const s: PanelState = {...INITIAL, cursorId: ctx.rows[line]!.id};
  const [armed] = update(s, {type: 'click', line, col: 88}, ctx);
  const [, e] = update(armed, {type: 'click', line, col: 88}, ctx);
  assert.equal(e?.type === 'disposeWorktree' ? e.lane.section : null, 'closed');
});

test('narrow: the selected row is one line, its name is cut before its button, and the click columns stay', () => {
  const long = 'a-very-long-lane-name-that-does-not-fit-beside-its-button';
  for (const c of CASES) {
    const snap = snapOf([mk(long, c.section, {prs: [PR]}), mk('zz-next', c.section)]);
    for (const columns of [36, 40, 50, 60, 80]) {
      const lines = drawn(long, columns, snap);
      const i = lines.findIndex((l) => l.includes('▸ a-very') || l.includes('▾ a-very'));
      assert.ok(i >= 0, `${c.section} ${columns}: the name shows`);
      const line = lines[i]!;
      assert.ok(line.trimEnd().endsWith(c.label), `${c.section} ${columns}: ${line}`);
      assert.ok(line.trimEnd().length <= columns, `${c.section} ${columns}: ${line.length}`);
      assert.ok(!lines[i + 1]!.includes('does-not-fit') && !lines[i + 1]!.includes(c.label), 'no second line');
      const w = columns - 2;
      assert.notDeepEqual(click(at(long, snap), long, 1, snap, w), [at(long, snap), null]);
    }
  }
});

test('too narrow for a name and the button: the button goes, the name stays, nothing hidden is clicked', () => {
  const s = at('c-one');
  const [next, e] = click(s, 'c-one', 2, SNAP, 26);
  assert.deepEqual([next.noteArmed, e], [null, null]);
});

test('each drawn cell of a button is one a click acts on, and the cells beside it are not (one column of margin)', () => {
  for (const c of CASES) {
    const from = lineOf(drawn(c.one), c.one).indexOf(c.label) - 1;
    const acts = (col: number): boolean => { const [s, e] = click(at(c.one), c.one, 90 - col); return e !== null || s.noteArmed !== null; };
    assert.deepEqual([acts(from - 1), acts(from), acts(from + c.label.length - 1), acts(from + c.label.length)], [false, true, true, false], c.section);
  }
});

test('the button shows its effect: … while it runs, ✓ or ✗ after it; a press while it runs sends nothing', () => {
  const key = `start:lane:${laneKey(LANES[0] as Lane)}`;
  const pending = new Map([[key, 'startLane' as const]]);
  assert.match(lineOf(drawn('q-one', 92, SNAP, {pending}), 'q-one').trimEnd(), /\[start …\]$/);
  for (const [ok, mark] of [[true, '✓'], [false, '✗']] as const) {
    assert.ok(lineOf(drawn('q-one', 92, SNAP, {outcomes: new Map([[key, {ok, message: ''}]])}), 'q-one').trimEnd().endsWith(`[start ${mark}]`));
  }
  const [s, e] = click({...at('q-one'), pending}, 'q-one', 2);
  assert.deepEqual([e, s.message], [null, 'already running']);
});

// ---- the effects ----

const dir = mkdtempSync(join(tmpdir(), 'panel-row-actions-'));
after(() => rmSync(dir, {recursive: true, force: true}));
/** Runs an effect with a stub script that prints `out` and exits `code`; the outcome and the arguments. */
async function ran(effect: Effect, name: string, out: string, code = 0): Promise<{readonly ok: boolean; readonly message: string; readonly args: string}> {
  const log = join(dir, 'args');
  writeFileSync(log, '');
  writeFileSync(join(dir, name), `#!/usr/bin/env bash\nprintf '%s ' "$@" >"${log}"\nprintf '%b\\n' "${out}"\nexit ${code}\n`);
  chmodSync(join(dir, name), 0o755);
  const r = await realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, XDG_STATE_HOME: dir}}).run(effect);
  return {ok: r.ok, message: r.message, args: readFileSync(log, 'utf8').trim()};
}

test('[start]: lane.sh set --key after --value now, with no orchestrator between; a refusal is said', async () => {
  const lane = mk('q-one', 'queued');
  const r = await ran({type: 'startLane', lane}, 'lane.sh', 'AFTER q-one now');
  assert.deepEqual([r.ok, r.args], [true, `set --repo ${lane.root} --lane q-one --key after --value now`]);
  assert.match(r.message, /q-one starts/);
  const no = await ran({type: 'startLane', lane}, 'lane.sh', 'NOT QUEUED: lane q-one has started', 6);
  assert.equal(no.ok, false);
  assert.match(no.message, /NOT QUEUED: lane q-one has started/);
});

test('[dispose of worktree]: engine.sh dispose-worktree --yes, never --force; removed, nothing left, and kept are said', async () => {
  const lane = mk('c-one', 'closed');
  const gone = await ran({type: 'disposeWorktree', lane}, 'engine.sh', 'WORKTREE REMOVED c-one: /w/c-one');
  assert.deepEqual([gone.ok, gone.args], [true, `dispose-worktree --repo ${lane.root} --lane c-one --yes`]);
  assert.match(gone.message, /removed \/w\/c-one/);
  const none = await ran({type: 'disposeWorktree', lane}, 'engine.sh', 'NO WORKTREE c-one: nothing to remove');
  assert.equal(none.ok, true);
  assert.match(none.message, /c-one has no worktree left/);
  const kept = await ran({type: 'disposeWorktree', lane}, 'engine.sh', 'WORKTREE REMOVED c-one: /w/extra\\nKEPT /w/c-one: the checkout has uncommitted changes', 6);
  assert.equal(kept.ok, false);
  assert.match(kept.message, /not removed: \/w\/c-one: the checkout has uncommitted changes/);
});

test('--mock runs neither: it names the command', async () => {
  assert.match((await mockEffects.run({type: 'startLane', lane: mk('q-one', 'queued')})).message, /^mock: lane\.sh set --lane q-one --key after --value now/);
  assert.match((await mockEffects.run({type: 'disposeWorktree', lane: mk('c-one', 'closed')})).message, /^mock: engine\.sh dispose-worktree --lane c-one/);
});
