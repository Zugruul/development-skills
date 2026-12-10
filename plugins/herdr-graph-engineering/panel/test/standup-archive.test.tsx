// The standup archive on the standup screen: view-standup.json's archive counts (src/standup.sh), one
// line at the end of the screen, A or a click on that line, its command (lane.sh standup archive) and
// the popup that shows what it printed; A again closes it.
import assert from 'node:assert/strict';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {mergeStandupSummaries, parseStandupSummary} from '../src/model/standup-summary.js';
import {standupScreen} from '../src/model/standup-summary-cells.js';
import type {StandupSummary, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {realEffects} from '../src/source/effects.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {settle} from '../src/state/update.js';

const root = mkdtempSync(join(tmpdir(), 'panel-standup-archive-'));
after(() => rmSync(root, {recursive: true, force: true}));
const REPO = FIXTURE.lanes[0]?.root ?? '/repo';
const FILE = {
  view_version: 1, since: '2026-11-25', today: '2026-12-09', still_going: [],
  days: [{day: '2026-12-07', done: [{key: 'd', name: 'Second', name_from: 'pr', pr: {n: 3, url: 'https://github.com/o/r/pull/3'}, lanes: [], at: '2026-12-07T10:00:00Z'}]}],
  archive: {entries: 5, days: 1, through: '2026-11-25'},
};
const SUMMARY = parseStandupSummary(JSON.stringify(FILE), REPO) as StandupSummary;
const SNAP: ViewSnapshot = {...FIXTURE, standup: SUMMARY};
const ON: PanelState = {...INITIAL, screen: 'standup'};
function ctxOf(state: PanelState, snap: ViewSnapshot = SNAP, columns = 60, rows = 40) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
}

test('parse: the archive counts of view-standup.json; none without them; two repositories add up', () => {
  assert.deepEqual(SUMMARY.archive, {entries: 5, days: 1, through: '2026-11-25'});
  const none = parseStandupSummary(JSON.stringify({...FILE, archive: undefined}), REPO) as StandupSummary;
  assert.equal(none.archive, undefined);
  const other = parseStandupSummary(JSON.stringify({...FILE, archive: {entries: 2, days: 0, through: '2026-11-20'}}), '/other') as StandupSummary;
  assert.deepEqual(mergeStandupSummaries([SUMMARY, other])?.archive, {entries: 7, days: 1, through: '2026-11-25'});
});

test('the screen ends with one archive line; none while the archive is empty or missing', () => {
  const text = standupScreen(SUMMARY, 60, -1).lines.map(lineText);
  assert.deepEqual(text.slice(-2), ['', 'Archive: 5 updates, 1 day before Wed Nov 25 · A opens']);
  const empty = parseStandupSummary(JSON.stringify({...FILE, archive: {entries: 0, days: 0, through: null}}), REPO) as StandupSummary;
  assert.doesNotMatch(standupScreen(empty, 60, -1).lines.map(lineText).join('\n'), /Archive/);
  for (const l of standupScreen(SUMMARY, 30, -1).lines.map(lineText)) assert.ok(l.length <= 30, `fits 30: ${l}`);
});

test('A and a click on the archive line run lane.sh standup archive; on the control screen A says where it works', () => {
  assert.deepEqual(keyToIntent('A', {} as Key, 'list'), {type: 'standupArchive'});
  const ctx = ctxOf(ON);
  assert.deepEqual(update(ON, {type: 'standupArchive'}, ctx)[1], {type: 'standupArchive', roots: [REPO]});
  // line 0: the top tabs; the screen starts on line 1
  const at = standupScreen(SUMMARY, 58, -1).lines.findIndex((l) => lineText(l).startsWith('Archive:'));
  assert.deepEqual(update(ON, {type: 'click', line: 1 + at, col: 3}, ctx)[1], {type: 'standupArchive', roots: [REPO]});
  const [st, e] = update(INITIAL, {type: 'standupArchive'}, ctxOf(INITIAL));
  assert.equal(e, null);
  assert.match(st.message, /standup screen/);
});

test('the effect prints the archive in a popup; A again closes it', async () => {
  const scripts = join(root, 'scripts');
  mkdirSync(scripts, {recursive: true});
  writeFileSync(join(scripts, 'lane.sh'), `#!/usr/bin/env bash\nprintf '%s\\n' "$*" >"${join(root, 'calls')}"\nprintf 'Standup archive (before Wed Nov 25)\\n\\nThu Nov 5\\n ✓ Ship the old parser  #1\\n'\n`);
  chmodSync(join(scripts, 'lane.sh'), 0o755);
  const fx = realEffects({scriptsDir: scripts, sessionDir: root, env: {...process.env, XDG_STATE_HOME: join(root, 'st')}});
  const out = await fx.run({type: 'standupArchive', roots: [REPO]});
  assert.equal(readFileSync(join(root, 'calls'), 'utf8').trim(), `standup archive --repo ${REPO}`);
  assert.equal(out.ok, true);
  const shown = settle(ON, {type: 'standupArchive', roots: [REPO]}, out);
  assert.equal(shown.popup?.kind, 'note');
  assert.equal(shown.popup?.kind === 'note' ? shown.popup.title : undefined, 'archive');
  assert.match(shown.popup?.kind === 'note' ? shown.popup.text : '', /Ship the old parser/);
  const [closed] = update(shown, {type: 'standupArchive'}, ctxOf(shown));
  assert.equal(closed.popup, null);
});
