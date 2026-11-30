// Entry: node dist/panel.mjs [--big N] [--live] [--timings] [--no-mouse] [--width W --height H]
//        [--view-dir DIR]... [--poll-only] [--poll-ms N] [--dump-fixture FILE]
// Without --view-dir the mock reads the fixture. With it, FileSource reads
// DIR/view.json on change (the real panel gets the folders from lane_repos).

import {render} from 'ink';
import {bigFixture, FIXTURE} from './model/fixture.js';
import {mockEffects} from './source/effects.js';
import {writeFileSync} from 'node:fs';
import {FILE_SOURCE_DEFAULTS, FileSource} from './source/file-source.js';
import {MockSource, type ViewSource} from './source/view-source.js';
import {App} from './ui/App.js';

function flag(name: string): string | undefined {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}

const big = Number(flag('--big') ?? 0);
const dump = flag('--dump-fixture');
if (dump) {
  writeFileSync(dump, JSON.stringify((big > 0 ? bigFixture(big) : FIXTURE).lanes));
  process.exit(0);
}
const viewDirs = process.argv.flatMap((a, i) => (a === '--view-dir' && process.argv[i + 1] ? [process.argv[i + 1] as string] : []));
const source: ViewSource = viewDirs.length
  ? new FileSource(viewDirs, {
      ...FILE_SOURCE_DEFAULTS,
      watch: !process.argv.includes('--poll-only'),
      pollMs: Number(flag('--poll-ms') ?? FILE_SOURCE_DEFAULTS.pollMs),
    })
  : new MockSource(big > 0 ? bigFixture(big) : FIXTURE, process.argv.includes('--live') ? 3000 : 0);
const w = Number(flag('--width') ?? 0);
const h = Number(flag('--height') ?? 0);

process.stdout.write('\x1b]0;herdr-graph-panel\x07'); // the title toggle and restore look for
// --probe: print the time from process start to the first frame on stderr, then exit.
const probe = process.argv.includes('--probe');
let firstFrame = true;
const app = render(
  <App source={source} effects={mockEffects} size={w && h ? {columns: w, rows: h} : undefined}
    mouse={!process.argv.includes('--no-mouse')} showTimings={process.argv.includes('--timings')} />,
  {
    incrementalRendering: true,
    maxFps: 60,
    patchConsole: false,
    onRender: () => {
      if (!probe || !firstFrame) return;
      firstFrame = false;
      process.stderr.write(`first frame ${(process.uptime() * 1000).toFixed(0)} ms\n`);
      setImmediate(() => app.unmount());
    },
  },
);
await app.waitUntilExit();
