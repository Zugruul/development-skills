// Entry: node dist/panel.mjs [--mock] [--big N] [--live] [--timings] [--no-mouse] [--width W --height H]
//        [--view-dir DIR]... [--poll-only] [--poll-ms N] [--dump-fixture FILE] [--probe] [--exit-after MS]
//        node dist/panel.mjs --data [--poll-only] [--no-mouse] [--width W --height H] [--exit-after MS]: the data pane
//        (ui/DataApp.tsx), from DATA_REPO (git common dir), DATA_LANE and DATA_SOURCE (its graph panel);
//        with --mock-streams it draws every chart kind from a fixture (source/mock-streams.ts), no repository
// Real data by default (LiveSource): the lane folders from scripts/panel-sources.sh,
// or the given --view-dir folders; the session needs; the GitHub stale line.
// --mock (or --big, --live) shows the fixture instead.

import './platform/install-node.js'; // first: the model and state code run on the Node platform
import {render} from 'ink';
import {readFileSync, writeFileSync} from 'node:fs';
import {homedir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {bigFixture, FIXTURE} from './model/fixture.js';
import {mockEffects, realEffects} from './source/effects.js';
import {runGroup} from './source/proc.js';
import {FILE_SOURCE_DEFAULTS} from './source/file-source.js';
import {LiveSource} from './source/live-source.js';
import {MockSource, type ViewSource} from './source/view-source.js';
import {yamlToJson} from './source/yq.js';
import {App} from './ui/App.js';
import {NO_BOARD_UI} from './model/ingest-board.js';
import {readBoardOwners, readEpicsConfig, readEpicsFolds, readGraphView, readLook, readMapLayout, readNeedsOpen, readScreen, readServersOpen, readStandupFolds, uiStatePath} from './source/ui-state.js';
import {startRenderLog} from './ui/render-log.js';
import {LaneStreams} from './source/lane-streams.js';
import {SelectionWriter, selectDir, selectionKey} from './source/select-source.js';
import {crashLogPath, installCrashLog} from './source/crash-log.js';
import {opTimeRecorder} from './source/optime.js';
import {JumpReader, jumpPath} from './source/jump.js';

function flag(name: string): string | undefined {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}
const has = (name: string): boolean => process.argv.includes(name);

// the crash log (source/crash-log.ts): every uncaught error, with its stack, the copy version and mode
function copyVersion(): string {
  try {
    return String(JSON.parse(readFileSync(new URL('../../.claude-plugin/plugin.json', import.meta.url), 'utf8')).version ?? '');
  } catch {
    return '';
  }
}
installCrashLog({path: crashLogPath(), version: copyVersion(), mode: has('--data') ? 'data' : has('--mock') || has('--big') || has('--live') ? 'mock' : 'panel'});

/**
 * Runs a command without a shell, in a process group of its own (F16: past 30 s, or past 16 MiB of
 * output, the whole group stops); resolves with its stdout, rejects with the first line of stderr.
 */
async function run(cmd: string, args: readonly string[]): Promise<string> {
  const r = await runGroup(cmd, args, {timeoutMs: 30_000, maxBuffer: 16 * 1024 * 1024});
  if (r.code === 0 && !r.timedOut && !r.overflow) return r.out;
  const why = r.timedOut ? `${cmd}: timed out after 30 s` : r.overflow ? `${cmd}: more output than 16 MiB` : `${cmd}: exit ${r.code}`;
  throw new Error(r.err.trim().split('\n')[0] || why);
}

if (has('--data')) {
  await runData();
  process.exit(0);
}

/** The data pane: its own process, its own terminal title (never the graph panel's), no tick, no gh. */
async function runData(): Promise<void> {
  const {DataApp} = await import('./ui/DataApp.js');
  const {RepoStreams} = await import('./source/repo-streams.js');
  const {SelectSource, selectDir, dataCloseMode} = await import('./source/select-source.js');
  const {realpathSync} = await import('node:fs');
  const {writeReveal} = await import('./source/data-reveal.js');
  // the reveal file of a revealed protected stream (the data rules): written before the screen shows
  // it, removed when the reveal ends and when the pane exits; a failed write keeps the stream locked
  const stateDir = process.env['XDG_STATE_HOME'] || join(homedir(), '.local', 'state');
  const reveal = (r: {lane: string; stream: string; until: number} | null): void => { writeReveal(stateDir, process.pid, r); };
  const unreveal = (): void => { try { writeReveal(stateDir, process.pid, null); } catch { /* nothing to remove */ } };
  process.on('exit', unreveal);
  const watch = !has('--poll-only');
  const mockStreams = has('--mock-streams');
  const {MockStreams} = await import('./source/mock-streams.js');
  const feeds = new Map<string, InstanceType<typeof RepoStreams> | InstanceType<typeof MockStreams>>();
  const feedFor = (repo: string): InstanceType<typeof RepoStreams> | InstanceType<typeof MockStreams> => {
    let f = feeds.get(repo);
    if (!f) { f = mockStreams ? new MockStreams() : new RepoStreams(repo, {watch, pollMs: 1000}); feeds.set(repo, f); }
    return f;
  };
  let repo = process.env['DATA_REPO'] ?? '';
  try { if (repo) repo = realpathSync(repo); } catch { /* shown as no data */ }
  // its graph panel's selection file: the pane file (DATA_SOURCE), else the tab file (DATA_TAB)
  const source = process.env['DATA_SOURCE'] ?? '';
  const keys = [source, process.env['DATA_TAB'] ? `tab-${process.env['DATA_TAB']}` : ''].filter(Boolean);
  const select = keys.length && !mockStreams ? new SelectSource(selectDir(), keys, {watch, pollMs: 1000}) : null;
  // the Look the graph panel saves (its Look popup): read at start and on each change of panel-ui.json
  const {LookSource} = await import('./source/look-source.js');
  const look = new LookSource(uiStatePath(), {watch, pollMs: 1000});
  const scripts = fileURLToPath(new URL('../../scripts/', import.meta.url));
  const close = (): void => {
    // a popup ends itself (Herdr closes it with its process); a split asks the toggle, which closes
    // it, keeps the record right and gives the widths back
    if (mockStreams || dataCloseMode(process.env) === 'exit') { app.unmount(); setTimeout(() => process.exit(0), 300).unref(); return; }
    void runGroup('bash', [join(scripts, 'panel-action.sh'), 'data-toggle', ...(source ? ['--source', source] : [])], {timeoutMs: 30_000, maxBuffer: 1024 * 1024});
  };
  const w = Number(flag('--width') ?? 0);
  const h = Number(flag('--height') ?? 0);
  process.stdout.write('\x1b]0;herdr-graph-data\x07'); // never the graph panel's title (toggle and restore look for that one)
  // one for the life of the pane: it holds the limit on opened links (source/open-guard.ts)
  const dataEffects = mockStreams ? mockEffects : realEffects({scriptsDir: scripts, sessionDir: join(stateDir, 'herdr-graph', 'sessions')});
  const app = render(
    <DataApp repo={repo} feedFor={feedFor} select={select} initialLane={mockStreams ? 'mock-monitor' : process.env['DATA_LANE'] || null}
      size={w && h ? {columns: w, rows: h} : undefined} onClose={close} mouse={!has('--no-mouse')} onReveal={mockStreams ? undefined : reveal} look={look}
      onOpen={(url) => dataEffects.run({type: 'openUrl', url}).then((o) => o.message)} />,
    {incrementalRendering: false, maxFps: 30, patchConsole: false},
  );
  const exitAfter = Number(flag('--exit-after') ?? 0);
  if (exitAfter > 0) setTimeout(() => app.unmount(), exitAfter);
  await app.waitUntilExit();
}

const big = Number(flag('--big') ?? 0);
const mock = has('--mock') || big > 0 || has('--live');
const dump = flag('--dump-fixture');
if (dump) {
  writeFileSync(dump, JSON.stringify((big > 0 ? bigFixture(big) : FIXTURE).lanes));
  process.exit(0);
}
const viewDirs = process.argv.flatMap((a, i) => (a === '--view-dir' && process.argv[i + 1] ? [process.argv[i + 1] as string] : []));
const state = join(process.env['XDG_STATE_HOME'] || join(homedir(), '.local', 'state'), 'herdr-graph');
const refreshTime = mock ? undefined : opTimeRecorder('panel-refresh');
const sourcesScript = fileURLToPath(new URL('../../scripts/panel-sources.sh', import.meta.url));
const source: ViewSource = mock
  ? new MockSource(big > 0 ? bigFixture(big) : FIXTURE, has('--live') ? 3000 : 0)
  : new LiveSource({
      ...(viewDirs.length ? {laneDirs: viewDirs} : {}),
      discover: async () => (await run('bash', [sourcesScript])).split('\n').filter((l) => l !== ''),
      registryPath: join(state, 'repos'),
      sessionDir: join(state, 'sessions'),
      ghStatusPath: join(state, 'gh', 'status.json'),
      uiStatePath: uiStatePath(),
      serversPath: join(state, 'servers.json'),
      serversStatePath: join(state, 'servers-state.json'),
      terminalsPath: join(state, 'terminals.json'),
      sessionToJson: (text) => yamlToJson(text),
      pollMs: Number(flag('--poll-ms') ?? FILE_SOURCE_DEFAULTS.pollMs),
      debounceMs: FILE_SOURCE_DEFAULTS.debounceMs,
      watch: !has('--poll-only'),
      clockMs: 30_000,
      epics: {script: fileURLToPath(new URL('../../scripts/epic.sh', import.meta.url)), epicsFile: join(state, 'epics', 'epics.json')},
      // one line per refresh of the view in the operation time log (source/optime.ts)
      ...(refreshTime ? {onRefresh: refreshTime} : {}),
    });
// --mock only reports the commands; the real panel runs them (scripts/, as the bash panel does)
const effects = mock
  ? mockEffects
  : realEffects({scriptsDir: fileURLToPath(new URL('../../scripts/', import.meta.url)), sessionDir: join(state, 'sessions')});
// D7: the graph tab's view comes back from the last run (map when the file is missing or broken)
const saved = readGraphView(uiStatePath());
const savedLayout = readMapLayout(uiStatePath());
const w = Number(flag('--width') ?? 0);
const h = Number(flag('--height') ?? 0);

process.stdout.write('\x1b]0;herdr-graph-panel\x07'); // the title toggle and restore look for
// --probe: print the time from process start to the first frame on stderr, then exit.
const probe = process.argv.includes('--probe');
let firstFrame = true;
const renderLogFile = process.env['HERDR_GRAPH_PANEL_RENDER_LOG'];
const logRender = renderLogFile ? startRenderLog(renderLogFile, process.stdout) : null;
const app = render(
  <App source={source} effects={effects} jump={mock ? null : new JumpReader(jumpPath(), process.env['HERDR_TAB_ID'] ?? '')} size={w && h ? {columns: w, rows: h} : undefined} initial={{graphView: saved, savedView: saved, mapLayout: savedLayout, screen: readScreen(uiStatePath()), standupCollapsed: readStandupFolds(uiStatePath()), epicsFolds: readEpicsFolds(uiStatePath()), epicsConfig: readEpicsConfig(uiStatePath()), look: readLook(uiStatePath()), needsOpen: readNeedsOpen(uiStatePath()), serversOpen: readServersOpen(uiStatePath()), board: {...NO_BOARD_UI, owners: readBoardOwners(uiStatePath())}}} eventsPath={mock ? null : join(state, 'events.jsonl')}
    mouse={!process.argv.includes('--no-mouse')} showTimings={process.argv.includes('--timings')}
    streams={mock ? null : new LaneStreams({watch: !has('--poll-only'), pollMs: 1000})}
    selection={mock ? null : new SelectionWriter(selectDir(), selectionKey(process.env))} />,
  {
    // Not Ink 6.8's incremental mode: with a frame shorter than the pane it moves up one
    // line less than it drew, so each render left the frame's top line behind as a ghost.
    incrementalRendering: false,
    maxFps: 60,
    patchConsole: false,
    onRender: () => {
      logRender?.();
      if (!probe || !firstFrame) return;
      firstFrame = false;
      process.stderr.write(`first frame ${(process.uptime() * 1000).toFixed(0)} ms\n`);
      setImmediate(() => app.unmount());
    },
  },
);
// --exit-after MS: end after MS (the idle spawn test)
const exitAfter = Number(flag('--exit-after') ?? 0);
if (exitAfter > 0) setTimeout(() => app.unmount(), exitAfter);
await app.waitUntilExit();
process.exit(0);
