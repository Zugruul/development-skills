// The PRs column of the epics screen (its numbers, colours, links, overflow and narrow form) and the
// settings of the screen ([configure], C): the state filter (off, hide some, only some), the columns,
// the order, fold all, the keys, the clicks and what is kept across a restart. Every name is invented.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import type {Key} from 'ink';
import {keyToIntent} from '../src/input/keys.js';
import {EPICS_CONFIG, EPICS_CONFIG_ROWS, epicsConfigOf, filterText, onlyState, type EpicsConfig} from '../src/model/epics-config.js';
import {CONFIGURE_MARK, PULL_COLOR, pullCells, pullCount} from '../src/model/epics-cells.js';
import {lanePulls, type EpicPull} from '../src/model/epics.js';
import {lineText, type Line} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {popupBox} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {readEpicsConfig, readEpicsFolds, writeEpicsConfig, writeEpicsFolds} from '../src/source/ui-state.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL, interactiveAt, update, type Effect, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {epic, GARDEN, lane, LANES, lanesOf, monitor, ref, snapOf, type Show} from './epics-fixture.js';

type Pr = Lane['prs'][number];
const pr = (number: number, extra: Partial<Pr> = {}, repo = 'acme/garden'): Pr =>
  ({number, url: `https://github.com/${repo}/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc', ...extra});
const URL = (n: number): string => `https://github.com/acme/garden/pull/${n}`;

// paint-fence: a merged, a closed and a draft one; post-holes (in the same epic): an open one and the merged one again
const FENCE_PRS = [pr(44, {isDraft: true}), pr(32, {state: 'MERGED'}), pr(42, {state: 'CLOSED'})];
const HOLES_PRS = [pr(50, {reviewDecision: 'APPROVED'}), pr(32, {state: 'MERGED', headRefOid: undefined})];
const RICH: ViewSnapshot = snapOf(GARDEN, LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs: FENCE_PRS} : l.lane === 'post-holes' ? {...l, prs: HOLES_PRS} : l)));

const ctxOf = (state: PanelState, snap = RICH, columns = 110, rows = 50): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap = RICH, columns = 110): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns));
const ON: PanelState = {...INITIAL, screen: 'epics'};
const textOf = (state: PanelState, snap = RICH, columns = 110): string[] => (ctxOf(state, snap, columns).epicsDrawn ?? []).map((l) => lineText(l).trimEnd());
const lineOf = (lines: readonly string[], part: string): string => lines.find((l) => l.includes(part)) ?? assert.fail(`no line with ${part} in\n${lines.join('\n')}`);
const drawnOf = (state: PanelState, part: string, snap = RICH, columns = 110): {line: Line; at: number} => {
  const drawn = ctxOf(state, snap, columns).epicsDrawn ?? [];
  const at = drawn.findIndex((l) => lineText(l).includes(part));
  assert.ok(at >= 0, `no ${part}`);
  return {line: drawn[at] ?? [], at};
};
/** The pane line and column of `part` on the line that has `text`. */
function place(state: PanelState, text: string, part = text, snap = RICH, columns = 110): {line: number; col: number} {
  const ctx = ctxOf(state, snap, columns);
  const {line, at} = drawnOf(state, text, snap, columns);
  return {line: ctx.layout.listTop - (ctx.epics?.top ?? 0) + at, col: lineText(line).indexOf(part)};
}
const click = (state: PanelState, text: string, part = text, snap = RICH, columns = 110): [PanelState, Effect | null] =>
  act(state, {type: 'click', ...place(state, text, part, snap, columns)}, snap, columns);
const withConfig = (config: EpicsConfig): PanelState => ({...ON, epicsConfig: config});

// ---- the PRs column ----

test('the PRs column: the four states in the colours of GitHub, each number a link to its pull request', () => {
  assert.deepEqual([PULL_COLOR.merged, PULL_COLOR.closed, PULL_COLOR.draft, PULL_COLOR.open], ['purple', 'red', 'grey', 'green']);
  assert.deepEqual([PULL_COLOR.approved, PULL_COLOR.changes], ['green', 'green'], 'open and ready, also with a review');
  const {line} = drawnOf(ON, '! paint-fence');
  const nums = line.filter((s) => /^#\d+$/.test(s.text));
  assert.deepEqual(nums.map((s) => [s.text, s.color, s.open]), [
    ['#44', 'grey', URL(44)], ['#32', 'purple', URL(32)], ['#42', 'red', URL(42)],
  ], 'draft, merged, closed; one space apart, each with its link');
  assert.match(lineText(line).trimEnd(), /#44 #32 #42$/);
  const holes = drawnOf(ON, '● post-holes').line.filter((s) => /^#\d+$/.test(s.text));
  assert.deepEqual(holes.map((s) => [s.text, s.color]), [['#50', 'green'], ['#32', 'purple']]);
});

test('an epic row: only how many pull requests its lanes have, each once; each one is in the row of its lane', () => {
  assert.match(lineOf(textOf(ON), 'New fence'), /needs you\s+█████░░░░░ 2\/4\s+4 PRs$/);
  assert.doesNotMatch(lineOf(textOf(ON), 'New fence'), /#\d/);
  const lanes = RICH.lanes.filter((l) => l.lane === 'paint-fence' || l.lane === 'post-holes');
  assert.deepEqual(lanePulls(lanes).map((p) => p.number), [50, 44, 32, 42]);
  assert.deepEqual(pullCount([], 10).map((s) => [s.text, s.color]), [['-', 'dim']]);
  assert.equal(pullCount(lanePulls(lanes).slice(0, 1), 10)[0]?.text, '1 PR');
});

test('a lane with no pull request: a dim "-" in the column; in a narrow pane nothing', () => {
  const {line} = drawnOf(ON, '● sweep-yard');
  assert.deepEqual(line.filter((s) => s.text === '-').map((s) => s.color), ['dim']);
  assert.match(lineOf(textOf(ON), '● sweep-yard'), /1h 30m +-$/);
  assert.doesNotMatch(lineOf(textOf(ON, RICH, 48), '● sweep-yard'), / - /);
  assert.deepEqual(pullCells([], 10).map((s) => [s.text, s.color]), [['-', 'dim']]);
  assert.deepEqual(pullCells([], 10, false), []);
});

test('the order: open, then draft, merged and closed, the newest first in each', () => {
  const mixed = [pr(10, {state: 'MERGED'}), pr(11, {isDraft: true}), pr(12, {state: 'CLOSED'}), pr(13), pr(14, {state: 'MERGED'}), pr(15, {isDraft: true}), pr(16, {reviewDecision: 'APPROVED'}), pr(17, {state: 'CLOSED'})];
  const pulls = lanePulls([lane('mixed', 'working', {prs: mixed})]);
  assert.deepEqual(pulls.map((p) => [p.number, p.tone]), [[16, 'approved'], [13, 'open'], [15, 'draft'], [11, 'draft'], [14, 'merged'], [10, 'merged'], [17, 'closed'], [12, 'closed']]);
});

test('the numbers do not fit: the first ones, then +N for the rest that is cut from the end; never wider than the room', () => {
  const pulls: EpicPull[] = [32, 42, 44, 50, 51].map((n) => ({text: `#${n}`, number: n, tone: 'open', url: URL(n)}));
  const text = (room: number): string => pullCells(pulls, room).map((s) => s.text).join('');
  assert.equal(text(20), '#32 #42 #44 #50 #51');
  assert.equal(text(14), '#32 #42 #44 +2');
  assert.equal(text(6), '#32 +4');
  assert.equal(text(2), '+5');
  for (let room = 1; room <= 20; room += 1) assert.ok(text(room).length <= room, `${room}: ${text(room)}`);
  const more = pullCells(pulls, 6);
  assert.deepEqual([more[0]?.open, more.at(-1)?.text, more.at(-1)?.open], [URL(32), '+4', undefined], '+N is no link');
  // on the screen: a long list in the row of its lane; the open ones stay, the merged ones are cut
  const prs = [...Array.from({length: 8}, (_, i) => pr(100 + i, {state: 'MERGED'})), ...Array.from({length: 4}, (_, i) => pr(200 + i))];
  const many = snapOf(GARDEN, LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs} : l)));
  const row = lineOf(textOf(ON, many), '! paint-fence');
  assert.match(row, /#203 #202 #201 #200 (#1\d\d )+\+\d+$/);
  assert.ok(row.length <= 108);
  assert.match(lineOf(textOf(ON, many), 'New fence'), /12 PRs$/);
});

test('a narrow pane: the count of an epic on its second line after the bar, the PRs of a task beside its name; every line fits', () => {
  for (const columns of [48, 40]) {
    const lines = textOf(ON, RICH, columns);
    const i = lines.findIndex((l) => l.includes('New fence'));
    assert.match(lines[i + 1] ?? '', /░ 2\/4 {2}4 PRs$/, `${columns}`);
    if (columns === 48) assert.match(lineOf(lines, '! paint-fence'), /#44( #\d+)*( \+\d+)? +needs you/, 'the first one, beside the name');
    for (const l of lines) assert.ok(l.length <= columns - 2, `${l.length}: ${l}`);
  }
});

test('a click on a number of the PRs column opens that pull request and selects its row; a click beside it opens nothing', () => {
  const [picked, effect] = click(ON, '! paint-fence', '#42');
  assert.deepEqual(effect, {type: 'openUrl', url: URL(42)});
  assert.equal(picked.epicsCursor?.id, 't:/r/garden#paint-fence');
  const [, onHoles] = click(ON, '● post-holes', '#50');
  assert.deepEqual(onHoles, {type: 'openUrl', url: URL(50)});
  const [, none] = click(ON, 'New fence', '4 PRs');
  assert.equal(none, null, 'the count of an epic is no link');
  const [, hover] = act(ON, {type: 'hover', ...place(ON, '! paint-fence', '#42')});
  assert.equal(hover, null, 'a hover opens nothing');
});

test('the header names the column PRs; the next step is no longer drawn', () => {
  const lines = textOf(ON);
  assert.match(lineOf(lines, 'EPIC'), /^EPIC +STATE +DONE +PRs$/);
  assert.ok(!lines.some((l) => l.includes('NEXT STEP') || l.includes('check "done when"') || l.includes('runs')));
});

// ---- [configure] ----

test('[configure] at the right end of the first line of the table; a click opens the settings, a click outside closes them', () => {
  const bar = lineOf(textOf(ON), CONFIGURE_MARK);
  assert.ok(bar.endsWith(CONFIGURE_MARK));
  const p = place(ON, CONFIGURE_MARK);
  assert.equal(interactiveAt(ON, p.line, p.col, ctxOf(ON)), true, 'the pointer is a hand on it');
  assert.equal(interactiveAt(ON, p.line, p.col - 2, ctxOf(ON)), false, 'and not beside it');
  const [open, effect] = click(ON, CONFIGURE_MARK);
  assert.deepEqual([open.popup, effect], [{kind: 'epicsConfig', cursor: 0}, null]);
  const ctx = ctxOf(open);
  const box = popupBox(open, ctx, 110);
  assert.ok(box);
  const [shut] = act(open, {type: 'click', line: (box?.top ?? 0) + (box?.height ?? 0) + 2, col: 1});
  assert.equal(shut.popup, null);
});

test('a monitor keep limit no longer puts the CLOSED header and its dead [configure] on the epics screen', () => {
  const snap = snapOf(GARDEN, [...LANES, monitor('watch-soil', 0, {closed_keep: {value: '5', from: 'repo'}})]);
  const rows = ctxOf(ON, snap).epics?.monitors ?? [];
  assert.ok(rows.length > 0);
  assert.ok(!rows.some((r) => r.kind === 'closedbar' || (r.kind === 'header' && r.section === 'closed')), rows.map((r) => r.id).join(' '));
  assert.equal(lineOf(textOf(ON, snap), CONFIGURE_MARK).trim(), CONFIGURE_MARK, 'one [configure], the one of this screen');
});

test('C opens the settings on the epics screen, C or Esc closes them; on the control screen C stays CLOSED\'s', () => {
  const C: Intent = {type: 'closedButton', button: 'configure'};
  const [open] = act(ON, C);
  assert.equal(open.popup?.kind, 'epicsConfig');
  assert.equal(act(open, {type: 'epicsConfig'})[0].popup, null);
  assert.equal(act(open, {type: 'back'})[0].popup, null);
  assert.notEqual(act({...INITIAL, screen: 'control'}, C)[0].popup?.kind, 'epicsConfig');
  const k = (input: string, key: Partial<Key> = {}): Intent | null => keyToIntent(input, key as Key, 'epicsConfig');
  assert.deepEqual([k(' '), k('', {return: true}), k('o'), k('a'), k('C'), k('j'), k('', {upArrow: true})], [
    {type: 'epicsConfigSet', op: 'toggle'}, {type: 'epicsConfigSet', op: 'toggle'}, {type: 'epicsConfigSet', op: 'only'}, {type: 'epicsConfigSet', op: 'all'},
    {type: 'epicsConfig'}, {type: 'move', delta: 1}, {type: 'move', delta: -1},
  ]);
  assert.deepEqual(k('', {escape: true}), {type: 'back'});
});

test('the popup: its key hint line, a row per state and column; a click on a row toggles it and saves', () => {
  const [open] = act(ON, {type: 'epicsConfig'});
  const ctx = ctxOf(open);
  const lines = (ctx.popup.lines ?? []).map((l) => lineText(l));
  assert.match(lines[0] ?? '', /^↑↓ row · Space toggles · o only this · a all · Esc$/);
  for (const t of ['[x] closeable', '[x] parked', '[x] done', '[x] PRs', '[x] STATE', 'order ‹ as planned ›', '[collapse all epics]']) assert.ok(lines.some((l) => l.includes(t)), t);
  const box = popupBox(open, ctx, 110);
  const at = lines.findIndex((l) => l.includes('closeable'));
  const [next, effect] = act(open, {type: 'click', line: (box?.top ?? 0) + 2 + at, col: (box?.textLeft ?? 0) + 3});
  const config = {...EPICS_CONFIG, hidden: ['close']};
  assert.deepEqual([next.epicsConfig, effect], [config, {type: 'saveEpicsConfig', config}]);
  assert.equal(next.popup?.kind === 'epicsConfig' ? EPICS_CONFIG_ROWS[next.popup.cursor] : null, EPICS_CONFIG_ROWS[5], 'the cursor goes to the clicked row');
  assert.ok((ctxOf(next).popup.lines ?? []).some((l) => lineText(l).includes('[ ] closeable')));
});

// ---- the state filter ----

test('the filter off: every epic shows, no filter text, nothing hidden', () => {
  assert.equal(filterText(EPICS_CONFIG), '');
  const bar = lineOf(textOf(ON), CONFIGURE_MARK);
  assert.doesNotMatch(bar, /filter|hidden/);
  assert.ok(textOf(ON).some((l) => l.includes('Sharp shears')));
});

test('hide some: "filter: -closeable", the hidden epics counted; keys toggle a state on and off', () => {
  const [open] = act(ON, {type: 'epicsConfig'});
  const row = EPICS_CONFIG_ROWS.findIndex((r) => r.kind === 'state' && r.state === 'close');
  let s = open;
  for (let i = 0; i < row; i += 1) s = act(s, {type: 'move', delta: 1})[0];
  const [hid, effect] = act(s, {type: 'epicsConfigSet', op: 'toggle'});
  assert.deepEqual(effect, {type: 'saveEpicsConfig', config: {...EPICS_CONFIG, hidden: ['close']}});
  const lines = textOf({...hid, popup: null});
  assert.match(lineOf(lines, CONFIGURE_MARK), /^filter: -closeable · 1 hidden +\[configure\]$/);
  assert.ok(!lines.some((l) => l.includes('Sharp shears')));
  assert.ok(!lines.some((l) => l.includes('TOOLS THAT LAST')), 'a heading with no epic left does not show');
  const two = withConfig({...EPICS_CONFIG, hidden: ['close', 'parked']});
  assert.match(lineOf(textOf(two), CONFIGURE_MARK), /^filter: -closeable -parked · 2 hidden/);
  assert.deepEqual(act(hid, {type: 'epicsConfigSet', op: 'toggle'})[0].epicsConfig, EPICS_CONFIG, 'a second toggle shows it again');
});

test('only some: "filter: only working", every other state hidden and counted; a shows all again', () => {
  const [open] = act(ON, {type: 'epicsConfig'});
  const row = EPICS_CONFIG_ROWS.findIndex((r) => r.kind === 'state' && r.state === 'working');
  const [only, effect] = act({...open, popup: {kind: 'epicsConfig', cursor: row}}, {type: 'epicsConfigSet', op: 'only'});
  assert.deepEqual(only.epicsConfig, onlyState(EPICS_CONFIG, 'working'));
  assert.equal(effect?.type, 'saveEpicsConfig');
  const lines = textOf({...only, popup: null});
  assert.match(lineOf(lines, CONFIGURE_MARK), /^filter: only working · 5 hidden/);
  assert.ok(lines.some((l) => l.includes('Raised beds')));
  for (const gone of ['New fence', 'Sharp shears', 'A pond', 'Hedge maze', '▸ Done']) assert.ok(!lines.some((l) => l.includes(gone)), gone);
  assert.ok(lines.some((l) => l.includes('No epic')), 'the tasks with no epic are no state: they stay');
  assert.deepEqual(act(only, {type: 'epicsConfigSet', op: 'all'})[0].epicsConfig.hidden, []);
  assert.equal(act({...open, popup: {kind: 'epicsConfig', cursor: EPICS_CONFIG_ROWS.length - 1}}, {type: 'epicsConfigSet', op: 'only'})[0].message, 'o acts on a state row');
});

test('every epic hidden: the line of the filter stays, with a text that says how to change it', () => {
  const s: Show = {epics: [epic('a', 'Apples', [ref('pick', 'working')])]};
  const lines = textOf(withConfig({...EPICS_CONFIG, hidden: ['working']}), snapOf(s, [lane('pick', 'working')]));
  assert.match(lineOf(lines, CONFIGURE_MARK), /filter: -working · 1 hidden/);
  assert.ok(lines.some((l) => l.includes('The state filter hides every epic. C or [configure] changes it.')));
});

// ---- columns, order, folds ----

test('a column off takes no room; the order by name; collapse and expand every epic', () => {
  const noDone = textOf(withConfig({...EPICS_CONFIG, off: ['done']}));
  assert.match(lineOf(noDone, 'EPIC'), /^EPIC +STATE +PRs$/);
  assert.ok(!noDone.some((l) => l.includes('2/4')));
  const noPrs = textOf(withConfig({...EPICS_CONFIG, off: ['prs']}));
  assert.match(lineOf(noPrs, 'EPIC'), /^EPIC +STATE +DONE$/);
  assert.ok(!noPrs.some((l) => l.includes('#42')));
  assert.ok(!textOf(withConfig({...EPICS_CONFIG, off: ['prs']}), RICH, 48).some((l) => l.includes('#42')), 'also narrow');
  const byName = textOf(withConfig({...EPICS_CONFIG, sort: 'name'}));
  assert.ok(byName.findIndex((l) => l.includes('New fence')) < byName.findIndex((l) => l.includes('Raised beds')));
  const given = textOf(ON);
  assert.ok(given.findIndex((l) => l.includes('Raised beds')) < given.findIndex((l) => l.includes('New fence')));
  const fold = (open: boolean): number => EPICS_CONFIG_ROWS.findIndex((r) => r.kind === 'fold' && r.open === open);
  const [shut, saved] = act({...ON, popup: {kind: 'epicsConfig', cursor: fold(false)}}, {type: 'epicsConfigSet', op: 'toggle'});
  assert.equal(saved?.type, 'saveEpicsFold');
  assert.equal(shut.popup?.kind, 'epicsConfig', 'the popup stays open');
  assert.ok(!textOf({...shut, popup: null}).some((l) => l.includes('fill-beds')));
  const [opened] = act(shut, {type: 'epicsConfigSet', op: 'toggle', row: fold(true)});
  assert.ok(textOf({...opened, popup: null}).some((l) => l.includes('fill-beds')));
});

// ---- kept across a restart ----

test('the settings are kept in panel-ui.json and read at start; other keys stay; a broken value is the default', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-epics-config-'));
  after(() => rmSync(dir, {recursive: true, force: true}));
  const file = join(dir, 'panel-ui.json');
  assert.deepEqual(readEpicsConfig(file), EPICS_CONFIG, 'no file: the default');
  writeEpicsFolds(file, ['-e:fence']);
  const config: EpicsConfig = {hidden: ['close', 'parked'], off: ['done'], sort: 'name'};
  writeEpicsConfig(file, config);
  assert.deepEqual(readEpicsConfig(file), config);
  assert.deepEqual([...readEpicsFolds(file)], ['-e:fence'], 'the folds stay');
  writeEpicsFolds(file, []);
  assert.deepEqual(readEpicsConfig(file), config, 'a later write of another key keeps the settings');
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')).epics_config, config);
  writeFileSync(file, JSON.stringify({graph_view: 'map', map_layout: 'auto', epics_config: {hidden: ['close', 'nonsense', 3], off: 'all', sort: 'random'}}));
  assert.deepEqual(readEpicsConfig(file), {hidden: ['close'], off: [], sort: 'given'});
  assert.deepEqual(epicsConfigOf(null), EPICS_CONFIG);
  assert.deepEqual(epicsConfigOf([1]), EPICS_CONFIG);
});

test('a pull request of another repository: every number has the short name of its repository', () => {
  const snap = snapOf(GARDEN, LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs: [pr(7, {headRefOid: undefined}, 'acme/shed'), pr(9)]} : l)));
  assert.match(lineOf(textOf(ON, snap), '! paint-fence'), / ga#9 sh#7$/, 'both short, the newest first');
});
