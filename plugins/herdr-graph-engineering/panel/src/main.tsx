// Entry: node dist/panel.mjs [--mock] [--big N] [--live] [--timings] [--no-mouse] [--width W --height H]
//        [--view-dir DIR]... [--poll-only] [--poll-ms N] [--dump-fixture FILE] [--probe] [--exit-after MS]
// Real data by default (LiveSource): the lane folders from scripts/panel-sources.sh,
// or the given --view-dir folders; the session needs; the GitHub stale line.
// --mock (or --big, --live) shows the fixture instead.

import {render} from 'ink';
import {writeFileSync} from 'node:fs';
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
import {readGraphView, readMapLayout, uiStatePath} from './source/ui-state.js';
import {startRenderLog} from './ui/render-log.js';

function flag(name: string): string | undefined {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}
const has = (name: string): boolean => process.argv.includes(name);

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

const big = Number(flag('--big') ?? 0);
const mock = has('--mock') || big > 0 || has('--live');
const dump = flag('--dump-fixture');
if (dump) {
  writeFileSync(dump, JSON.stringify((big > 0 ? bigFixture(big) : FIXTURE).lanes));
  process.exit(0);
}
const viewDirs = process.argv.flatMap((a, i) => (a === '--view-dir' && process.argv[i + 1] ? [process.argv[i + 1] as string] : []));
const state = join(process.env['XDG_STATE_HOME'] || join(homedir(), '.local', 'state'), 'herdr-graph');
const sourcesScript = fileURLToPath(new URL('../../scripts/panel-sources.sh', import.meta.url));
const source: ViewSource = mock
  ? new MockSource(big > 0 ? bigFixture(big) : FIXTURE, has('--live') ? 3000 : 0)
  : new LiveSource({
      ...(viewDirs.length ? {laneDirs: viewDirs} : {}),
      discover: async () => (await run('bash', [sourcesScript])).split('\n').filter((l) => l !== ''),
      registryPath: join(state, 'repos'),
      sessionDir: join(state, 'sessions'),
      ghStatusPath: join(state, 'gh', 'status.json'),
      sessionToJson: (text) => yamlToJson(text),
      pollMs: Number(flag('--poll-ms') ?? FILE_SOURCE_DEFAULTS.pollMs),
      debounceMs: FILE_SOURCE_DEFAULTS.debounceMs,
      watch: !has('--poll-only'),
      clockMs: 30_000,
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
  <App source={source} effects={effects} size={w && h ? {columns: w, rows: h} : undefined} initial={{graphView: saved, savedView: saved, mapLayout: savedLayout}} eventsPath={mock ? null : join(state, 'events.jsonl')}
    mouse={!process.argv.includes('--no-mouse')} showTimings={process.argv.includes('--timings')} />,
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
