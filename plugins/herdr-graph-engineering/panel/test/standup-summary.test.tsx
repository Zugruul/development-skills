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
import {dayLabel, LANE_CLEARED, mergeStandupSummaries, NEEDS_NEWER_ENGINE, parseStandupSummary, standupItems} from '../src/model/standup-summary.js';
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

test('layout A at 60 columns: Still going with its age and now line, then the days newest first, the legend and buttons', () => {
  const text = standupScreen(SUMMARY, 60, -1).lines.map(lineText);
  assert.deepEqual(text.slice(0, 7), [
    'Still going  (started earlier, not finished)',
    ' ◐ Standup summary tab in the panel                    today',
    '   planning the layout; you pick it on the hub',
    ' ◐ Opencode profiles with environment credentials or… 2 days',
    '   in review: waiting on CI or human review             #900',
    ' ■ Data rules phase 7                                 3 days',
    '   blocked: waits for your choice on the vendor list',
  ]);
  assert.deepEqual(text.slice(7), ['', 'Today · Wed Dec 9', ' ✓ Standup timeline, the standup tab and the standup s… #899',
    '', 'Yesterday · Tue Dec 8', ' ✓ No test process or event outlives or escapes its te… #894']);
  for (const l of text) assert.ok(l.length <= 60, `fits 60 columns: ${l}`);
  assert.equal(lineText(standupFooterLine(60)), '✓ done  ◐ ongoing  ■ blocked   [? keys] [c copy for Slack]');
});

test('layout A at 40 and 30 columns: names cut with …, under 40 the age and the PR go first', () => {
  const at40 = standupScreen(SUMMARY, 40, -1).lines.map(lineText);
  for (const l of at40) assert.ok(l.length <= 40, `fits 40: ${l}`);
  assert.match(at40[4] ?? '', /#900$/);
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
  assert.match(lines[1] ?? '', /Still going/);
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
  // line 0: the top tabs; the screen starts on line 1: the header, then item 0 on line 2, its now line 3, item 1 on line 4
  const [sel] = update(ON, {type: 'click', line: 4, col: 5}, ctx);
  assert.equal(sel.standupCursor, 1);
  const [, open2] = update(ON, {type: 'click', line: 2, col: 5}, ctx);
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
