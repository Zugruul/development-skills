// An agent that waits for the user in its own pane (view.json blocks): an action that a check refused, an open
// permission prompt, another open dialog. One NEEDS YOU item each, in the list and on the card. It has [focus],
// and [dismiss] on its card: the panel starts nothing, sends nothing and answers nothing, and [address all] leaves it out.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {applyAddressed} from '../src/model/addressed.js';
import {buttonOff} from '../src/model/button-state.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {PANE_LINK} from '../src/model/markdown.js';
import {moveButtons, moves, moveTitleRow, type Move} from '../src/model/next-move.js';
import {cardLines} from '../src/model/next-move-cells.js';
import {reasonOf} from '../src/model/reason.js';
import {openRequests} from '../src/model/requests.js';
import {DISMISS_MARK, FOCUS_MARK, NEEDS_HEADER_ID, type Row} from '../src/model/row-model.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {asksUser, itemButtons} from '../src/model/targets.js';
import type {Block, GraphNode, Lane, ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as START, update, type PanelState} from '../src/state/hit.js';
import {settle} from '../src/state/update.js';
import {RowView} from '../src/ui/RowView.js';

const INITIAL: PanelState = {...START, needsOpen: true};
type Title = Extract<Row, {kind: 'title'}>;
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const AG = 'claude-a-impl';
const AT = '2026-12-25T14:02:00';
const REFUSED: Block = {node: 'impl', agent: AG, kind: 'refused', action: 'Run a command: git push origin HEAD', reason: '[Destructive or Unwanted Actions]', at: AT, count: 1, judged: true, gen: 'r1'};
const PERMISSION: Block = {node: 'impl', agent: AG, kind: 'permission', action: 'Run a command: npm publish --dry-run', reason: '', at: AT, count: 1, judged: true, gen: 'p1'};
const DIALOG: Block = {node: 'impl', agent: AG, kind: 'dialog', action: '', reason: '', at: '', count: 1, judged: true, gen: 'd1'};
const laneOf = (b: Block, extra: Partial<Lane> = {}): Lane => {
  const node: GraphNode = {...(base.nodes[0] as GraphNode), node: 'impl', status: 'running', agent: AG, live: b.kind === 'refused' ? 'idle' : 'blocked'};
  return {...base, lane: 'a', section: 'needs', base_section: 'working', owner: 'head', questions: [], asks: [], blocks: [b], question: '', question_live: false, attention: [], recent: [], prs: [], nodes: [node], goal: null, closed: null, ...extra};
};
const snapOf = (lanes: Lane[]): ViewSnapshot => ({...FIXTURE, needs: [], lanes});
const ctxFor = (state: PanelState, snap: ViewSnapshot, columns = 110) => contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: 40,
  listWidth: splitWidth(columns).list, rowsFor: createRowsCache()});
const rowsOf = (l: Lane, columns = 110): readonly Row[] => ctxFor(INITIAL, snapOf([l]), columns).rows;
const titleOf = (l: Lane): Title => rowsOf(l).find((r): r is Title => r.kind === 'title') as Title;
const moveOf = (l: Lane): Move => moves(snapOf([l]), '')[0] as Move;
const inputs = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};

test('the words of each item', () => {
  const text = (b: Block): string[] => { const r = openRequests(laneOf(b))[0]; return [r?.title ?? '', ...(r?.text ?? '').split('\n')]; };
  assert.deepEqual(text(REFUSED), ['impl: an action was refused', 'Last refused action, 14:02 (1 of 1):', 'Run a command: git push origin HEAD', 'Rule: [Destructive or Unwanted Actions]', 'The engine tells the agent to leave it out.']);
  assert.equal(text({...REFUSED, count: 3})[1], 'Last refused action, 14:02 (3 of 3):');
  assert.deepEqual(text({...REFUSED, judged: false, reason: 'Classifier unavailable'}).slice(3), ['The check gave no answer. Nobody judged the action.', 'The engine tells the agent to leave it out.']);
  assert.deepEqual(text(PERMISSION), ['impl: waits for your approval', 'Run a command: npm publish --dry-run', 'Go there. Answer the prompt yourself.']);
  assert.deepEqual(text(DIALOG), ['impl: waits on its screen', 'Go there. Read the dialog.']);
});

for (const [name, b] of [['a refused action', REFUSED], ['a permission prompt', PERMISSION], ['another dialog', DIALOG]] as const) {
  test(`${name}: [focus] in the list, [focus] and [dismiss] on the card`, () => {
    const l = laneOf(b);
    const row = titleOf(l);
    assert.equal(row.pane, AG);
    assert.deepEqual(itemButtons(row, new Map(), new Map()), []);
    for (const columns of [60, 110, 200]) {
      const width = splitWidth(columns).list;
      const out = render(<RowView row={titleRowAt(l, columns)} selected={false} width={width} />).lastFrame() ?? '';
      assert.match(out, /\[focus\]/, `at ${columns}`);
      assert.doesNotMatch(out, /\[(start|send|x|answer)\]/);
    }
    assert.deepEqual(moveButtons(moveOf(l), inputs).map((x) => [x.text, x.act, x.off]), [['[focus]', 'focus', undefined], ['[dismiss]', 'dismiss', undefined]]);
  });

  test(`${name}: a click, f, Enter and the card's button all switch to its agent; s, a and x send nothing`, () => {
    // another agent of the lane runs: [focus] takes the agent of the item, never that one
    const l0 = laneOf(b);
    const l = {...l0, nodes: [{...(l0.nodes[0] as GraphNode), node: 'other', agent: 'claude-other', live: 'blocked'}, ...l0.nodes]};
    const snap = snapOf([l]);
    const row = titleOf(l);
    const on: PanelState = {...INITIAL, cursorId: row.id};
    const ctx = ctxFor(on, snap);
    const go = {type: 'openUrl', url: `${PANE_LINK}${AG}`};
    assert.deepEqual(update(on, {type: 'goTo'}, ctx)[1], go);
    // on each line under the title too: the message of `a` there says that f goes to this agent
    const under = ctx.rows.filter((r) => r.kind === 'question' && r.ref?.kind === 'block');
    assert.ok(under.length > 0);
    for (const r of under) {
      const line: PanelState = {...INITIAL, cursorId: r.id};
      assert.deepEqual(update(line, {type: 'goTo'}, ctxFor(line, snap))[1], go, r.id);
    }
    const at = ctx.layout.listWidth - DISMISS_MARK.length - 2 - FOCUS_MARK.length;
    assert.deepEqual(update(on, {type: 'click', line: ctx.layout.listTop + ctx.rows.findIndex((r) => r.kind === 'title'), col: at + 1}, ctx)[1], go);
    assert.deepEqual(update(on, {type: 'card', act: 'focus', move: moveOf(l).ref}, ctx)[1], go);
    for (const type of ['start', 'answer', 'close'] as const) {
      const [next, effect] = update(on, {type}, ctx);
      assert.equal(effect, null, type);
      assert.equal(next.popup, null, type);
      assert.match(next.message, /its pane/, type);
    }
  });
}

const titleRowAt = (l: Lane, columns: number): Title => rowsOf(l, columns).find((r): r is Title => r.kind === 'title') as Title;

test('the list shows every line of the item, and not the engine line that says the same', () => {
  const l = laneOf(REFUSED, {attention: [`impl: ${AG}: an action was refused (Run a command: git push origin HEAD); waits for you`, 'PR #1 conflicts with main']});
  const text = rowsOf(l, 200).map((r) => ('text' in r ? r.text : '')).join('\n');
  for (const s of ['Last refused action, 14:02 (1 of 1):', 'Rule: [Destructive or Unwanted Actions]', 'The engine tells the agent to leave it out.', 'PR #1 conflicts']) assert.ok(text.includes(s), s);
  assert.ok(!text.includes('waits for you'), 'said once');
});

test('the card says it in its Reason, and one line keeps [focus]', () => {
  assert.match(reasonOf(moveOf(laneOf(REFUSED))).text, /Last refused action, 14:02 \(1 of 1\): Run a command: git push origin HEAD\. Rule: \[Destructive or Unwanted Actions\]\. The engine tells the agent to leave it out\./);
  assert.match(reasonOf(moveOf(laneOf(PERMISSION))).text, /Answer the prompt yourself/);
  assert.equal(typeof cardLines, 'function');
});

test('[address all] and the answer box leave it out; a question of the same lane keeps both', () => {
  const l = laneOf(REFUSED);
  const [state, effect] = update(INITIAL, {type: 'addressAll'}, ctxFor(INITIAL, snapOf([l])));
  assert.equal(effect, null);
  assert.match(state.message, /no NEEDS YOU item/);
  assert.equal(rowsOf(l).find((r) => r.kind === 'header' && r.section === 'needs' && r.addressOff === true) !== undefined, true);
  assert.equal(asksUser(l), false);
  assert.notEqual(buttonOff({act: 'answer', lane: l}), '');
  const q = laneOf(PERMISSION, {asks: [{node: 'plan', agent: 'claude-a-plan', text: 'Which port?', gen: 'g'}], question_live: true});
  const [, all] = update(INITIAL, {type: 'addressAll'}, ctxFor(INITIAL, snapOf([q])));
  assert.equal(all?.type === 'addressAll' && all.sends[0]?.count, 1);
  assert.ok(all?.type === 'addressAll' && !all.sends[0]?.message.includes('npm publish'));
  const row = rowsOf(q).find((r) => r.kind === 'lane') as Row;
  const on = {...INITIAL, cursorId: row.id};
  assert.equal(update(on, {type: 'answer'}, ctxFor(on, snapOf([q])))[0].popup?.kind, 'answer');
});

test('an answered question takes the lane out of NEEDS YOU with a refused action, not with an open permission prompt', () => {
  for (const [b, section] of [[REFUSED, 'working'], [PERMISSION, 'needs']] as const) {
    const l = laneOf(b, {asks: [{node: 'plan', agent: 'claude-a-plan', text: 'Which port?', gen: 'g'}]});
    const key = `live-ask:${laneKey(l)}:plan:claude-a-plan:g`;
    assert.equal(applyAddressed(snapOf([l]), new Map([[key, {at: 1000, how: 'answered'}]]), 2000).lanes[0]?.section, section);
  }
});

test('view.json: blocks are read; an entry without the field loads as before', () => {
  const entry = {lane: 'a', repo: '/r', root: '/r', section: 'needs', nodes: [], questions: [], attention: [], prs: [], recent: []};
  const both = parseView(JSON.stringify([{...entry, blocks: [REFUSED, 'x', {kind: 'refused'}]}, {...entry, lane: 'b'}]));
  assert.deepEqual(both.lanes[0]?.blocks, [REFUSED]);
  assert.equal(both.lanes[1]?.blocks, undefined);
  assert.deepEqual(openRequests(both.lanes[1] as Lane), []);
});

for (const [name, b] of [['a refused action', REFUSED], ['a permission prompt', PERMISSION], ['another dialog', DIALOG]] as const) {
  test(`${name}: [dismiss] asks [confirm?], then that item is gone; the agent's next one shows`, () => {
    const at = (gen: string, extra: Partial<Lane> = {}): ViewSnapshot => snapOf([laneOf({...b, gen}, {attention: [`impl: ${AG} is blocked, waiting for an answer on its screen`], ...extra})]);
    const snap = at('g1');
    const m = moves(snap, '')[0] as Move;
    // i on the card, x on the folded NEEDS YOU header and a click on [dismiss] are the same press
    for (const [state, press] of [[INITIAL, {type: 'cardDismiss'}], [{...START, cursorId: NEEDS_HEADER_ID}, {type: 'close'}], [INITIAL, {type: 'card', move: m.ref, act: 'dismiss'}]] as const) {
      const ctx = ctxFor(state, snap);
      const [armed, none] = update(state, press, ctx);
      assert.equal(none, null, `${press.type}: the first press sends nothing`);
      assert.equal(armed.cardArmed?.act, 'dismiss', press.type);
      assert.deepEqual(moveButtons(m, {...inputs, armed: 'dismiss'}).map((x) => x.text), ['[focus]', '[confirm?]']);
      const [after, e] = update(armed, press, ctx);
      assert.deepEqual(e?.type === 'dismiss' ? e.target : null, {kind: 'block', key: laneKey(snap.lanes[0] as Lane), node: 'impl', agent: AG, gen: 'g1'}, press.type);
      const now = Date.parse(FIXTURE.now);
      const done = settle(after, e as NonNullable<typeof e>, {ok: true, message: ''}, now);
      const shown = applyAddressed(snap, done.addressed, now);
      assert.deepEqual([moves(shown, '').length, shown.lanes[0]?.section, shown.lanes[0]?.attention.length], [0, 'working', 0], 'gone before the engine records it');
      assert.equal(moves(applyAddressed(at('g2'), done.addressed, now), '')[0]?.kind, 'block', 'the next one of the same agent');
      // a question of the same node stays, and keeps the lane under NEEDS YOU
      const both = applyAddressed(at('g1', {asks: [{node: 'impl', agent: AG, text: 'Which port?', gen: 'q'}]}), done.addressed, now);
      assert.deepEqual([moves(both, '').map((x) => x.kind), both.lanes[0]?.section], [['live'], 'needs']);
      // the engine gives the node of a blocked agent the status blocked: that alone never keeps the lane here; another blocked node does
      const own = snap.lanes[0]?.nodes[0] as GraphNode;
      const other = {...own, node: 'other', agent: 'claude-other', live: 'blocked', status: 'blocked'} as const;
      const sectionWith = (nodes: GraphNode[]): string | undefined => applyAddressed(at('g1', {nodes}), done.addressed, now).lanes[0]?.section;
      assert.deepEqual([sectionWith([{...own, status: 'blocked'}]), sectionWith([own, other])], ['working', 'needs']);
    }
  });
}

test('[dismiss] runs ui-asks.sh dismiss-block, whose record the engine reads for the next view', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-block-dismiss-'));
  try {
    const scriptsDir = resolve('..', 'scripts');
    const env = {...process.env, XDG_STATE_HOME: dir};
    const snap = snapOf([laneOf(DIALOG, {root: '/r'})]);
    const row = moveTitleRow(moves(snap, '')[0] as Move);
    assert.ok(row && row.dismiss.kind === 'block');
    const done = await realEffects({scriptsDir, sessionDir: dir, env}).run({type: 'dismiss', target: row.dismiss, lane: snap.lanes[0] as Lane, title: row.title});
    assert.equal(done.ok, true, done.message);
    assert.match(done.message, /still waits in its pane/);
    const hidden = execFileSync('bash', ['-c', '. "$1/src/common.sh"; . "$1/src/uiasks.sh"; live_dismissed_json', '_', scriptsDir], {env, encoding: 'utf8'});
    assert.deepEqual(JSON.parse(hidden), [['/r', 'a', 'impl', AG, 'd1'].join('\t')]);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});
