// The top tabs (control │ standup) and the standup screen (view-standup.json): the layout the user
// picked ("Day by day"), the ` key and a click on a tab name, Esc back, the screen kept across a
// restart, Enter on an item (its first listed lane on the standup tab, or "cleared"), a click on #N,
// c and its command (lane.sh standup summary --note), the missing-file message, the source's read.
// Day first: Still going, then each day, each with its repositories (items by project, no project heading); [copy] of a day (lane.sh standup copy
// --day), a fold per day and per repository, collapse all and expand all, the folds kept in panel-ui.json.
import assert from 'node:assert/strict';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {dayLabel, LANE_CLEARED, mergeStandupSummaries, NEEDS_NEWER_ENGINE, parseStandupSummary, standupBlocks, standupFailedText, standupItems, standupShareable} from '../src/model/standup-summary.js';
import {standupFooterLine, standupScreen, topTabLine} from '../src/model/standup-summary-cells.js';
import type {Lane, StandupSummary, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {mockEffects, realEffects} from '../src/source/effects.js';
import {FileSource} from '../src/source/file-source.js';
import {readScreen, readStandupFolds, writeGraphView, writeScreen, writeStandupFolds} from '../src/source/ui-state.js';
import {MockSource} from '../src/source/view-source.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {settle} from '../src/state/update.js';
import {App} from '../src/ui/App.js';

const root = mkdtempSync(join(tmpdir(), 'panel-standup-summary-'));
after(() => rmSync(root, {recursive: true, force: true}));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '');
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 20));

const laneOf = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const open = laneOf('rate-limit');
const REPO = open.root;
// the file the engine writes (src/standup.sh su_summary), as its words really are
const FILE = {
  view_version: 1, since: '2026-12-07', today: '2026-12-09',
  still_going: [
    {key: 'a', name: 'Standup summary tab in the panel', name_from: 'title', status: 'in_progress', started: '2026-12-09', age_days: 0,
      now: 'planning the layout; you pick it on the hub', pr: null, lanes: [{lane: open.lane, where: 'open'}]},
    {key: 'b', name: 'Opencode profiles with environment credentials or any provider', name_from: 'pr', status: 'in_review', started: '2026-12-07', age_days: 2,
      now: 'in review: waiting on CI or human review', pr: {n: 900, url: 'https://github.com/o/r/pull/900'}, lanes: [{lane: 'gone', where: 'cleared'}]},
    {key: 'c', name: 'Data rules phase 7', name_from: 'title', status: 'blocked', started: '2026-12-06', age_days: 3,
      now: 'waits for your choice on the vendor list', pr: null, lanes: [{lane: 'gone2', where: 'cleared'}]},
  ],
  days: [
    {day: '2026-12-09', done: [{key: 'd', name: 'Standup timeline, the standup tab and the standup skill', name_from: 'pr', pr: {n: 899, url: 'https://github.com/o/r/pull/899'},
      lanes: [{lane: 'gone3', where: 'cleared'}], at: '2026-12-09T10:00:00Z'}]},
    {day: '2026-12-08', done: [{key: 'e', name: 'No test process or event outlives or escapes its test', name_from: 'pr', pr: {n: 894, url: 'https://github.com/o/r/pull/894'},
      lanes: [{lane: 'gone4', where: 'cleared'}], at: '2026-12-08T10:00:00Z'}]},
  ],
};
const SUMMARY = parseStandupSummary(JSON.stringify(FILE), REPO) as StandupSummary;
const SNAP: ViewSnapshot = {...FIXTURE, standup: SUMMARY};

function ctxOf(state: PanelState, snap: ViewSnapshot = SNAP, columns = 60, rows = 40) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
}
const ON: PanelState = {...INITIAL, screen: 'standup'};

test('parse: the engine file, checked; a bad or newer file is none; two repositories merge, newest first', () => {
  assert.equal(SUMMARY.still_going.length, 3);
  assert.equal(SUMMARY.still_going[0]?.root, REPO);
  assert.equal(parseStandupSummary('{"view_version": 2}', REPO), null);
  assert.equal(parseStandupSummary('not json', REPO), null);
  const other = parseStandupSummary(JSON.stringify({...FILE, since: '2026-12-05', today: '2026-12-09', still_going: [],
    days: [{day: '2026-12-09', done: [{key: 'z', name: 'Other repo change', pr: null, lanes: [], at: '2026-12-09T12:00:00Z'}]}]}), '/other') as StandupSummary;
  const m = mergeStandupSummaries([SUMMARY, null, other]) as StandupSummary;
  assert.equal(m.since, '2026-12-05');
  assert.deepEqual(m.roots, [REPO, '/other']);
  assert.deepEqual(m.days[0]?.done.map((d) => d.name), ['Other repo change', 'Standup timeline, the standup tab and the standup skill']);
  assert.equal(mergeStandupSummaries([null]), undefined);
  assert.equal(dayLabel('2026-12-09', '2026-12-09'), 'Today · Wed Dec 9');
  assert.equal(dayLabel('2026-12-08', '2026-12-09'), 'Yesterday · Tue Dec 8');
  assert.equal(dayLabel('2026-12-07', '2026-12-09'), 'Mon Dec 7');
});

test('top tabs: control │ epics │ standup, the active one bold with ▌, since when on the standup screen', () => {
  assert.equal(lineText(topTabLine('control', SUMMARY, 60)), '▌control│epics│standup  ` switches');
  assert.equal(lineText(topTabLine('standup', SUMMARY, 60)), 'control│epics│▌standup  since Mon Dec 7 · ` switches');
  assert.equal(topTabLine('standup', SUMMARY, 60).find((s) => s.text === '▌standup')?.bold, true);
  assert.equal(lineText(topTabLine('standup', SUMMARY, 18)), 'c│e│▌standup', 'a narrow line: the active name');
});

// a line with `right` at the right edge of 60 columns
const row = (left: string, right: string, width = 60): string => `${left}${' '.repeat(width - left.length - right.length)}${right}`;

test('layout A at 60 columns, day first: Still going, then the days newest first, each with its repository under it, the legend and buttons', () => {
  const text = standupScreen(SUMMARY, 60, -1).lines.map(lineText);
  assert.deepEqual(text.slice(0, 9), [
    '▾ Still going  (started earlier, not finished)',
    '  ▾ example-app',
    row('    ◐ Standup summary tab in the panel', 'today'),
    '      planning the layout; you pick it on the hub',
    row('    ◐ Opencode profiles with environment credentials', '2 days'),
    '      or any provider',
    row('      in review: waiting on CI or human review', '#900'),
    row('    ■ Data rules phase 7', '3 days'),
    '      blocked: waits for your choice on the vendor list',
  ]);
  // a long name is never cut: it wraps under the text, the PR stays at the right of its first line
  assert.deepEqual(text.slice(9), ['', row('▾ Today · Wed Dec 9', '[copy]'), '  ▾ example-app', row('    ✓ Standup timeline, the standup tab and the standup', '#899'), '      skill',
    '', row('▾ Yesterday · Tue Dec 8', '[copy]'), '  ▾ example-app', row('    ✓ No test process or event outlives or escapes its', '#894'), '      test']);
  assert.doesNotMatch(text.join('\n'), /…/, 'no name or text is cut with …');
  const screen = standupScreen(SUMMARY, 60, -1);
  assert.deepEqual([screen.itemLines, screen.itemLast], [[0, 1, 2, 4, 7, 10, 11, 12, 15, 16, 17], [0, 1, 3, 6, 8, 10, 11, 13, 15, 16, 18]],
    'each stop (a heading or an item) from its first to its last wrapped line');
  for (const l of text) assert.ok(l.length <= 60, `fits 60 columns: ${l}`);
  assert.equal(lineText(standupFooterLine(90)), '✓ done  ◐ ongoing  ■ blocked   [? keys] [- collapse all] [+ expand all] [c copy for Slack]');
  assert.equal(lineText(standupFooterLine(60)), '[? keys] [- collapse all] [+ expand all] [c copy for Slack]', 'narrower: the legend goes first');
  assert.equal(lineText(standupFooterLine(40)), '[? keys] [c copy for Slack]', 'narrower still: the fold buttons go too');
});

test('layout A at 40 and 30 columns: names wrap, never cut; under 40 the age and the PR go first', () => {
  const at40 = standupScreen(SUMMARY, 40, -1).lines.map(lineText);
  for (const l of at40) assert.ok(l.length <= 40, `fits 40: ${l}`);
  assert.deepEqual(at40.slice(6, 11), [row('    ◐ Opencode profiles with', '2 days', 40), '      environment credentials or', '      any provider',
    row('      in review: waiting on CI or', '#900', 40), '      human review'], 'the whole name, wrapped under the text; the PR on the first line of its text');
  assert.doesNotMatch(at40.join('\n'), /…/);
  const at30 = standupScreen(SUMMARY, 30, -1).lines.map(lineText);
  for (const l of at30) assert.ok(l.length <= 30, `fits 30: ${l}`);
  assert.doesNotMatch(at30.join('\n'), /#900|2 days/, 'no age and no PR under 40 columns');
});

test('the ` key and a click on a tab name switch the screen and keep it; Esc goes back to control', () => {
  assert.deepEqual(keyToIntent('`', {} as Key, 'list'), {type: 'screen', screen: 'toggle'});
  assert.deepEqual(keyToIntent('c', {} as Key, 'list'), {type: 'standupNote'});
  const [epics] = update(INITIAL, {type: 'screen', screen: 'toggle'}, ctxOf(INITIAL));
  assert.equal(epics.screen, 'epics');
  const [on, save] = update(epics, {type: 'screen', screen: 'toggle'}, ctxOf(epics));
  assert.equal(on.screen, 'standup');
  assert.deepEqual(save, {type: 'saveScreen', screen: 'standup'});
  const [back, save2] = update(on, {type: 'back'}, ctxOf(on));
  assert.equal(back.screen, 'control');
  assert.deepEqual(save2, {type: 'saveScreen', screen: 'control'});
  // a click on "standup" in the first line (col 15..21 of "▌control│epics│standup")
  const [clicked] = update(INITIAL, {type: 'click', line: 0, col: 16}, ctxOf(INITIAL));
  assert.equal(clicked.screen, 'standup');
  const [again] = update(clicked, {type: 'click', line: 0, col: 2}, ctxOf(clicked));
  assert.equal(again.screen, 'control');
});

test('the screen is kept across a restart in panel-ui.json, beside the graph view', () => {
  const file = join(root, 'ui', 'panel-ui.json');
  assert.equal(readScreen(file), 'control', 'no file: control');
  writeGraphView(file, 'time');
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), {graph_view: 'time', map_layout: 'auto'}, 'no screen key until one is chosen');
  writeScreen(file, 'standup');
  assert.equal(readScreen(file), 'standup');
  writeGraphView(file, 'map');
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), {graph_view: 'map', map_layout: 'auto', screen: 'standup'}, 'a view write keeps the screen');
});

test('the mounted panel: the standup screen from the start (initial), the first line, Esc back', async () => {
  const app = render(<App source={new MockSource(SNAP)} effects={{run: async () => ({ok: true, message: ''})}} size={{columns: 70, rows: 30}} mouse={false} initial={{screen: 'standup'}} />);
  await tick();
  let lines = strip(app.lastFrame()).split('\n');
  assert.match(lines[0] ?? '', /control│epics│▌standup {2}since Mon Dec 7/);
  assert.match(lines[1] ?? '', /▾ Still going/, 'Still going first');
  assert.match(lines[2] ?? '', /▾ example-app/, 'its repository under it');
  assert.ok(lines.some((l) => /Today · Wed Dec 9/.test(l)));
  assert.ok(lines.some((l) => /\[c copy for Slack\]/.test(l)), 'the buttons line');
  app.stdin.write('\x1b');
  await tick();
  lines = strip(app.lastFrame()).split('\n');
  assert.match(lines[0] ?? '', /▌control│epics│standup/);
  assert.match(lines.join('\n'), /NEEDS YOU/, 'the control screen as before');
  app.unmount();
});

test('the missing file: the screen says the summary needs a newer engine; the tabs still work', () => {
  const lines = standupScreen(undefined, 60, 0).lines.map(lineText);
  assert.equal(lines[0], NEEDS_NEWER_ENGINE);
  const s = ctxOf(ON, FIXTURE);
  const [st, e] = update(ON, {type: 'standupNote'}, s);
  assert.equal(e, null);
  assert.equal(st.message, NEEDS_NEWER_ENGINE);
  assert.equal(update(ON, {type: 'back'}, s)[0].screen, 'control');
});

test('Enter opens the first listed lane on this screen at its standup tab; Esc closes it; a cleared one says so', () => {
  const ctx = ctxOf(ON);
  assert.deepEqual(standupItems(SUMMARY).map((i) => i.kind), ['block', 'group', 'going', 'going', 'going', 'block', 'group', 'done', 'block', 'group', 'done'],
    'the stops: each heading, then its changes');
  const first = {...ON, standupCursor: 2};
  const [opened, e] = update(first, {type: 'activate'}, ctx);
  assert.deepEqual([opened.screen, opened.mode, opened.tab, opened.cursorId, e], ['standup', 'list', 'standup', null, null]);
  assert.equal(ctxOf(opened).detailLane?.lane, open.lane);
  const [shut, e1] = update(opened, {type: 'back'}, ctxOf(opened));
  assert.deepEqual([shut, e1], [first, null], 'Esc: the same screen, the same item, the tab of control as before');
  for (const columns of [60, 130]) {
    const c = ctxOf(opened, SNAP, columns);
    const title = c.standup?.itemLines[2] ?? -1;
    assert.ok(title >= (c.standup?.top ?? 0) && title < (c.standup?.top ?? 0) + c.layout.listRows, 'the list is beside or above the details');
    assert.equal(update(opened, {type: 'click', line: (c.layout.detail?.top ?? 0) + 1, col: (c.layout.detail?.left ?? 0) + 2}, c)[0].screen, 'standup');
    // a click on a heading of the list folds it; the details stay
    const [folded] = update(opened, {type: 'click', line: c.layout.listTop - (c.standup?.top ?? 0) + (c.standup?.itemLines[1] ?? 0), col: 3}, c);
    assert.deepEqual([folded.inPlace?.key, folded.standupCollapsed.size], [laneKey(open), 1]);
  }
  const [moved] = update(first, {type: 'move', delta: 1}, ctx);
  assert.equal(moved.standupCursor, 3);
  const [cleared, e2] = update(moved, {type: 'activate'}, ctxOf(moved));
  assert.equal(cleared.screen, 'standup', 'the screen stays');
  assert.equal(cleared.message, LANE_CLEARED);
  assert.equal(e2, null);
  const [last] = update(ON, {type: 'edge', to: 'last'}, ctx);
  assert.equal(last.standupCursor, 10);
});

test('a click on an item selects it, a second click opens it; a click on #N opens the PR', () => {
  const ctx = ctxOf(ON);
  // line 0: the top tabs; the screen starts on line 1: Still going, the project heading, then item 2 on line 3, its now line 4, item 3 on line 5
  const [sel] = update(ON, {type: 'click', line: 5, col: 7}, ctx);
  assert.equal(sel.standupCursor, 3);
  const [open2, none2] = update({...ON, standupCursor: 2}, {type: 'click', line: 3, col: 7}, ctx);
  assert.deepEqual([open2.screen, open2.inPlace?.key, none2], ['standup', laneKey(open), null], 'a click on the selected item opens its lane here');
  const prLine = standupScreen(SUMMARY, 58, 0).lines.findIndex((l) => lineText(l).endsWith('#900'));
  const col = lineText(standupScreen(SUMMARY, 58, 0).lines[prLine] ?? []).indexOf('#900');
  const [, pr] = update(ON, {type: 'click', line: 1 + prLine, col: col + 1}, ctx);
  assert.deepEqual(pr, {type: 'openUrl', url: 'https://github.com/o/r/pull/900'});
  const [, viaKey] = update({...ON, standupCursor: 3}, {type: 'openPr'}, ctx);
  assert.deepEqual(viaKey, {type: 'openUrl', url: 'https://github.com/o/r/pull/900'}, 'o opens the PR too');
});

test('c and [c copy for Slack]: the note of what the screen shows, lane.sh standup summary --note, in a popup', async () => {
  const ctx = ctxOf(ON);
  const [, e] = update(ON, {type: 'standupNote'}, ctx);
  assert.deepEqual(e, {type: 'standupNote', roots: [REPO]});
  // the buttons line is the last line of the screen, above the footer
  const footerLine = ctx.layout.listTop + ctx.listHeight - 1;
  const col = lineText(standupFooterLine(58)).indexOf('[c copy');
  assert.deepEqual(update(ON, {type: 'click', line: footerLine, col: col + 2}, ctx)[1], {type: 'standupNote', roots: [REPO]});
  // the real effect runs the plugin's command and shows what it printed
  const scripts = join(root, 'scripts');
  mkdirSync(scripts, {recursive: true});
  writeFileSync(join(scripts, 'lane.sh'), `#!/usr/bin/env bash\nprintf '%s\\n' "$*" >"${join(root, 'calls')}"\nprintf '**Standup since Dec 7**\\n\\n**Done**\\n- **X**\\n'\n`);
  chmodSync(join(scripts, 'lane.sh'), 0o755);
  const fx = realEffects({scriptsDir: scripts, sessionDir: root, env: {...process.env, XDG_STATE_HOME: join(root, 'st')}});
  const out = await fx.run({type: 'standupNote', roots: [REPO]});
  assert.equal(readFileSync(join(root, 'calls'), 'utf8').trim(), `standup summary --note --repo ${REPO}`);
  assert.equal(out.ok, true);
  assert.match(out.text ?? '', /\*\*Done\*\*/);
  const shown = settle(ON, {type: 'standupNote', roots: [REPO]}, out);
  assert.equal(shown.popup?.kind, 'note');
  const [closed] = update(shown, {type: 'standupNote'}, ctxOf(shown));
  assert.equal(closed.popup, null, 'c again closes it');
});

test('the source reads view-standup.json beside view.json, on its own stamp', async () => {
  const dir = join(root, 'lanes');
  mkdirSync(dir, {recursive: true});
  writeFileSync(join(dir, 'view.json'), JSON.stringify([]));
  const src = new FileSource([dir], {debounceMs: 5, pollMs: 50, watch: false});
  assert.equal(src.current().standup, undefined, 'no file: no summary (an older engine)');
  writeFileSync(join(dir, 'view-standup.json'), JSON.stringify(FILE));
  await src.refresh();
  assert.equal(src.current().standup?.still_going.length, 3);
  assert.equal(src.current().standup?.days[0]?.day, '2026-12-09');
});

test('a failed build: the screen and the keys say why, never that the engine is too old', async () => {
  const dir = join(root, 'failed');
  mkdirSync(dir, {recursive: true});
  writeFileSync(join(dir, 'view.json'), JSON.stringify([]));
  writeFileSync(join(dir, 'view-standup.error'), 'jq: error: syntax error, unexpected FIELD\n');
  const src = new FileSource([dir], {debounceMs: 5, pollMs: 50, watch: false});
  const why = src.current().standupError ?? '';
  assert.equal(why, 'jq: error: syntax error, unexpected FIELD');
  const lines = standupScreen(undefined, 80, 0, undefined, why).lines.map(lineText);
  assert.equal(lines[0], 'standup summary failed: jq: error: syntax error, unexpected FIELD');
  const s = ctxOf(ON, {...FIXTURE, standupError: why});
  assert.equal(s.standup?.error, why, 'the context carries the reason');
  assert.equal(update(ON, {type: 'standupNote'}, s)[0].message, standupFailedText(why));
  rmSync(join(dir, 'view-standup.error'));
  await src.refresh();
  assert.equal(src.current().standupError, undefined, 'a good build removes it');
});

// the groups: two repositories, one a monorepo with two projects and an item with no project, the other
// from an older engine (no repo field: the name of its repository folder)
const going = (key: string, name: string, repo: string | undefined, project: string | null | undefined, started: string, now: string, pr: number | null) => ({
  key, name, name_from: 'title', ...(repo !== undefined ? {repo, project} : {}), status: 'in_progress', started, age_days: 0, now,
  pr: pr ? {n: pr, url: `https://github.com/o/r/pull/${pr}`} : null, lanes: []});
const done = (key: string, name: string, repo: string | undefined, project: string | null | undefined, at: string, pr: number) => ({
  key, name, name_from: 'pr', ...(repo !== undefined ? {repo, project} : {}), pr: {n: pr, url: `https://github.com/o/r/pull/${pr}`}, lanes: [], at});
const MONO = {view_version: 1, since: '2026-12-07', today: '2026-12-09',
  still_going: [
    going('g1', 'Group the standup', 'development-skills', 'herdr-graph-engineering', '2026-12-09', 'grouping the tab', 910),
    going('g2', 'Theme toggle', 'development-skills', 'ui-design', '2026-12-08', 'adding the toggle', 911),
    going('g3', 'Plan the release', 'development-skills', null, '2026-12-07', 'writing the plan', null),
  ],
  days: [
    {day: '2026-12-09', done: [done('d1', 'Archive older standups', 'development-skills', 'herdr-graph-engineering', '2026-12-09T12:00:00Z', 907),
      done('d2', 'Hub fallback server', 'development-skills', 'ui-design', '2026-12-09T10:00:00Z', 905)]},
    {day: '2026-12-08', done: [done('d3', 'Standup summary tab', 'development-skills', 'herdr-graph-engineering', '2026-12-08T10:00:00Z', 902)]},
  ],
  groups: [{repo: 'development-skills', project: null, label: 'development-skills'}],
};
const OLD = {view_version: 1, since: '2026-12-08', today: '2026-12-09',
  still_going: [going('g4', 'Faster checkout', undefined, undefined, '2026-12-08', 'measuring', 31)],
  days: [{day: '2026-12-09', done: [done('d4', 'Fix the cart', undefined, undefined, '2026-12-09T11:00:00Z', 30)]}],
};
const GROUPED = mergeStandupSummaries([parseStandupSummary(JSON.stringify(MONO), '/w/development-skills'), parseStandupSummary(JSON.stringify(OLD), '/w/other-app')]) as StandupSummary;

test('blocks: Still going, then each day newest first; under each one group per repository, its items by project, no project last; an older file under its folder name', () => {
  const blocks = standupBlocks(GROUPED);
  assert.deepEqual(blocks.map((b) => [b.id, b.count, b.groups.map((g) => g.label)]), [
    ['going', 4, ['development-skills', 'other-app']],
    ['2026-12-09', 3, ['development-skills', 'other-app']],
    ['2026-12-08', 1, ['development-skills']],
  ]);
  assert.equal(GROUPED.still_going.find((g) => g.key === 'g3')?.project, null);
  assert.deepEqual(blocks[1]?.groups.map((g) => g.id), ['2026-12-09/development-skills', '2026-12-09/other-app'],
    'a group fold id: its day, then its repository');
  assert.deepEqual(standupItems(GROUPED).flatMap((i) => (i.kind === 'going' || i.kind === 'done' ? [i.item.key] : [])), ['g1', 'g2', 'g3', 'g4', 'd1', 'd2', 'd4', 'd3'],
    'the cursor follows the days, then the repositories, each by project, no project last');
  assert.equal(standupItems(GROUPED, new Set(['2026-12-09/development-skills (ui-design)'])).length, standupItems(GROUPED).length,
    'a kept project fold id of an older panel matches no group: ignored');
  const one = parseStandupSummary(JSON.stringify({...OLD, still_going: [], days: []}), '/w/other-app') as StandupSummary;
  assert.deepEqual(standupBlocks(one), [], 'nothing: no block');
});

test('one heading per repository, its items by project with no project heading; a blank line between blocks only', () => {
  const screen = standupScreen(GROUPED, 60, -1);
  const text = screen.lines.map(lineText);
  assert.deepEqual(text, [
    '▾ Still going  (started earlier, not finished)',
    '  ▾ development-skills',
    row('    ◐ Group the standup', 'today'),
    row('      grouping the tab', '#910'),
    row('    ◐ Theme toggle', 'today'),
    row('      adding the toggle', '#911'),
    row('    ◐ Plan the release', 'today'),
    '      writing the plan',
    '  ▾ other-app',
    row('    ◐ Faster checkout', 'today'),
    row('      measuring', '#31'),
    '',
    row('▾ Today · Wed Dec 9', '[copy]'),
    '  ▾ development-skills',
    row('    ✓ Archive older standups', '#907'),
    row('    ✓ Hub fallback server', '#905'),
    '  ▾ other-app',
    row('    ✓ Fix the cart', '#30'),
    '',
    row('▾ Yesterday · Tue Dec 8', '[copy]'),
    '  ▾ development-skills',
    row('    ✓ Standup summary tab', '#902'),
  ]);
  assert.deepEqual(screen.itemLines, [0, 1, 2, 4, 6, 8, 9, 12, 13, 14, 15, 16, 17, 19, 20, 21], 'each stop where the cursor finds it');
  assert.ok(screen.lines[12]?.some((s) => s.text.includes('Today') && s.bold), 'a day heading is bold');
  assert.ok(screen.lines[13]?.some((s) => s.text.includes('development-skills') && s.color === 'cyan'), 'a repository heading is cyan');
  assert.ok(!text.some((l) => l.includes('(herdr-graph-engineering)') || l.includes('(ui-design)')), 'no project heading');
  for (const l of text) assert.ok(l.length <= 60, `fits 60 columns: ${l}`);
  for (const w of [40, 30]) for (const l of standupScreen(GROUPED, w, -1).lines.map(lineText)) assert.ok(l.length <= w, `fits ${w}: ${l}`);
});

test('moving up from a change goes to its repository heading, then its day heading, each kept in view', () => {
  const snap: ViewSnapshot = {...FIXTURE, standup: GROUPED};
  // 12 rows: a window of 10 screen lines
  let st = update({...ON}, {type: 'edge', to: 'last'}, ctxOf(ON, snap, 60, 12))[0];
  assert.equal(st.standupCursor, 15);
  const up = (s: PanelState): PanelState => update(s, {type: 'move', delta: -1}, ctxOf(s, snap, 60, 12))[0];
  const lines = standupScreen(GROUPED, 58, -1).itemLines;
  for (const want of [14, 13, 12]) {
    st = up(st);
    assert.equal(st.standupCursor, want);
    const at = lines[want] ?? 0;
    assert.ok(at >= st.standupScroll && at < st.standupScroll + 10, `stop ${want} (line ${at}) in view from ${st.standupScroll}`);
  }
  assert.equal(standupItems(GROUPED)[13]?.kind, 'block', 'the day heading is a stop');
});

// the folds: a day, a repository under a day, collapse all and expand all, kept in panel-ui.json
const GSNAP: ViewSnapshot = {...FIXTURE, standup: GROUPED};
const gctx = (st: PanelState) => ctxOf(st, GSNAP, 60, 40);
const TODAY = 7; // the stop of the Today block in GROUPED

test('fold a day: Space, Enter or a click on its heading or marker; a folded day shows its count; the folds are saved', () => {
  const at = {...ON, standupCursor: TODAY};
  const [shut, save] = update(at, {type: 'fold', open: null}, gctx(at));
  assert.deepEqual([...shut.standupCollapsed], ['2026-12-09']);
  assert.deepEqual(save, {type: 'saveStandupFold', collapsed: ['2026-12-09']});
  assert.equal(shut.standupCursor, TODAY, 'the cursor stays on the heading');
  const text = standupScreen(GROUPED, 60, -1, shut.standupCollapsed).lines.map(lineText);
  assert.ok(text.includes(row('▸ Today · Wed Dec 9  (3)', '[copy]')), 'folded: ▸ and its count');
  assert.doesNotMatch(text.join('\n'), /Archive older standups|Hub fallback server|Fix the cart/, 'its changes are hidden');
  assert.equal(standupItems(GROUPED, shut.standupCollapsed).length, standupItems(GROUPED).length - 5);
  const [again] = update(shut, {type: 'activate'}, gctx(shut));
  assert.deepEqual([...again.standupCollapsed], [], 'Enter on a heading unfolds it');
  assert.deepEqual([...update(at, {type: 'fold', open: false}, gctx(at))[0].standupCollapsed], ['2026-12-09'], '← folds');
  assert.equal(update(at, {type: 'fold', open: true}, gctx(at))[1], null, '→ on an open heading changes nothing');
  // a click on the marker (col 1 of its line; line 0 is the top tabs, the screen starts on line 1)
  const ctx = gctx(ON);
  const [clicked] = update(ON, {type: 'click', line: 1 + 12, col: 1}, ctx);
  assert.deepEqual([...clicked.standupCollapsed], ['2026-12-09'], 'a click on the marker folds it');
  const [label] = update(ON, {type: 'click', line: 1 + 12, col: 5}, ctx);
  assert.deepEqual([...label.standupCollapsed], ['2026-12-09'], 'a click on the heading folds it too');
});

test('fold a repository under a day: ← on a change folds its repository and selects the repository heading; Space toggles it', () => {
  const items = standupItems(GROUPED);
  const d2 = items.findIndex((i) => i.kind === 'done' && i.item.key === 'd2');
  const at = {...ON, standupCursor: d2};
  const [shut] = update(at, {type: 'fold', open: false}, gctx(at));
  assert.deepEqual([...shut.standupCollapsed], ['2026-12-09/development-skills']);
  const now = standupItems(GROUPED, shut.standupCollapsed)[shut.standupCursor];
  assert.equal(now?.kind === 'group' ? now.id : '', '2026-12-09/development-skills', 'the cursor on the repository heading');
  const text = standupScreen(GROUPED, 60, -1, shut.standupCollapsed).lines.map(lineText);
  assert.ok(text.includes('  ▸ development-skills  (2)'), 'folded: ▸ and its count');
  assert.ok(text.includes('  ▾ development-skills'), 'the same repository in Still going stays open');
  assert.doesNotMatch(text.join('\n'), /Hub fallback server|Archive older standups/);
  const [open2] = update(shut, {type: 'fold', open: null}, gctx(shut));
  assert.deepEqual([...open2.standupCollapsed], [], 'Space on the heading unfolds it');
});

test('collapse all and expand all: - and + (and the footer buttons) fold every block and unfold everything', () => {
  const at = {...ON, standupCursor: 11};
  const [shut, save] = update(at, {type: 'foldGroup', section: null, open: false}, gctx(at));
  assert.deepEqual([...shut.standupCollapsed].sort(), ['2026-12-08', '2026-12-09', 'going']);
  assert.deepEqual(save, {type: 'saveStandupFold', collapsed: [...shut.standupCollapsed]});
  assert.equal(standupItems(GROUPED, shut.standupCollapsed).length, 3, 'only the three block headings');
  assert.equal(shut.standupCursor, 1, 'the cursor on the block of the change it was on (Today)');
  assert.deepEqual(standupScreen(GROUPED, 60, -1, shut.standupCollapsed).lines.map(lineText),
    ['▸ Still going  (4)', '', row('▸ Today · Wed Dec 9  (3)', '[copy]'), '', row('▸ Yesterday · Tue Dec 8  (1)', '[copy]')]);
  const [all] = update({...shut, standupCollapsed: new Set([...shut.standupCollapsed, '2026-12-08/x'])}, {type: 'foldGroup', section: null, open: true}, gctx(shut));
  assert.deepEqual([...all.standupCollapsed], [], 'expand all clears every fold, a repository one too');
  // the footer buttons, on the last line of the screen (100 columns: the whole footer fits)
  const wide = ctxOf(ON, GSNAP, 100, 40);
  const foot = wide.layout.listTop + wide.listHeight - 1;
  const t = lineText(standupFooterLine(98));
  assert.deepEqual([...update(ON, {type: 'click', line: foot, col: t.indexOf('[- collapse') + 2}, wide)[0].standupCollapsed].sort(), ['2026-12-08', '2026-12-09', 'going']);
  assert.deepEqual([...update(shut, {type: 'click', line: foot, col: t.indexOf('[+ expand') + 2}, ctxOf(shut, GSNAP, 100, 40))[0].standupCollapsed], []);
});

test('the folds are kept across a restart in panel-ui.json; every other write keeps them; the mounted panel starts folded', async () => {
  const file = join(root, 'ui-folds', 'panel-ui.json');
  assert.deepEqual([...readStandupFolds(file)], [], 'no file: nothing folded');
  writeScreen(file, 'standup');
  writeStandupFolds(file, ['2026-12-09', '2026-12-08/development-skills (herdr-graph-engineering)']);
  assert.deepEqual([...readStandupFolds(file)], ['2026-12-09', '2026-12-08/development-skills (herdr-graph-engineering)']);
  writeGraphView(file, 'time');
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), {graph_view: 'time', map_layout: 'auto', screen: 'standup',
    standup_collapsed: ['2026-12-09', '2026-12-08/development-skills (herdr-graph-engineering)']}, 'a view write keeps the folds and the screen');
  writeFileSync(file, JSON.stringify({graph_view: 'map', map_layout: 'auto', standup_collapsed: [3, '', 'going']}));
  assert.deepEqual([...readStandupFolds(file)], ['going'], 'only fold ids are read');
  // the real effect writes them
  const fx = realEffects({scriptsDir: join(root, 'scripts'), sessionDir: root, env: {...process.env, XDG_STATE_HOME: join(root, 'st-folds')}});
  assert.equal((await fx.run({type: 'saveStandupFold', collapsed: ['2026-12-08']})).ok, true);
  assert.deepEqual([...readStandupFolds(join(root, 'st-folds', 'herdr-graph', 'panel-ui.json'))], ['2026-12-08']);
  // the mounted panel with the folds it read at start
  const app = render(<App source={new MockSource(GSNAP)} effects={{run: async () => ({ok: true, message: ''})}} size={{columns: 70, rows: 30}} mouse={false}
    initial={{screen: 'standup', standupCollapsed: new Set(['2026-12-09'])}} />);
  await tick();
  const frame = strip(app.lastFrame());
  assert.match(frame, /▸ Today · Wed Dec 9 {2}\(3\)/);
  assert.doesNotMatch(frame, /Hub fallback server/);
  app.unmount();
});

test('[copy] of a day, and c on a day heading: that day only (lane.sh standup copy --day); the footer says it copied and how many changes', async () => {
  const ctx = gctx(ON);
  const want = {type: 'standupNote', roots: ['/w/development-skills', '/w/other-app'], day: '2026-12-09', items: 3};
  const col = lineText(standupScreen(GROUPED, 58, -1).lines[12] ?? []).indexOf('[copy]');
  const [st, e] = update(ON, {type: 'click', line: 1 + 12, col: col + 2}, ctx);
  assert.deepEqual(e, want, 'a click on [copy]');
  assert.match(st.message, /copying the standup of Wed Dec 9/);
  const at = {...ON, standupCursor: TODAY};
  assert.deepEqual(update(at, {type: 'standupNote'}, gctx(at))[1], want, 'c on the day heading');
  assert.deepEqual(update(at, {type: 'standupNote', all: true}, gctx(at))[1], {type: 'standupNote', roots: ['/w/development-skills', '/w/other-app']},
    '[c copy for Slack] is always the whole note');
  assert.deepEqual(update({...ON, standupCursor: 12}, {type: 'standupNote'}, gctx(ON))[1], {type: 'standupNote', roots: ['/w/development-skills', '/w/other-app']},
    'c on a change: the whole note');
  // the real effect: the plugin's copy of that day, the footer line, then the popup
  const scripts = join(root, 'scripts-day');
  mkdirSync(scripts, {recursive: true});
  writeFileSync(join(scripts, 'lane.sh'), `#!/usr/bin/env bash\nprintf '%s\\n' "$*" >>"${join(root, 'calls-day')}"\nprintf '**Standup, Wed Dec 9**\\n\\n3 changes finished on Wed Dec 9, in 3 projects.\\n'\n`);
  chmodSync(join(scripts, 'lane.sh'), 0o755);
  const fx = realEffects({scriptsDir: scripts, sessionDir: root, env: {...process.env, XDG_STATE_HOME: join(root, 'st')}});
  const out = await fx.run(want as never);
  assert.deepEqual(readFileSync(join(root, 'calls-day'), 'utf8').trim().split('\n'),
    ['standup copy --day 2026-12-09 --repo /w/development-skills', 'standup copy --day 2026-12-09 --repo /w/other-app']);
  assert.equal(out.message, 'copied the standup of Wed Dec 9: 3 changes; select it and copy it');
  assert.match(out.text ?? '', /3 changes finished on Wed Dec 9/);
  const shown = settle(ON, want as never, out);
  assert.equal(shown.popup?.kind, 'note');
  assert.equal(shown.message, 'copied the standup of Wed Dec 9: 3 changes; select it and copy it');
});

test('the plain summary on top: parsed, word-wrapped above the groups with a blank line; an older file has none; two repositories each say theirs', () => {
  const text = '2 changes finished since Mon Dec 7, 1 of them today. Still going: 3 changes. Blocked: Data rules phase 7: your choice on the vendor list.';
  const s = parseStandupSummary(JSON.stringify({...FILE, summary: text}), REPO) as StandupSummary;
  assert.equal(s.summary, text);
  assert.equal(SUMMARY.summary, undefined, 'a file of an older engine has no summary');
  const lines = standupScreen(s, 40, -1).lines.map(lineText);
  const top = lines.slice(0, lines.indexOf(''));
  assert.equal(top.join(' '), text, 'the whole summary, nothing added');
  for (const l of top) assert.ok(l.length <= 40, `fits 40 columns: ${l}`);
  assert.equal(lines[top.length + 1], '▾ Still going', 'the blocks follow the blank line');
  assert.equal(standupScreen(SUMMARY, 40, -1).lines.map(lineText)[0], '▾ Still going', 'no summary: the blocks start at once');
  const other = parseStandupSummary(JSON.stringify({...FILE, summary: 'Nothing finished.'}), '/x/other-repo') as StandupSummary;
  assert.equal(mergeStandupSummaries([s, other])?.summary, `example-app: ${text} other-repo: Nothing finished.`);
});

// share all on the standup screen: [share] beside a change that has updates not shared yet (one click shares all of them)
const SHARE_LANE: Lane = {...open, standup: {entries: [
  {id: 1, type: 'started', at: '2026-12-09T09:00:00Z', text: 'started', by: 'engine'},
  {id: 2, type: 'main', at: '2026-12-09T10:00:00Z', text: 'a token bucket per client', by: 'agent'},
], in_progress: null, shared: null, unshared: 2}};
const SHARE_SNAP: ViewSnapshot = {...SNAP, lanes: FIXTURE.lanes.map((l) => (l.lane === open.lane ? SHARE_LANE : l))};

test('share: [share] beside a change with updates not shared yet; a click or s shares all of them through lane.sh', async () => {
  const lanes = new Map(SHARE_SNAP.lanes.map((l) => [laneKey(l), l]));
  const text = standupScreen(SUMMARY, 60, -1, undefined, '', standupShareable(SUMMARY, lanes)).lines.map(lineText);
  assert.equal(text[2], row('    ◐ Standup summary tab in the panel', '[share] today'));
  assert.equal(text.filter((l) => l.includes('[share]')).length, 1, 'only the change with something not shared; a cleared one has none');
  assert.equal(standupScreen(SUMMARY, 60, -1).lines.map(lineText).some((l) => l.includes('[share]')), false, 'nothing to share: no button');
  const ctx = ctxOf(ON, SHARE_SNAP);
  const col = (text[2] ?? '').indexOf('[share]');
  const [, e] = update(ON, {type: 'click', line: 3, col: col + 2}, ctx);
  assert.deepEqual(e && e.type === 'standupShare' ? e.lanes.map((l) => l.lane) : null, [open.lane]);
  assert.deepEqual(keyToIntent('s', {} as Key, 'list'), {type: 'start'});
  const [, viaKey] = update({...ON, standupCursor: 2}, {type: 'start'}, ctx);
  assert.deepEqual(viaKey && viaKey.type === 'standupShare' ? viaKey.lanes.map((l) => l.lane) : null, [open.lane], 's shares the selected change');
  const [nothing, none] = update({...ON, standupCursor: 3}, {type: 'start'}, ctx);
  assert.equal(none, null);
  assert.match(nothing.message, /nothing new to share/);
  // the real effect: lane.sh standup share --all, per lane
  const scripts = join(root, 'share-scripts');
  mkdirSync(scripts, {recursive: true});
  writeFileSync(join(scripts, 'lane.sh'), `#!/usr/bin/env bash\nprintf '%s\\n' "$*" >>"${join(root, 'share-calls')}"\necho "STANDUP x shared 2"\n`);
  chmodSync(join(scripts, 'lane.sh'), 0o755);
  const fx = realEffects({scriptsDir: scripts, sessionDir: root, env: {...process.env, XDG_STATE_HOME: join(root, 'st')}});
  const out = await fx.run({type: 'standupShare', lanes: [SHARE_LANE], what: 'x'});
  assert.equal(out.ok, true, out.message);
  assert.equal(readFileSync(join(root, 'share-calls'), 'utf8').trim(), `standup share --all --repo ${REPO} --lane ${open.lane}`);
});

test('share: [share] on a day heading, beside [copy], shares every change of that day', () => {
  const day = {...FILE, still_going: [], days: [{day: '2026-12-09', done: [{key: 'd', name: 'Done today', pr: null, lanes: [{lane: open.lane, where: 'open'}], at: '2026-12-09T10:00:00Z'}]}]};
  const sum = parseStandupSummary(JSON.stringify(day), REPO) as StandupSummary;
  const snap: ViewSnapshot = {...SHARE_SNAP, standup: sum};
  const lanes = new Map(snap.lanes.map((l) => [laneKey(l), l]));
  const text = standupScreen(sum, 60, -1, undefined, '', standupShareable(sum, lanes)).lines.map(lineText);
  assert.equal(text[0], row('▾ Today · Wed Dec 9', '[share] [copy]'));
  const [, e] = update(ON, {type: 'click', line: 1, col: (text[0] ?? '').indexOf('[share]') + 2}, ctxOf(ON, snap));
  assert.deepEqual(e && e.type === 'standupShare' ? e.lanes.map((l) => l.lane) : null, [open.lane]);
  const [, copy] = update(ON, {type: 'click', line: 1, col: (text[0] ?? '').indexOf('[copy]') + 2}, ctxOf(ON, snap));
  assert.equal(copy?.type, 'standupNote', '[copy] still copies the day');
});

test('share: the --mock preview names one lane.sh call per lane, each with its own repo, and --closed for a closed lane', async () => {
  const a: Lane = {...SHARE_LANE, lane: 'alpha', root: '/x/repo-one'};
  const b: Lane = {...SHARE_LANE, lane: 'beta', root: '/x/repo two', section: 'closed'};
  const out = await mockEffects.run({type: 'standupShare', lanes: [a, b], what: 'x'});
  assert.equal(out.ok, true);
  assert.equal(out.message, "mock: lane.sh standup share --all --repo /x/repo-one --lane alpha; mock: lane.sh standup share --all --repo '/x/repo two' --lane beta --closed");
});
