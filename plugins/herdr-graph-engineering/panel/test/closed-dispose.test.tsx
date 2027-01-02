// The CLOSED group's [dispose all worktrees] (W): shown only while a CLOSED lane has a kept worktree
// (view.json kept_worktrees), its place and drop order beside [remove some][remove all][configure], the
// two-press arm, and its effect: engine.sh dispose-worktree once per lane, which never removes a lane.
import assert from 'node:assert/strict';
import {chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import type {Key} from 'ink';
import {KEY_HELP, keyToIntent} from '../src/input/keys.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, closedAvailable, closedButtonParts, CONFIRM_MARK, moreText, type ClosedPart, type Row} from '../src/model/rows.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mockEffects, realEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
import {closedMarksOf} from '../src/state/update.js';
import {createStore} from '../src/state/store.js';
import {RowView} from '../src/ui/RowView.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const ALL = '[dispose all worktrees]';
const base = FIXTURE.lanes.find((l) => l.section === 'closed') as Lane;
const mk = (lane: string, kept?: number, extra: Partial<Lane> = {}): Lane =>
  ({...base, lane, root: '/r/a', repo: 'a', ...(kept === undefined ? {} : {kept_worktrees: kept}), ...extra});
const snapOf = (lanes: readonly Lane[]): ViewSnapshot => ({...FIXTURE, needs: [], lanes});
function ctxFor(state: PanelState, snap: ViewSnapshot, width = 90): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: width, detail: null}, now: '2026-12-04T18:30:12Z', panelTab: ''};
}
const W = keyToIntent('W', {} as Key, 'list') as never;
const ESC = keyToIntent('', {escape: true} as Key, 'list') as never;
type Dispose = Extract<Effect, {type: 'disposeWorktrees'}>;
function buttonLine(rows: readonly Row[], width: number, state: PanelState = INITIAL): {readonly line: number; readonly row: Row; readonly parts: readonly ClosedPart[]} {
  const line = rows.findIndex((r) => (r.kind === 'more' && r.buttons) || r.kind === 'closedbar');
  const row = rows[line] as Row;
  const parts = row.kind === 'more' && row.buttons ? closedButtonParts(row.buttons, width, 1 + moreText(row.hidden).length, closedMarksOf(state))
    : row.kind === 'closedbar' ? closedButtonParts(row, width, 0, closedMarksOf(state)) : [];
  return {line, row, parts};
}
const texts = (rows: readonly Row[], width: number): string => buttonLine(rows, width).parts.map((p) => p.text).join('');

test('the button shows only while a CLOSED lane has a kept worktree', () => {
  const width = 90;
  assert.equal(texts(ctxFor(INITIAL, snapOf([mk('a', 1), mk('b', 0)])).rows, width), `${ALL}[remove some][remove all][configure]`);
  for (const lanes of [[mk('a', 0)], [mk('a')], [mk('a', 0), mk('open', 1, {section: 'done'})]]) {
    assert.equal(texts(ctxFor(INITIAL, snapOf(lanes)).rows, width), '[remove some][remove all][configure]');
    assert.equal(closedAvailable(lanes, 'dispose'), false);
  }
  assert.equal(closedAvailable([mk('a', 1)], 'dispose'), true);
});

test('narrow: [dispose all worktrees] drops first, so the other buttons keep the widths they had', () => {
  const have = {remove: true, dispose: true};
  const at = (width: number, lead = 0): string => closedButtonParts(have, width, lead).map((p) => p.text).join('');
  assert.equal(at(59), `${ALL}[remove some][remove all][configure]`);
  assert.equal(at(58), '[remove some][remove all][configure]');
  assert.equal(at(36), '[remove some][remove all][configure]');
  assert.equal(at(35), '[remove some][remove all]');
  assert.equal(at(24), '[remove all]');
  assert.equal(closedButtonParts(have, 80, 0).at(-1)?.to, 80, 'right-aligned');
  // 858 lanes in the pane of the user's screenshot (82 columns): no room beside "more", so a line of its own holds all four
  const many = snapOf(Array.from({length: 858}, (_, i) => mk(`c${i}`, i === 0 ? 1 : 0)));
  const bar = buttonLine(ctxFor(INITIAL, many, 82).rows, 82);
  assert.equal(bar.row.kind, 'closedbar');
  assert.equal(bar.parts[0]?.text, ALL);
  const wide = buttonLine(ctxFor(INITIAL, many, 120).rows, 120);
  assert.equal(wide.row.kind, 'more', 'wide: on the more line');
  assert.equal(strip(render(<RowView row={wide.row} selected={false} width={120} />).lastFrame()).indexOf(ALL), wide.parts[0]?.from, 'drawn where the click is tested');
});

test('W twice: the first press arms, the second gives every CLOSED lane with a kept worktree, also those the filter and the fold hide', () => {
  const lanes = [...Array.from({length: 9}, (_, i) => mk(`c${i}`, i % 2)), mk('open', 1, {section: 'done'})];
  const state = {...INITIAL, filter: 'c1'};
  const ctx = ctxFor(state, snapOf(lanes));
  const [armed, none] = update(state, W, ctx);
  assert.equal(none, null, 'the first press removes nothing');
  assert.equal(armed.armed?.button, 'dispose');
  assert.match(armed.message, /^W again or a click on \[confirm\?\] removes 4 kept worktrees, only where no work would be lost; the lanes stay in CLOSED; Esc cancels$/);
  assert.equal(buttonLine(ctx.rows, 90, armed).parts[0]?.text, CONFIRM_MARK);
  const [sent, e] = update(armed, W, ctx);
  assert.equal(sent.armed, null);
  assert.equal((e as Dispose).type, 'disposeWorktrees');
  assert.deepEqual((e as Dispose).lanes.map((l) => l.lane), ['c1', 'c3', 'c5', 'c7']);
  assert.equal(update(armed, ESC, ctx)[0].armed, null, 'Esc cancels');
  assert.equal(update(armed, keyToIntent('X', {} as Key, 'list') as never, ctx)[0].armed?.button, 'all', 'another button arms that one');
});

test('a click arms it and a click on [confirm?] runs it; W works while the button has no room', () => {
  const ctx = ctxFor(INITIAL, snapOf([mk('a', 1)]));
  const first = buttonLine(ctx.rows, 90);
  const [armed] = update(INITIAL, {type: 'click', line: first.line, col: first.parts[0]?.from ?? 0}, ctx);
  assert.equal(armed.armed?.button, 'dispose');
  const ask = buttonLine(ctx.rows, 90, armed).parts[0];
  assert.equal((update(armed, {type: 'click', line: first.line, col: ask?.from ?? 0}, ctx)[1] as Dispose).type, 'disposeWorktrees');
  const narrow = ctxFor(INITIAL, snapOf([mk('a', 1)]), 40);
  assert.ok(!texts(narrow.rows, 40).includes('dispose'));
  const [s] = update(INITIAL, W, narrow);
  assert.match(s.message, /removes 1 kept worktree, /);
  assert.equal((update(s, W, narrow)[1] as Dispose).lanes.length, 1);
});

test('no kept worktree: W says so and arms nothing; while it runs, W says that', () => {
  const [s, e] = update(INITIAL, W, ctxFor(INITIAL, snapOf([mk('a', 0)])));
  assert.deepEqual([s.armed, s.message, e], [null, 'no closed lane has a kept worktree', null]);
  const running = {...INITIAL, pending: new Map([['closed:dispose', 'disposeWorktrees' as const]])};
  const [r, e2] = update(running, W, ctxFor(running, snapOf([mk('a', 1)])));
  assert.deepEqual([r.armed, r.message, e2], [null, 'already running', null]);
});

test('a refresh after which no lane has a kept worktree disarms it', () => {
  let snap = snapOf([mk('a', 1)]);
  const store = createStore(INITIAL, (st) => ctxFor(st, snap), {run: async () => ({ok: true, message: 'ok'})});
  store.dispatch(W);
  assert.equal(store.getState().armed?.button, 'dispose');
  snap = snapOf([mk('a', 0)]);
  store.reconcile(snap);
  assert.equal(store.getState().armed, null);
});

test('parse-view reads kept_worktrees; the help names W', () => {
  const lane = (extra: object): Lane => parseView(JSON.stringify([{view_version: 1, lane: 'a', section: 'closed', root: '/r', ...extra}])).lanes[0] as Lane;
  assert.equal(lane({kept_worktrees: 2}).kept_worktrees, 2);
  assert.equal(lane({}).kept_worktrees, undefined, 'an older view');
  assert.equal(lane({kept_worktrees: 'x'}).kept_worktrees, undefined);
  assert.ok(KEY_HELP.some(([k, text]) => k.split(' ').includes('W') && text.includes(ALL)));
});

// ---- the effect ----

const dir = mkdtempSync(join(tmpdir(), 'panel-dispose-all-'));
after(() => rmSync(dir, {recursive: true, force: true}));
/** Runs the effect with a stub engine.sh that answers by lane name; every call it got, one line each. */
async function ran(names: readonly string[]): Promise<{readonly ok: boolean; readonly message: string; readonly calls: readonly string[]}> {
  const log = join(dir, 'calls');
  writeFileSync(log, '');
  writeFileSync(join(dir, 'engine.sh'), `#!/usr/bin/env bash
echo "$*" >>"${log}"
case "$5" in
ok*) echo "WORKTREE REMOVED $5: /w/$5" ;;
two*) echo "WORKTREE REMOVED $5: /w/$5"; echo "WORKTREE REMOVED $5: /w/$5-b" ;;
none*) echo "NO WORKTREE $5: nothing to remove" ;;
dirty*) echo "KEPT /w/$5: the checkout has uncommitted changes"; exit 6 ;;
local*) echo "KEPT /w/$5: 2 commit(s) not pushed"; exit 6 ;;
ignored*) echo "KEPT /w/$5: ignored files that are not build output: a.env"; exit 6 ;;
busy*) echo "KEPT /w/$5: agent mine works in it"; exit 6 ;;
odd*) echo "KEPT /w/$5: locked"; exit 6 ;;
*) echo "NOT REMOVED: READ FAILED (herdr agent list)"; exit 6 ;;
esac
`);
  chmodSync(join(dir, 'engine.sh'), 0o755);
  const r = await realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, XDG_STATE_HOME: dir}}).run({type: 'disposeWorktrees', lanes: names.map((n) => mk(n, 1))});
  return {ok: r.ok, message: r.message, calls: readFileSync(log, 'utf8').split('\n').filter(Boolean)};
}

test('the effect: dispose-worktree once per lane, never --force, never a clear; then one summary', async () => {
  const r = await ran(['ok1', 'ok2']);
  assert.deepEqual(r.calls, ['ok1', 'ok2'].map((n) => `dispose-worktree --repo /r/a --lane ${n} --yes`));
  assert.deepEqual([r.ok, r.message], [true, 'disposed 2 worktrees']);
  assert.equal((await ran(['ok1'])).message, 'disposed 1 worktree');
  assert.equal((await ran(['two'])).message, 'disposed 2 worktrees', 'a lane can have a second checkout');
});

test('the effect: a worktree with work is skipped with the reason, and the next lane still goes', async () => {
  const one = await ran(['dirty1', 'ok1', 'dirty2']);
  assert.equal(one.calls.length, 3);
  assert.deepEqual([one.ok, one.message], [true, 'disposed 1 worktree (2 skipped: unsaved changes)']);
  assert.equal((await ran(['ok1', 'dirty1', 'dirty2', 'local1', 'ignored1', 'busy1', 'odd1'])).message,
    'disposed 1 worktree (6 skipped: 2 unsaved changes, 1 unpushed commits, 1 ignored files, 1 in use, 1 other reason)');
});

test('the effect: folders already gone are said; a failed lane is no success and names the first one', async () => {
  assert.deepEqual(await ran(['none1', 'none2']).then((r) => [r.ok, r.message]), [true, 'disposed 0 worktrees (2 already gone)']);
  const bad = await ran(['x1', 'ok1', 'x2']);
  assert.deepEqual([bad.ok, bad.message], [false, 'disposed 1 worktree (2 failed: x1: NOT REMOVED: READ FAILED (herdr agent list))']);
});

test('the mock effect removes nothing and says what would run', async () => {
  const r = await mockEffects.run({type: 'disposeWorktrees', lanes: [mk('a', 1), mk('b', 1)]});
  assert.match(r.message, /^mock: engine\.sh dispose-worktree for 2 CLOSED lanes/);
});
