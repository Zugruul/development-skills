// The CLOSED group's [remove all], [remove some] and [configure]: their place at the bottom right of the
// section (on the "… N more" line, else on a line of their own), the header and its drop order,
// the two-click arm, the target orchestrator, the fixed-size message with its snapshot hash (the same
// hash as lane.sh clear-closed: tests/fixtures/closed-snapshot), and the view fields they read.
import assert from 'node:assert/strict';
import {readFileSync, realpathSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, closedAvailable, closedButtonParts, closedHeaderParts, CONFIRM_MARK, moreText, NO_CLOSED_MARKS, type ClosedMarks, type ClosedPart, type Row} from '../src/model/rows.js';
import {closedMessage, keepSeen, MESSAGE_MAX, missingCloseId, snapshotHash, snapshotLines, sortBytes} from '../src/model/closed-message.js';
import {closedTargets} from '../src/model/closed-target.js';
import type {Lane, Orchestrator, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {createStore} from '../src/state/store.js';
import {RowView} from '../src/ui/RowView.js';

// the plugin folder: through node_modules, which a copied panel (tests/section-panel-ink.sh) links to the real one
const SNAP_DIR = fileURLToPath(new URL('../../tests/fixtures/closed-snapshot/', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const ORCH: readonly Orchestrator[] = [
  {name: 'graph', session: 'graph', status: 'idle', pane: 'w1:p1', tab: 'w1:t1'},
  {name: 'graph-2', session: 'two', status: 'idle', pane: 'w2:p1', tab: 'w2:t1'},
];
const base = FIXTURE.lanes.find((l) => l.section === 'closed') as Lane;
/** n closed lanes in repository `root`, newest first by close time, each with a close id. */
function closedLanes(n: number, root = '/r/a', extra: Partial<Lane> = {}): Lane[] {
  return Array.from({length: n}, (_, i) => ({...base, lane: `c${root.length}-${i}`, root, repo: root, owner: 'graph',
    closed: new Date(Date.UTC(2026, 10, 1) - i * 60_000).toISOString().replace('.000', ''),
    close_id: `2026-11-01T00:00:00Z-${i.toString(16).padStart(16, '0')}`, orchestrators: ORCH,
    closed_keep: {value: '50', from: 'repository'}, ...extra}));
}
const openLane = (extra: Partial<Lane> = {}): Lane => ({...(FIXTURE.lanes.find((l) => l.section === 'working') as Lane), orchestrators: ORCH, ...extra});
const snapOf = (lanes: readonly Lane[]): ViewSnapshot => ({...FIXTURE, needs: [], lanes});

function ctxFor(state: PanelState, snap: ViewSnapshot, width = 90, panelTab = ''): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 60, listWidth: width, detail: null}, now: '2026-12-04T18:30:12Z', panelTab};
}
type Header = Extract<Row, {kind: 'header'}>;
const closedHeader = (rows: readonly Row[]): Header | undefined => rows.find((r): r is Header => r.kind === 'header' && r.section === 'closed');
const texts = (row: Header, width: number): string => {
  const p = closedHeaderParts(row, width);
  return [p.left, ...p.right.map((b) => b.text)].join('|');
};
/** The line of the CLOSED buttons (the "more" line with them, or the button line), its index and its buttons as drawn. */
function buttonLine(rows: readonly Row[], width: number, marks: ClosedMarks = NO_CLOSED_MARKS): {readonly line: number; readonly row: Row; readonly parts: readonly ClosedPart[]} {
  const line = rows.findIndex((r) => (r.kind === 'more' && r.buttons) || r.kind === 'closedbar');
  const row = rows[line] as Row;
  const parts = row.kind === 'more' && row.buttons ? closedButtonParts(row.buttons.remove, width, 1 + moreText(row.hidden).length, marks)
    : row.kind === 'closedbar' ? closedButtonParts(row.remove, width, 0, marks) : [];
  return {line, row, parts};
}
const armedMarks = (armed: PanelState['armed']): ClosedMarks => ({armed: armed?.button ?? null, state: () => null});
const key = (input: string, k: Partial<Key> = {}) => keyToIntent(input, k as Key, 'list');

test('snapshot: the shared fixture gives the hash of lane.sh clear-closed; bytewise order; the empty set', () => {
  const lines = readFileSync(`${SNAP_DIR}lines.txt`, 'utf8').split('\n').filter((l) => l !== '');
  assert.equal(snapshotHash(sortBytes(lines)), readFileSync(`${SNAP_DIR}hash.txt`, 'utf8').trim());
  assert.equal(snapshotHash(sortBytes([...lines].reverse())), readFileSync(`${SNAP_DIR}hash.txt`, 'utf8').trim());
  assert.equal(snapshotHash([]), readFileSync(`${SNAP_DIR}empty.txt`, 'utf8').trim());
  assert.deepEqual(sortBytes(['/r/ä\tx\t', '/r/b\tx\t', '/r/B\tx\t']), ['/r/B\tx\t', '/r/b\tx\t', '/r/ä\tx\t'], 'UTF-8 bytes, not locale order');
  const lanes = [...closedLanes(2), openLane()];
  assert.deepEqual(snapshotLines(lanes), sortBytes(closedLanes(2).map((l) => `${l.root}\t${l.lane}\t${l.close_id}`)), 'every CLOSED lane, nothing else');
});

test('the message: a fixed size under 1 KiB for 1, 25 and 500 repositories with paths of 4 KiB; every command', () => {
  const sizes = [1, 25, 500].map((repos) => {
    const lanes = Array.from({length: repos}, (_, i) => closedLanes(2, `/${'p'.repeat(4096)}/${i}`)).flat();
    const m = closedMessage('remove-all', '2026-12-04T18:30:12Z', lanes);
    assert.ok(Buffer.byteLength(m) < 1024, `${repos} repositories: ${Buffer.byteLength(m)} bytes`);
    assert.ok(!m.includes('pppp'), 'no repository path');
    assert.ok(!m.includes('c4098-0'), 'no lane name');
    for (const want of ['Closed lanes request v1', 'request: remove-all', 'at: 2026-12-04T18:30:12Z', `(${repos * 2} lanes, ${repos} repositories`,
      'lane.sh clear-closed --every-repo --list', 'lane.sh clear-closed --every-repo --all --expect-snapshot ', 'session.sh setting closed-keep <N|all> [--repo R]',
      'Follow "Closed lanes request" in references/closing.md.']) assert.ok(m.includes(want), want);
    return Buffer.byteLength(m) - String(repos * 2).length - String(repos).length;
  });
  assert.equal(new Set(sizes).size, 1, 'the same size, but for the counts');
  assert.ok(MESSAGE_MAX === 2048);
  const lanes = closedLanes(3);
  const hash = snapshotHash(snapshotLines(lanes));
  assert.ok(closedMessage('remove-some', 'T', lanes).includes(`snapshot: sha256:${hash} (3 lanes, 1 repositories`));
  assert.ok(closedMessage('remove-some', 'T', lanes).includes(`--expect-snapshot ${hash}`));
});

test('keep seen and missing close ids', () => {
  const lanes = [...closedLanes(1, '/r/a'), ...closedLanes(1, '/r/b', {closed_keep: {value: '25', from: 'user default'}}), openLane({root: '/r/c', closed_keep: {value: 'all', from: 'default'}})];
  assert.deepEqual(keepSeen(lanes), {smallest: '25', largest: 'all', hint: '25'});
  assert.deepEqual(keepSeen([openLane()]), {smallest: 'all', largest: 'all', hint: null}, 'a missing field means all');
  assert.equal(missingCloseId([...closedLanes(2), {...closedLanes(1)[0] as Lane, lane: 'x', close_id: ''}]), 1);
});

test('targets: the panel tab first, then the newest lane owner, then the others by name; 0 CLOSED lanes still has one', () => {
  const lanes = [...closedLanes(2, '/r/a', {owner: 'graph-2'}), openLane()];
  assert.deepEqual(closedTargets(lanes, ''), ['graph-2', 'graph'], 'the owner of the newest CLOSED lane first');
  assert.deepEqual(closedTargets(lanes, 'w1:t1'), ['graph', 'graph-2'], 'the orchestrator of the panel tab first');
  assert.deepEqual(closedTargets([openLane()], ''), ['graph', 'graph-2'], 'no CLOSED lane: by name');
  assert.deepEqual(closedTargets([...closedLanes(1, '/r/a', {owner: 'gone'})], ''), ['graph', 'graph-2'], 'an owner that is not live is no target');
  assert.deepEqual(closedTargets([openLane({orchestrators: []})], ''), [], 'no live orchestrator');
  assert.deepEqual(closedTargets([{...openLane(), orchestrators: undefined as unknown as Orchestrator[]}], ''), [], 'an older view: none');
});

test('parse-view: close_id, orchestrators and closed_keep; defaults when missing', () => {
  const raw = {view_version: 1, lane: 'a', section: 'closed', root: '/r', close_id: 'id-1', closed_keep: {value: '50', from: 'repository'},
    orchestrators: [{name: 'graph', session: 's', status: 'idle', pane: 'w1:p1', tab: 'w1:t1'}, {name: 7}]};
  const l = parseView(JSON.stringify([raw])).lanes[0] as Lane;
  assert.equal(l.close_id, 'id-1');
  assert.deepEqual(l.orchestrators, [{name: 'graph', session: 's', status: 'idle', pane: 'w1:p1', tab: 'w1:t1'}]);
  assert.deepEqual(l.closed_keep, {value: '50', from: 'repository'});
  const old = parseView(JSON.stringify([{view_version: 1, lane: 'b', section: 'closed', root: '/r'}])).lanes[0] as Lane;
  assert.equal(old.close_id ?? '', '');
  assert.deepEqual(old.orchestrators ?? [], []);
  assert.deepEqual(old.closed_keep ?? {value: 'all', from: 'default'}, {value: 'all', from: 'default'});
});

test('the drop order of the CLOSED header (202 lanes, keep 50)', () => {
  const snap = snapOf(closedLanes(202));
  const h = closedHeader(ctxFor(INITIAL, snap).rows) as Header;
  assert.equal(h.count, 202);
  const all = 'CLOSED (202)  x clears one · keep 50|[expand]';
  assert.equal(texts(h, 90), all, 'no CLOSED button on the header');
  assert.equal(texts(h, 45), all);
  assert.equal(texts(h, 44), 'CLOSED (202)  x clears one|[expand]');
  assert.equal(texts(h, 34), 'CLOSED (202)|[expand]');
  assert.equal(texts(h, 20), 'CLOSED (202)');
  const parts = closedHeaderParts(h, 90);
  assert.equal(parts.right.at(-1)?.to, 90, '[expand] sits at the right end');
  const noKeep = closedHeader(ctxFor(INITIAL, snapOf(closedLanes(202, '/r/a', {closed_keep: {value: 'all', from: 'default'}}))).rows) as Header;
  assert.equal(texts(noKeep, 90), 'CLOSED (202)  x clears one|[expand]', 'all: no keep hint');
});

test('0 CLOSED lanes: the header with keep and [configure] only when a repository has a number; none with all', () => {
  const kept = snapOf([openLane({closed_keep: {value: '25', from: 'repository'}})]);
  const h = closedHeader(ctxFor(INITIAL, kept).rows) as Header;
  assert.ok(h, 'a CLOSED header');
  assert.equal(texts(h, 60), 'CLOSED (0) · keep 25');
  assert.deepEqual(buttonLine(ctxFor(INITIAL, kept, 60).rows, 60).parts.map((b) => b.text), ['[configure]'], '[configure] only, at the bottom right');
  assert.equal(closedAvailable(kept.lanes, 'configure'), true);
  assert.equal(closedAvailable(kept.lanes, 'all'), false);
  assert.equal(closedHeader(ctxFor(INITIAL, snapOf([openLane()])).rows), undefined, 'all everywhere: no CLOSED group');
});

test('arm: the first press shows a red [confirm?]; the second sends one request; Esc, another key, another click clear it', () => {
  const snap = snapOf([...closedLanes(3), openLane()]);
  const ctx = ctxFor(INITIAL, snap);
  const [armed, e1] = update(INITIAL, key('X') as never, ctx);
  assert.equal(e1, null, 'the first press sends nothing');
  assert.equal(armed.armed?.button, 'all');
  assert.deepEqual(buttonLine(ctx.rows, 90, armedMarks(armed.armed)).parts.map((b) => b.text), ['[remove some]', CONFIRM_MARK, '[configure]']);
  const [sent, e2] = update(armed, key('X') as never, ctx);
  assert.equal(sent.armed, null);
  const req = e2 as Extract<Effect, {type: 'closedRequest'}>;
  assert.equal(req.type, 'closedRequest');
  assert.equal(req.request, 'remove-all');
  assert.deepEqual(req.targets, ['graph', 'graph-2']);
  assert.ok(req.message.startsWith('Closed lanes request v1\nrequest: remove-all\n'));
  assert.equal(req.what, 'remove all CLOSED lanes (3 in 1 repositories)');
  assert.equal(update(armed, key('', {escape: true}) as never, ctx)[0].armed, null, 'Esc');
  assert.equal(update(armed, key('j') as never, ctx)[0].armed, null, 'another key');
  assert.equal(update(armed, key('K') as never, ctx)[0].armed?.button, 'some', 'another button arms that one');
  assert.equal(update(armed, {type: 'click', line: 5, col: 1}, ctx)[0].armed, null, 'a click elsewhere');
  assert.equal(update(armed, {type: 'hover', line: 5, col: 1}, ctx)[0].armed?.button, 'all', 'a hover keeps it');
  assert.equal(update(armed, {type: 'disarm', seq: (armed.armed?.seq ?? 0) + 1}, ctx)[0].armed?.button, 'all', 'an old timer keeps it');
  assert.equal(update(armed, {type: 'disarm', seq: armed.armed?.seq ?? 0}, ctx)[0].armed, null, 'its own timer (5 s) clears it');
});

test('the CLOSED buttons at the bottom right: on the more line, expanded, narrow; a click on each one at its place arms it', () => {
  const W = 90;
  const lineText = (rows: readonly Row[], line: number, width: number, marks: ClosedMarks = NO_CLOSED_MARKS): string =>
    strip(render(<RowView row={rows[line] as Row} selected={false} width={width} closed={marks} />).lastFrame());
  const clicks = (rows: readonly Row[], ctx: Context, width: number): void => {
    const {line, parts} = buttonLine(rows, width);
    for (const b of parts) {
      for (const col of [b.from, b.to - 1]) {
        const [armed] = update(INITIAL, {type: 'click', line, col}, ctx);
        assert.equal(armed.armed?.button, b.id, `a click at column ${col} arms ${b.id}`);
      }
    }
    assert.equal(update(INITIAL, {type: 'click', line, col: (parts[0]?.from ?? 1) - 1}, ctx)[0].armed, null, 'left of the buttons: no arm');
    const header = rows.findIndex((r) => r.kind === 'header' && r.section === 'closed');
    for (const col of [width - 30, width - 20, width - 10]) assert.equal(update(INITIAL, {type: 'click', line: header, col}, ctx)[0].armed, null, 'the header has no button');
  };

  // collapsed, 284 lanes: the buttons are right-aligned on the "… 279 more (Enter shows all)" line
  const many = snapOf(closedLanes(284));
  const ctx = ctxFor(INITIAL, many, W);
  const {line, row, parts} = buttonLine(ctx.rows, W);
  assert.equal(row.kind, 'more');
  assert.equal(line, ctx.rows.length - 1, 'the last line of the section');
  assert.deepEqual(parts.map((b) => b.text), ['[remove some]', '[remove all]', '[configure]']);
  assert.equal(parts.at(-1)?.to, W, 'at the far right');
  const more = lineText(ctx.rows, line, W);
  assert.ok(more.startsWith('  … 279 more (Enter shows all)'), more);
  assert.ok(more.endsWith('[remove some][remove all][configure]'), more);
  assert.equal(more.indexOf('[remove some]'), parts[0]?.from, 'drawn where the click is tested');
  assert.equal(strip(render(<RowView row={closedHeader(ctx.rows) as Header} selected={false} width={W} />).lastFrame()).trimEnd(),
    `CLOSED (284)  x clears one · keep 50${' '.repeat(W - 36 - 8)}[expand]`, 'the header keeps x clears one and [expand] only');
  assert.ok(!ctx.rows.some((r) => r.kind === 'closedbar'), 'no button line');
  clicks(ctx.rows, ctx, W);

  // expanded (Enter shows all): no more line; the buttons are on the last line of the section, at the far right
  const open = {...INITIAL, allClosed: true};
  const all = snapOf(closedLanes(8));
  const octx = ctxFor(open, all, W);
  assert.ok(!octx.rows.some((r) => r.kind === 'more'));
  const ob = buttonLine(octx.rows, W);
  assert.equal(ob.row.kind, 'closedbar');
  assert.equal(ob.line, octx.rows.length - 1, 'the last line of the section');
  assert.equal(ob.parts.at(-1)?.to, W);
  const bar = lineText(octx.rows, ob.line, W);
  assert.equal(bar, `${' '.repeat(W - 36)}[remove some][remove all][configure]`);
  clicks(octx.rows, octx, W);

  // narrow: the more line has no room, so the buttons go on their own line under it, right-aligned, not cut
  const N = 60;
  const nctx = ctxFor(INITIAL, many, N);
  const nb = buttonLine(nctx.rows, N);
  assert.equal(nb.row.kind, 'closedbar');
  assert.equal(nctx.rows[nb.line - 1]?.kind, 'more', 'under the more line');
  assert.equal(lineText(nctx.rows, nb.line - 1, N).trimEnd(), '  … 279 more (Enter shows all)', 'the more line alone');
  assert.equal(lineText(nctx.rows, nb.line, N), `${' '.repeat(N - 36)}[remove some][remove all][configure]`);
  clicks(nctx.rows, nctx, N);

  // the room check counts the marks: a pending or failed button still fits on the more line
  const marks: ClosedMarks = {armed: null, state: (b) => (b === 'all' ? 'pending' : b === 'some' ? 'fail' : 'ok')};
  const wide = 1 + moreText(279).length + 1 + 39;
  const wctx = ctxFor(INITIAL, many, wide);
  assert.equal(buttonLine(wctx.rows, wide).row.kind, 'more');
  assert.equal(lineText(wctx.rows, buttonLine(wctx.rows, wide).line, wide, marks), `  … 279 more (Enter shows all) [remove some✗][remove all…][configure✓]`);
  assert.equal(buttonLine(ctxFor(INITIAL, many, wide - 1).rows, wide - 1).row.kind, 'closedbar', 'one column less: own line');
});

test('a click on a CLOSED button arms it, and a click on [confirm?] sends', () => {
  const snap = snapOf([...closedLanes(3), openLane()]);
  const ctx = ctxFor(INITIAL, snap);
  const at = (s: PanelState, id: string) => buttonLine(ctx.rows, 90, armedMarks(s.armed)).parts.find((b) => b.id === id);
  const {line} = buttonLine(ctx.rows, 90);
  const b = at(INITIAL, 'configure');
  const [armed] = update(INITIAL, {type: 'click', line, col: b?.from ?? 0}, ctx);
  assert.equal(armed.armed?.button, 'configure');
  const c = at(armed, 'configure');
  assert.equal(c?.text, CONFIRM_MARK);
  const [, e] = update(armed, {type: 'click', line, col: c?.from ?? 0}, ctx);
  assert.equal((e as Extract<Effect, {type: 'closedRequest'}>).request, 'configure');
  assert.ok(closedHeaderParts(closedHeader(ctx.rows) as Header, 90).right.some((p) => p.id === 'expand'), 'the [expand] of the group stays');
});

test('no send: no live orchestrator; a CLOSED lane with no close id ([configure] still sends); too large', () => {
  const none = snapOf([...closedLanes(2, '/r/a', {orchestrators: []})]);
  const [s1] = update(INITIAL, key('X') as never, ctxFor(INITIAL, none));
  const [n1, e1] = update(s1, key('X') as never, ctxFor(s1, none));
  assert.equal(e1, null);
  assert.equal(n1.message, 'no live orchestrator; start one, or ask in its chat');
  const noid = snapOf([...closedLanes(2), {...closedLanes(1)[0] as Lane, lane: 'noid', close_id: ''}]);
  const [s2] = update(INITIAL, key('X') as never, ctxFor(INITIAL, noid));
  const [n2, e2] = update(s2, key('X') as never, ctxFor(s2, noid));
  assert.equal(e2, null);
  assert.equal(n2.message, 'some CLOSED lanes have no close id; the engine adds them each tick; if this stays, see the engine log (WARN close_id)');
  const [s3] = update(INITIAL, key('C') as never, ctxFor(INITIAL, noid));
  assert.equal((update(s3, key('C') as never, ctxFor(s3, noid))[1] as Extract<Effect, {type: 'closedRequest'}>).request, 'configure');
});

test('a refresh: [configure] stays armed at 0 lanes and sends; [remove all] disarms when its count goes to 0', async () => {
  const zero = snapOf([openLane({closed_keep: {value: '25', from: 'repository'}})]);
  const three = snapOf([...closedLanes(3), openLane()]);
  let snap = zero;
  const sent: Effect[] = [];
  const store = createStore(INITIAL, (st) => ctxFor(st, snap), {run: async (e) => { sent.push(e); return {ok: true, message: 'ok'}; }});
  store.dispatch(key('C') as never);
  snap = {...zero, now: '2026-12-04T18:30:15Z', lanes: zero.lanes.map((l) => ({...l}))};
  store.reconcile(snap);
  assert.equal(store.getState().armed?.button, 'configure', 'still armed after a refresh');
  store.dispatch(key('C') as never);
  await store.settled();
  assert.equal(sent.length, 1);
  assert.equal((sent[0] as Extract<Effect, {type: 'closedRequest'}>).targets[0], 'graph');
  snap = three;
  store.dispatch(key('X') as never);
  assert.equal(store.getState().armed?.button, 'all');
  snap = zero;
  store.reconcile(snap);
  assert.equal(store.getState().armed, null, 'its button went: disarmed');
});

test('the 5 s timer of the store disarms', async () => {
  const snap = snapOf([...closedLanes(3), openLane()]);
  const store = createStore(INITIAL, (st) => ctxFor(st, snap), {run: async () => ({ok: true, message: 'ok'})}, undefined, {armMs: 30});
  store.dispatch(key('K') as never);
  assert.equal(store.getState().armed?.button, 'some');
  await new Promise((r) => setTimeout(r, 80));
  assert.equal(store.getState().armed, null);
});

test('render: [confirm?] red and bold; the keys are in the help', () => {
  const rows = ctxFor(INITIAL, snapOf(closedLanes(3))).rows;
  const {row} = buttonLine(rows, 90);
  const frame = render(<RowView row={row} selected={false} width={90} closed={{armed: 'all', state: () => null}} />).lastFrame() ?? '';
  assert.ok(strip(frame).includes(`[remove some]${CONFIRM_MARK}[configure]`), strip(frame));
  assert.ok(strip(render(<RowView row={closedHeader(rows) as Header} selected={false} width={90} />).lastFrame()).includes('CLOSED (3)  x clears one · keep 50'));
  const pending = render(<RowView row={row} selected={false} width={90} closed={{armed: null, state: (b) => (b === 'all' ? 'pending' : b === 'some' ? 'fail' : null)}} />).lastFrame() ?? '';
  assert.ok(strip(pending).includes('[remove some✗][remove all…]'), strip(pending));
  assert.deepEqual([key('X'), key('K'), key('C')], [{type: 'closedButton', button: 'all'}, {type: 'closedButton', button: 'some'}, {type: 'closedButton', button: 'configure'}]);
});
