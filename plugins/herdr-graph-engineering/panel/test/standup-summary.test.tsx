// The top tabs (control │ standup) and the standup screen (view-standup.json): the layout the user
// picked ("Day by day"), the ` key and a click on a tab name, Esc back, the screen kept across a
// restart, Enter on an item (its first listed lane on the standup tab, or "cleared"), a click on #N,
// c and its command (lane.sh standup summary --note), the missing-file message, the source's read.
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
import {dayLabel, LANE_CLEARED, mergeStandupSummaries, NEEDS_NEWER_ENGINE, parseStandupSummary, standupGroups, standupItems} from '../src/model/standup-summary.js';
import {standupFooterLine, standupScreen, topTabLine} from '../src/model/standup-summary-cells.js';
import type {Lane, StandupSummary, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {realEffects} from '../src/source/effects.js';
import {FileSource} from '../src/source/file-source.js';
import {readScreen, writeGraphView, writeScreen} from '../src/source/ui-state.js';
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

test('top tabs: control │ standup, the active one bold with ▌, since when on the standup screen', () => {
  assert.equal(lineText(topTabLine('control', SUMMARY, 60)), '▌control│standup  ` switches');
  assert.equal(lineText(topTabLine('standup', SUMMARY, 60)), 'control│▌standup  since Mon Dec 7 · ` switches');
  assert.equal(topTabLine('standup', SUMMARY, 60).find((s) => s.text === '▌standup')?.bold, true);
  assert.equal(lineText(topTabLine('standup', SUMMARY, 18)), 'control│▌standup', 'both names at every width');
});

// a line with `right` at the right edge of 60 columns
const row = (left: string, right: string, width = 60): string => `${left}${' '.repeat(width - left.length - right.length)}${right}`;

test('layout A at 60 columns, under its repository: Still going with its age and now line, then the days newest first, the legend and buttons', () => {
  const text = standupScreen(SUMMARY, 60, -1).lines.map(lineText);
  assert.deepEqual(text.slice(0, 8), [
    'example-app',
    '  Still going  (started earlier, not finished)',
    row('   ◐ Standup summary tab in the panel', 'today'),
    '     planning the layout; you pick it on the hub',
    row('   ◐ Opencode profiles with environment credentials', '2 days'),
    '     or any provider',
    row('     in review: waiting on CI or human review', '#900'),
    row('   ■ Data rules phase 7', '3 days'),
  ]);
  // a long name is never cut: it wraps under the text, the PR stays at the right of its first line
  assert.deepEqual(text.slice(8), ['     blocked: waits for your choice on the vendor list', '  Today · Wed Dec 9', row('   ✓ Standup timeline, the standup tab and the standup', '#899'), '     skill',
    '  Yesterday · Tue Dec 8', row('   ✓ No test process or event outlives or escapes its', '#894'), '     test']);
  assert.doesNotMatch(text.join('\n'), /…/, 'no name or text is cut with …');
  const screen = standupScreen(SUMMARY, 60, -1);
  assert.deepEqual([screen.itemLines, screen.itemLast], [[2, 4, 7, 10, 13], [3, 6, 8, 11, 14]], 'each item from its first to its last wrapped line');
  for (const l of text) assert.ok(l.length <= 60, `fits 60 columns: ${l}`);
  assert.equal(lineText(standupFooterLine(60)), '✓ done  ◐ ongoing  ■ blocked   [? keys] [c copy for Slack]');
});

test('layout A at 40 and 30 columns: names wrap, never cut; under 40 the age and the PR go first', () => {
  const at40 = standupScreen(SUMMARY, 40, -1).lines.map(lineText);
  for (const l of at40) assert.ok(l.length <= 40, `fits 40: ${l}`);
  assert.deepEqual(at40.slice(6, 11), [row('   ◐ Opencode profiles with', '2 days', 40), '     environment credentials or', '     any provider',
    row('     in review: waiting on CI or', '#900', 40), '     human review'], 'the whole name, wrapped under the text; the PR on the first line of its text');
  assert.doesNotMatch(at40.join('\n'), /…/);
  const at30 = standupScreen(SUMMARY, 30, -1).lines.map(lineText);
  for (const l of at30) assert.ok(l.length <= 30, `fits 30: ${l}`);
  assert.doesNotMatch(at30.join('\n'), /#900|2 days/, 'no age and no PR under 40 columns');
});

test('the ` key and a click on a tab name switch the screen and keep it; Esc goes back to control', () => {
  assert.deepEqual(keyToIntent('`', {} as Key, 'list'), {type: 'screen', screen: 'toggle'});
  assert.deepEqual(keyToIntent('c', {} as Key, 'list'), {type: 'standupNote'});
  const [on, save] = update(INITIAL, {type: 'screen', screen: 'toggle'}, ctxOf(INITIAL));
  assert.equal(on.screen, 'standup');
  assert.deepEqual(save, {type: 'saveScreen', screen: 'standup'});
  const [back, save2] = update(on, {type: 'back'}, ctxOf(on));
  assert.equal(back.screen, 'control');
  assert.deepEqual(save2, {type: 'saveScreen', screen: 'control'});
  // a click on "standup" in the first line (col 9..15 of "▌control│standup")
  const [clicked] = update(INITIAL, {type: 'click', line: 0, col: 11}, ctxOf(INITIAL));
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
  assert.match(lines[0] ?? '', /control│▌standup {2}since Mon Dec 7/);
  assert.match(lines[1] ?? '', /example-app/, 'the repository heading first');
  assert.match(lines[2] ?? '', /Still going/);
  assert.ok(lines.some((l) => /Today · Wed Dec 9/.test(l)));
  assert.ok(lines.some((l) => /\[c copy for Slack\]/.test(l)), 'the buttons line');
  app.stdin.write('\x1b');
  await tick();
  lines = strip(app.lastFrame()).split('\n');
  assert.match(lines[0] ?? '', /▌control│standup/);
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

test('Enter opens the first listed lane on the control screen at its standup tab; a cleared one says so', () => {
  const ctx = ctxOf(ON);
  assert.equal(standupItems(SUMMARY).length, 5);
  const [opened, e] = update(ON, {type: 'activate'}, ctx);
  assert.equal(opened.screen, 'control');
  assert.equal(opened.mode, 'detail');
  assert.equal(opened.tab, 'standup');
  assert.equal(opened.cursorId, `L${laneKey(open)}`);
  assert.deepEqual(e, {type: 'saveScreen', screen: 'control'});
  const [moved] = update(ON, {type: 'move', delta: 1}, ctx);
  assert.equal(moved.standupCursor, 1);
  const [cleared, e2] = update(moved, {type: 'activate'}, ctxOf(moved));
  assert.equal(cleared.screen, 'standup', 'the screen stays');
  assert.equal(cleared.message, LANE_CLEARED);
  assert.equal(e2, null);
  const [last] = update(ON, {type: 'edge', to: 'last'}, ctx);
  assert.equal(last.standupCursor, 4);
});

test('a click on an item selects it, a second click opens it; a click on #N opens the PR', () => {
  const ctx = ctxOf(ON);
  // line 0: the top tabs; the screen starts on line 1: the group heading, Still going, then item 0 on line 3, its now line 4, item 1 on line 5
  const [sel] = update(ON, {type: 'click', line: 5, col: 7}, ctx);
  assert.equal(sel.standupCursor, 1);
  const [, open2] = update(ON, {type: 'click', line: 3, col: 7}, ctx);
  assert.deepEqual(open2, {type: 'saveScreen', screen: 'control'}, 'a click on the selected item opens its lane');
  const prLine = standupScreen(SUMMARY, 58, 0).lines.findIndex((l) => lineText(l).endsWith('#900'));
  const col = lineText(standupScreen(SUMMARY, 58, 0).lines[prLine] ?? []).indexOf('#900');
  const [, pr] = update(ON, {type: 'click', line: 1 + prLine, col: col + 1}, ctx);
  assert.deepEqual(pr, {type: 'openUrl', url: 'https://github.com/o/r/pull/900'});
  const [, viaKey] = update({...ON, standupCursor: 1}, {type: 'openPr'}, ctx);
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

test('the source reads view-standup.json beside view.json, on its own stamp', () => {
  const dir = join(root, 'lanes');
  mkdirSync(dir, {recursive: true});
  writeFileSync(join(dir, 'view.json'), JSON.stringify([]));
  const src = new FileSource([dir], {debounceMs: 5, pollMs: 50, watch: false});
  assert.equal(src.current().standup, undefined, 'no file: no summary (an older engine)');
  writeFileSync(join(dir, 'view-standup.json'), JSON.stringify(FILE));
  src.refresh();
  assert.equal(src.current().standup?.still_going.length, 3);
  assert.equal(src.current().standup?.days[0]?.day, '2026-12-09');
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
  groups: [{repo: 'development-skills', project: null, label: 'development-skills'},
    {repo: 'development-skills', project: 'herdr-graph-engineering', label: 'development-skills (herdr-graph-engineering)'},
    {repo: 'development-skills', project: 'ui-design', label: 'development-skills (ui-design)'}],
};
const OLD = {view_version: 1, since: '2026-12-08', today: '2026-12-09',
  still_going: [going('g4', 'Faster checkout', undefined, undefined, '2026-12-08', 'measuring', 31)],
  days: [{day: '2026-12-09', done: [done('d4', 'Fix the cart', undefined, undefined, '2026-12-09T11:00:00Z', 30)]}],
};
const GROUPED = mergeStandupSummaries([parseStandupSummary(JSON.stringify(MONO), '/w/development-skills'), parseStandupSummary(JSON.stringify(OLD), '/w/other-app')]) as StandupSummary;

test('groups: one per repository and project, by repository then project, the repository alone first; an older file under its folder name', () => {
  assert.deepEqual(standupGroups(GROUPED).map((g) => g.label),
    ['development-skills', 'development-skills (herdr-graph-engineering)', 'development-skills (ui-design)', 'other-app']);
  const hge = standupGroups(GROUPED)[1];
  assert.deepEqual(hge?.still_going.map((g) => g.key), ['g1']);
  assert.deepEqual(hge?.days.map((d) => [d.day, d.done.map((x) => x.key)]), [['2026-12-09', ['d1']], ['2026-12-08', ['d3']]]);
  assert.equal(GROUPED.still_going.find((g) => g.key === 'g3')?.project, null);
  assert.deepEqual(standupGroups(GROUPED)[0]?.days, [], 'a group with nothing finished has no day');
  assert.deepEqual(standupItems(GROUPED).map((i) => i.item.key), ['g3', 'g1', 'd1', 'd3', 'g2', 'd2', 'g4', 'd4'], 'the cursor follows the groups');
  const one = parseStandupSummary(JSON.stringify({...OLD, still_going: [], days: []}), '/w/other-app') as StandupSummary;
  assert.deepEqual(standupGroups(one), [], 'nothing: no group');
});

test('groups at 60 columns: each heading once, its items under it, a blank line between groups only', () => {
  const screen = standupScreen(GROUPED, 60, -1);
  const text = screen.lines.map(lineText);
  assert.deepEqual(text, [
    'development-skills',
    '  Still going  (started earlier, not finished)',
    row('   ◐ Plan the release', 'today'),
    '     writing the plan',
    '',
    'development-skills (herdr-graph-engineering)',
    '  Still going  (started earlier, not finished)',
    row('   ◐ Group the standup', 'today'),
    row('     grouping the tab', '#910'),
    '  Today · Wed Dec 9',
    row('   ✓ Archive older standups', '#907'),
    '  Yesterday · Tue Dec 8',
    row('   ✓ Standup summary tab', '#902'),
    '',
    'development-skills (ui-design)',
    '  Still going  (started earlier, not finished)',
    row('   ◐ Theme toggle', 'today'),
    row('     adding the toggle', '#911'),
    '  Today · Wed Dec 9',
    row('   ✓ Hub fallback server', '#905'),
    '',
    'other-app',
    '  Still going  (started earlier, not finished)',
    row('   ◐ Faster checkout', 'today'),
    row('     measuring', '#31'),
    '  Today · Wed Dec 9',
    row('   ✓ Fix the cart', '#30'),
  ]);
  assert.deepEqual(screen.itemLines, [2, 7, 10, 12, 16, 19, 23, 26], 'each item where the cursor finds it');
  assert.equal(screen.lines[0]?.[0]?.bold, true, 'a heading is bold');
  for (const l of text) assert.ok(l.length <= 60, `fits 60 columns: ${l}`);
  for (const w of [40, 30]) for (const l of standupScreen(GROUPED, w, -1).lines.map(lineText)) assert.ok(l.length <= w, `fits ${w}: ${l}`);
});

test('groups: moving up into a group shows its heading above the item, when it fits', () => {
  const snap: ViewSnapshot = {...FIXTURE, standup: GROUPED};
  // 12 rows: a window of 10 screen lines; the cursor at the last item, then up to the first item of other-app
  const at = (st: PanelState): PanelState => update(st, {type: 'edge', to: 'last'}, ctxOf(st, snap, 60, 12))[0];
  let st = at({...ON});
  assert.equal(st.standupCursor, 7);
  const up = (s: PanelState): PanelState => update(s, {type: 'move', delta: -1}, ctxOf(s, snap, 60, 12))[0];
  for (let k = 0; k < 6; k += 1) st = up(st);
  assert.equal(st.standupCursor, 1, 'Group the standup: the first item of herdr-graph-engineering');
  // item 1 is on screen line 7; its group heading on line 5, Still going on line 6
  assert.equal(st.standupScroll, 4, 'from the blank line after the item before it: the heading shows');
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
  assert.equal(lines[top.length + 1], 'example-app', 'the groups follow the blank line');
  assert.equal(standupScreen(SUMMARY, 40, -1).lines.map(lineText)[0], 'example-app', 'no summary: the groups start at once');
  const other = parseStandupSummary(JSON.stringify({...FILE, summary: 'Nothing finished.'}), '/x/other-repo') as StandupSummary;
  assert.equal(mergeStandupSummaries([s, other])?.summary, `example-app: ${text} other-repo: Nothing finished.`);
});
