// The conflict mark: a red * right after the number of a pull request that conflicts with its base
// (view.json prs[].conflict), on every screen; the number keeps its colour and its link, the * is no
// link; no row moves, wraps or loses text because of it. And the legend of it in the footer, only
// while a * is on the screen. Every name is invented.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey, prLabel, prTone} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {epicsScreen} from '../src/model/epics.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText, MARK_SEG, seg, type Line} from '../src/model/lines.js';
import {cardLines, cardTargetAt} from '../src/model/next-move-cells.js';
import {moveButtons, moves} from '../src/model/next-move.js';
import {helpLines} from '../src/model/popup-lines.js';
import {LEGENDS, legendPlace, withMarks} from '../src/model/pr-mark.js';
import {buildRows, laneHeadLine} from '../src/model/rows.js';
import {parseStandupSummary} from '../src/model/standup-summary.js';
import {segAt, standupScreen} from '../src/model/standup-summary-cells.js';
import {statsLines} from '../src/model/stats-cells.js';
import {actionBarLine, actionButtons} from '../src/model/targets-cells.js';
import type {FlowPost, Lane, PullRequest, ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import type {Effects} from '../src/source/effects.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {App} from '../src/ui/App.js';
import {LaneHead} from '../src/ui/LaneHead.js';
import {PrLink} from '../src/ui/PrLink.js';
import {theme} from '../src/ui/theme.js';
import {GARDEN, lane as gardenLane, LANES, lanesOf, NOW, read} from './epics-fixture.js';

chalk.level = 3;
const plain = (s: string): string => s.replace(/\x1b\]8;;[^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const rgb = (hex: string | undefined): string => {
  const n = parseInt((hex ?? '').slice(1), 16);
  return `38;2;${(n >> 16) & 255};${(n >> 8) & 255};${n & 255}`;
};
const NONE: ReadonlyMap<string, never> = new Map<string, never>();
const quiet: Effects = {run: () => Promise.resolve({ok: true, message: ''})} as unknown as Effects;
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 30));

const BASE = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const pr = (number: number, extra: Partial<PullRequest> = {}): PullRequest =>
  ({number, url: `https://forge.invalid/acme/garden/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, ...extra});
const POST: FlowPost = {pr: null, error: null, events: [], events_total: 0, checks: [], checks_total: null, ci_state: null, reviews: null, threads: null, ready: null, queue: null, bump: null, merge: null};
const make = (name: string, prs: readonly PullRequest[], section: Lane['section'] = 'working', extra: Partial<Lane> = {}): Lane =>
  ({...BASE, lane: name, section, prs, questions: [], question: '', asks: [], attention: [], nodes: BASE.nodes.map((n) => ({...n, status: 'done', live: '', human: ''})), ...extra});
const clean = (l: Lane): Lane => ({...l, prs: l.prs.map(({conflict: _, ...p}) => p),
  ...(l.flow?.post.pr ? {flow: {...l.flow, post: {...l.flow.post, pr: {...l.flow.post.pr, conflict: false}}}} : {})});
const HIT = pr(489, {conflict: true, headRefOid: 'abc'});
const LONG = 'a-very-long-lane-name-that-takes-most-of-the-row';

const squeeze = (s: string): string => s.replace(/\s+/g, '');
/** The marked line has the text of the plain one, only the * more, in no more columns. */
function sameBut(marked: Line, before: Line, width: number, what: string): void {
  const m = lineText(marked);
  assert.equal(squeeze(m.replace(/(#\d+)\*/g, '$1')), squeeze(lineText(before)), `${what}: no text lost\n${m}\n${lineText(before)}`);
  assert.ok(m.trimEnd().length <= Math.max(width, lineText(before).trimEnd().length), `${what}: ${m.length} columns in ${width}`);
}
/** Every * of the lines is red, alone, no link, right after a number that keeps its link. */
function onlyStar(lines: readonly Line[], what: string, link = true): number {
  let n = 0;
  for (const l of lines) l.forEach((s, i) => {
    if (!s.star) { assert.doesNotMatch(s.text, /#\d+\*/, what); return; }
    n += 1;
    assert.deepEqual([s.text, s.color, s.open], ['*', 'red', undefined], what);
    assert.match(l[i - 1]?.text ?? '', /#\d+$/, `${what}: right after the number`);
    if (link) assert.ok(l[i - 1]?.open, `${what}: the number is still a link`);
    assert.notEqual(l[i - 1]?.color, 'red', `${what}: the number keeps its colour`);
  });
  return n;
}

test('withMarks: free columns first, then a gap, then the space after the number; the line never grows past its width', () => {
  const num = {text: '#12', color: 'blue' as const, conflict: true as const};
  const at = (l: Line, w: number): string => lineText(withMarks(l, w, MARK_SEG));
  assert.equal(at([num, seg(' draft')], 20), '#12* draft');
  assert.equal(at([num, seg(' draft')], 9), '#12*draft', 'full: in the place of the space');
  assert.equal(at([num, seg(' a    b')], 10), '#12* a   b', 'the text at the right keeps its column');
  assert.equal(at([seg('text   '), num], 10), 'text  #12*', 'at the right edge: the gap before it gives');
  assert.equal(at([seg('x'), num], 4), 'x#12', 'no space at all: the line stays as it is');
  assert.equal(at([seg('#12')], 9), '#12', 'no conflict: the same line');
});

test('a lane row: #489* with only the * red, every number that conflicts, each number still a link', () => {
  const l = make('one-pr', [HIT, pr(12), pr(13, {conflict: true})]);
  const out = render(<LaneHead lane={l} folded selected={false} width={100} />).lastFrame() ?? '';
  assert.ok(plain(out).includes(' #489* #12 #13*'), plain(out));
  // Ink may put colour codes inside the link
  const bare = out.replace(/\x1b\[[0-9;]*m/g, '');
  assert.ok(bare.includes(`\x1b]8;;${HIT.url}\x07#489\x1b]8;;\x07*`), 'the link holds the number alone');
  assert.match(out, new RegExp(`${rgb(theme.red)}m\\*`), 'the * is red');
  assert.ok(out.includes(rgb(theme.link)), 'the number keeps the link colour');
});

test('a lane row: at each width, also with a long name, it keeps its text and its one line', () => {
  for (const name of ['one-pr', LONG]) for (const failed of [false, true]) {
    const l0 = make(name, [HIT, pr(490, {conflict: true}), pr(12)]);
    const l = failed ? {...l0, nodes: l0.nodes.map((n, i) => (i ? n : {...n, status: 'failed' as const}))} : l0;
    for (let width = 20; width <= 120; width += 1) {
      const lines = (x: Lane): Line => laneHeadLine(x, {folded: true, width});
      sameBut(lines(l), lines(clean(l)), width, `${name} ${width}`);
      const frame = (x: Lane): string => plain(render(<LaneHead lane={x} folded selected={false} width={width} />).lastFrame() ?? '');
      if (width % 9 === 0) {
        assert.equal(frame(l).split('\n').length, 1);
        if (!frame(clean(l)).includes('…')) assert.equal(squeeze(frame(l)).replace(/(#\d+)\*/g, '$1'), squeeze(frame(clean(l))), `${name} ${width}`);
      }
      for (const m of lineText(lines(l)).matchAll(/#(489|490)(.?)/g)) assert.equal(m[2], '*', `${name} ${width}: every number shown has its mark`);
    }
  }
});

test('a click on the number opens its pull request, a click on the * does not, and the number after it opens its own', () => {
  const width = 100;
  const l = make('two-prs', [HIT, pr(12)]);
  const rows = buildRows({...FIXTURE, lanes: [l]}, {width, flipped: new Set(), allClosed: true, filter: ''});
  const ctx: Context = {rows, lanes: new Map([[laneKey(l), l]]), listHeight: rows.length, detail: NO_EXTENT, popup: NO_EXTENT, layout: {listTop: 0, listRows: rows.length, listWidth: width, detail: null}};
  const state: PanelState = {...INITIAL, cursorId: null};
  const line = rows.findIndex((r) => r.kind === 'lane');
  const text = lineText(laneHeadLine(l, {folded: true, width}));
  const click = (col: number) => update(state, {type: 'click', line, col}, ctx)[1];
  const star = text.indexOf('*');
  assert.equal(text.slice(star - 4, star + 5), '#489* #12');
  assert.deepEqual(click(star - 1), {type: 'openUrl', url: HIT.url});
  assert.equal(click(star), null);
  assert.deepEqual([click(star + 2), click(star + 4)], [{type: 'openUrl', url: l.prs[1]?.url}, {type: 'openUrl', url: l.prs[1]?.url}]);
});

test('no mark: merged, closed, mergeable, and a state that is not known', () => {
  const l = make('quiet', [pr(1), pr(2, {conflict: false}), pr(3, {state: 'MERGED'}), pr(4, {state: 'CLOSED'}), pr(5, {error: 'no answer'})]);
  assert.doesNotMatch(lineText(laneHeadLine(l, {folded: true, width: 120})), /\*/);
});

test('the row of a pull request in an unfolded lane', () => {
  const p = {...HIT, isDraft: true, checks: 'fail' as const};
  const l = make('unfolded', [p]);
  const row = buildRows({...FIXTURE, lanes: [l]}, {width: 80, flipped: new Set([laneKey(l), `L${laneKey(l)}`]), allClosed: true, filter: ''}).find((r) => r.kind === 'pr');
  assert.equal(row?.kind === 'pr' ? row.conflict : undefined, true);
  const frame = (width: number, conflict: boolean): string => render(<PrLink label={prLabel(p)} tone={prTone(p)} url={p.url} hovered={false} conflict={conflict} width={width} />).lastFrame() ?? '';
  assert.equal(plain(frame(60, true)), '● #489* · draft · checks fail');
  assert.match(frame(60, true), new RegExp(`${rgb(theme.red)}m\\*`));
  const full = plain(frame(60, false)).length;
  assert.equal(plain(frame(full, true)), '● #489*· draft · checks fail', 'a full row: the * takes the space');
});

test('the details: the pull requests above the map, the map, the time view, the info tab, the action bar', () => {
  const at = {opened_at: '2026-03-20T10:00:00Z', merged_at: null};
  const l = gardenLane('paint-fence', 'working', {prs: [HIT, pr(12)], flow: {states: [{state: 'working', since: '2026-03-20T10:00:00Z', until: null}], states_total: 1,
    post: {...POST, pr: {number: 489, url: HIT.url, draft: true, state: 'OPEN', conflict: true, ...at}}}});
  for (const width of [30, 46, 70, 108, 150]) {
    for (const [tab, opts, n] of [['graph', {mapLayout: 'tall'}, 3], ['graph', {mapLayout: 'wide'}, 2], ['graph', {graphView: 'time'}, 2], ['info', {}, 1]] as const) {
      const lines = (x: Lane): Line[] => detailLines(x, tab, NOW, width, 0, {height: 40, ...opts});
      const [a, b] = [lines(l), lines(clean(l))];
      const what = `${tab} ${JSON.stringify(opts)} ${width}`;
      assert.equal(a.length, b.length, `${what}: the same lines`);
      a.forEach((x, i) => sameBut(x, b[i] ?? [], width, what));
      const found = onlyStar(a, what, false);
      if (width >= 46) assert.ok(found >= n, `${what}: ${found} marks\n${a.map(lineText).join('\n')}`);
      assert.equal(onlyStar(b, what, false), 0);
    }
    const buttons = actionButtons(l, true, NONE, NONE, width);
    assert.deepEqual(buttons.map((b) => b.text), actionButtons(clean(l), true, NONE, NONE, width).map((b) => b.text), 'the same buttons');
    const bar = actionBarLine(buttons, width);
    assert.ok(bar.reduce((n, s) => n + s.text.length, 0) <= width);
    if (buttons.some((b) => b.text.includes('#489'))) assert.match(bar.map((s) => s.text).join(''), /#489\*\]/);
    assert.ok(bar.every((s) => !s.star || (s.color === 'red' && s.button === undefined)));
  }
});

test('the epics screen: the PRs column, also with a short name, and the line of a pull request', () => {
  const l = gardenLane('paint-fence', 'working', {prs: [pr(1052, {conflict: true, headRefOid: 'abc'}), pr(7, {url: 'https://forge.invalid/acme/shed/pull/7', conflict: true}), pr(3)]});
  const at = (x: Lane, width: number): Line[] => [...epicsLines(epicsScreen(read(GARDEN), lanesOf(LANES.map((y) => (y.lane === l.lane ? x : y))), new Set(['+t:garden#paint-fence']), '', NOW), width, -1, NOW).lines];
  const wide = at(l, 108);
  assert.ok(wide.some((x) => /ga#1052\* sh#7\* ga#3/.test(lineText(x))), wide.map(lineText).join('\n'));
  assert.ok(wide.some((x) => /● #1052\* · open/.test(lineText(x))));
  for (let width = 28; width <= 120; width += 1) {
    const [a, b] = [at(l, width), at(clean(l), width)];
    assert.equal(a.length, b.length);
    a.forEach((x, i) => sameBut(x, b[i] ?? [], width, `epics ${width}`));
    onlyStar(a, `epics ${width}`);
    // the state and the age at the right keep their column
    if (width < 80) a.forEach((x, i) => assert.equal(lineText(x).trimEnd().endsWith('working 1h30m'), lineText(b[i] ?? []).trimEnd().endsWith('working 1h30m')));
  }
});

test('the standup screen: the number of a change that still goes', () => {
  const file = (conflict: boolean): string => JSON.stringify({view_version: 1, since: '2026-03-18', today: '2026-03-20', days: [{day: '2026-03-19', done: [{key: 'b', name: 'Mow the lawn', pr: {n: 12, url: 'https://forge.invalid/acme/garden/pull/12'}, lanes: [], at: '2026-03-19T10:00:00Z'}]}],
    still_going: [{key: 'a', name: 'Paint the fence', status: 'in_progress', started: '2026-03-19', age_days: 1, now: 'the second coat of paint is on the way and dries', pr: {n: 489, url: HIT.url, ...(conflict ? {conflict} : {})}, lanes: []}]});
  const at = (conflict: boolean, width: number): readonly Line[] => standupScreen(parseStandupSummary(file(conflict), '/r/garden') ?? undefined, width, -1).lines;
  for (let width = 40; width <= 110; width += 1) {
    const [a, b] = [at(true, width), at(false, width)];
    assert.equal(a.length, b.length, `${width}: no row more`);
    a.forEach((x, i) => sameBut(x, b[i] ?? [], width, `standup ${width}`));
    assert.equal(onlyStar(a, `standup ${width}`), 1);
    assert.equal(onlyStar(b, `standup ${width}`), 0);
  }
  const row = at(true, 90).find((x) => lineText(x).includes('#489')) ?? [];
  assert.equal(segAt(row, lineText(row).indexOf('*'))?.open, undefined);
});

test('the card: the buttons of the pull requests and the reason in its title; the same buttons, no line wider', () => {
  const l = make('ready', [HIT, pr(490, {conflict: true}), pr(12)], 'landable', {next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}});
  const failing = make('red-checks', [{...HIT, checks: 'fail'}], 'working', {stuck_after: 1});
  for (const x of [l, failing]) for (let width = 30; width <= 110; width += 1) {
    const lines = (y: Lane) => {
      const snap: ViewSnapshot = {...FIXTURE, lanes: [y], needs: []};
      const ms = moves(snap, '');
      const m = ms[0];
      assert.ok(m);
      return cardLines({moves: ms, index: 0, now: snap.now, filter: '', working: [], buttons: moveButtons(m, {row: undefined, pending: NONE, outcomes: NONE, real: new Map()})}, width, 4);
    };
    const [a, b] = [lines(x), lines(clean(x))];
    assert.equal(a.length, b.length);
    a.forEach((y, i) => sameBut(y as unknown as Line, (b[i] ?? []) as unknown as Line, width, `card ${width}`));
    a.forEach((y, row) => { let col = 0; for (const s of y) { if (s.star) { assert.equal(s.color, 'red'); assert.equal(cardTargetAt(a, row, col), null, 'the * is no button'); } col += s.text.length; } });
    if (width >= 60) assert.ok(a.flat().some((s) => s.star), `${x.lane} ${width}`);
  }
});

test('the stats popup: a failed check of a pull request that conflicts', () => {
  const l = make('red-checks', [{...HIT, checks: 'fail'}]);
  const at = (x: Lane): Line[] => statsLines({...FIXTURE, lanes: [x]}, 60);
  assert.ok(at(l).some((x) => lineText(x).includes('red-checks #489* (roll-up)')));
  assert.equal(at(l).length, at(clean(l)).length);
});

test('the legend: long, then short, then none; the buttons and "need you" win', () => {
  const [long, short] = LEGENDS;
  assert.deepEqual([long, short], ['* merge conflict', '* conflict']);
  assert.deepEqual(legendPlace(80, 20, 70), {row: 'message', text: long, pad: 44});
  assert.deepEqual(legendPlace(80, 76, 40), {row: 'status', text: long, pad: 24}, 'a full message line: the status line');
  assert.deepEqual(legendPlace(40, 26, 60), {row: 'message', text: short, pad: 4});
  assert.equal(legendPlace(30, 28, 90), null);
});

const conflictSnap = (yes: boolean): ViewSnapshot => ({...FIXTURE, needs: [], lanes: [yes ? make('fence', [HIT]) : clean(make('fence', [HIT])), make('lawn', [pr(12)])]});
const screenOf = async (snap: ViewSnapshot, columns: number, initial: Partial<PanelState> = {}, rows = 24): Promise<string> => {
  const app = render(<App initial={initial} source={new MockSource(snap)} effects={quiet} size={{columns, rows}} mouse={false} />);
  await tick();
  const out = app.lastFrame() ?? '';
  app.unmount();
  return out;
};

test('the footer has the legend only while a * is on the screen, in the same red and the quiet colour; no row moves', async () => {
  for (const columns of [44, 62, 100, 140]) for (const message of ['', 'focused claude-fence']) {
    const initial = {message};
    const [raw, before] = [await screenOf(conflictSnap(true), columns, initial), plain(await screenOf(conflictSnap(false), columns, initial)).split('\n')];
    const after = plain(raw).split('\n');
    assert.equal(after.length, before.length, 'the same rows');
    assert.ok(after.some((l) => l.includes('#489*')), 'a mark on the screen');
    assert.match(after.slice(-2).join('\n'), /\* (merge )?conflict/, `${columns} "${message}"`);
    assert.ok(!before.join('\n').includes('* '), 'no conflict: no legend');
    // only the footer line with the legend and the rows of the number differ
    after.forEach((l, i) => { if (!/conflict|#489/.test(l)) assert.equal(l, before[i]); });
    assert.equal(after.at(-1)?.replace(/ *\* (merge )?conflict/, '').trimEnd(), before.at(-1)?.trimEnd(), 'the status line keeps its text');
    if (message) assert.ok(after.at(-2)?.includes(message));
    const legend = raw.split('\n').slice(-2).join('\n');
    assert.match(legend, new RegExp(`${rgb(theme.red)}m\\*`), 'the * in red');
    assert.match(legend, new RegExp(`${rgb(theme.grey)}m (merge )?conflict`), 'the words in the quiet colour');
  }
});

test('the footer: a conflict that is not on the screen shows no legend, and each screen that shows a * has it', async () => {
  const many: ViewSnapshot = {...FIXTURE, needs: [], lanes: [...Array.from({length: 40}, (_, i) => make(`lane-${i}`, [pr(100 + i)])), make('zz-last', [HIT])]};
  assert.doesNotMatch(plain(await screenOf(many, 62, {strip: false})), /conflict/, 'below the window');
  const l = gardenLane('paint-fence', 'working', {prs: [HIT]});
  const epics: ViewSnapshot = {...FIXTURE, needs: [], lanes: LANES.map((x) => (x.lane === l.lane ? l : x)), epics: read(GARDEN), now: NOW};
  const shown = plain(await screenOf(epics, 120, {screen: 'epics', strip: false}, 50));
  assert.match(shown, /#489\*/);
  assert.match(shown.split('\n').slice(-2).join('\n'), /\* merge conflict/);
  const summary = parseStandupSummary(JSON.stringify({view_version: 1, since: '2026-03-18', today: '2026-03-20', days: [], still_going: [{key: 'a', name: 'Paint the fence', status: 'in_progress', started: null, age_days: 1, now: 'paints', pr: {n: 489, url: HIT.url, conflict: true}, lanes: []}]}), '/r/garden');
  const su = plain(await screenOf({...conflictSnap(false), ...(summary ? {standup: summary} : {})}, 80, {screen: 'standup'}));
  assert.match(su, /#489\*/);
  assert.match(su.split('\n').slice(-2).join('\n'), /\* merge conflict/);
  // the details open on a lane, its row out of the list: the pull request line of the graph tab
  const detail = plain(await screenOf(conflictSnap(true), 62, {cursorId: `L${laneKey(conflictSnap(true).lanes[0] as Lane)}`, mode: 'detail', zoom: true}));
  assert.match(detail, /● #489\*/);
  assert.match(detail.split('\n').slice(-2).join('\n'), /\* merge conflict/);
});

test('the help explains the * in one line', () => {
  assert.ok(helpLines(200).some((l) => /^#12\* .*conflict/.test(lineText(l))));
});

test('a lane row has no component of its own for each piece: a view change draws every row again', () => {
  const Head = (LaneHead as unknown as {type: (p: object) => unknown}).type;
  const names: string[] = [];
  const walk = (x: unknown): void => {
    if (Array.isArray(x)) { x.forEach(walk); return; }
    if (!x || typeof x !== 'object') return;
    const e = x as {type?: unknown; props?: {children?: unknown}};
    if (typeof e.type === 'function') names.push(e.type.name);
    walk(e.props?.children);
  };
  walk(Head({lane: make('fence', [HIT, pr(12)]), folded: true, selected: false, width: 80}));
  // each is one element more to make, compare and lay out, on each row; PrNumber is the link of a number
  assert.deepEqual([...new Set(names)].filter((n) => !['Text', 'Box', 'PrNumber'].includes(n)), []);
  assert.equal(names.filter((n) => n === 'PrNumber').length, 2);
});
