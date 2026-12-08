// Writes text captures of the mock (<dir>/<name>.ansi and .txt) for the plan page.
// Run: FORCE_COLOR=3 npm run capture [-- --in-tree]; the folder rule is in capture-dir.ts.
import {mkdirSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {Effects} from '../src/source/effects.js';
import {mockEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import type {PanelState} from '../src/state/update.js';
import {App} from '../src/ui/App.js';
import {captureDir} from './capture-dir.js';

const wait = (): Promise<void> => new Promise((r) => setTimeout(r, 20));
const RATE = 'L/work/example-app#rate-limit';
const LONG_Q = `${'Retry the capture with the same idempotency key on every attempt, or fail the order at once? '.repeat(4)}Answer only if the gateway keeps keys for 24 h.`;

interface Shot {
  readonly name: string;
  readonly columns: number;
  readonly rows: number;
  readonly initial?: Partial<PanelState>;
  readonly keys?: readonly string[];
  readonly problems?: readonly string[];
  readonly longQuestion?: boolean;
}

const SHOTS: readonly Shot[] = [
  {name: 'list-narrow', columns: 62, rows: 44},
  {name: 'list-next-needs', columns: 62, rows: 30, keys: ['n']},
  {name: 'detail-graph', columns: 62, rows: 24, initial: {cursorId: RATE}, keys: ['\r']},
  {name: 'detail-activity', columns: 62, rows: 16, initial: {cursorId: RATE}, keys: ['\r', '\t', '\t']},
  {name: 'wide-preview', columns: 132, rows: 36, initial: {cursorId: RATE}},
  {name: 'answer-popup', columns: 72, rows: 24, keys: ['n', 'a', 'r', 'e', 't', 'r', 'y']},
  {name: 'help-popup', columns: 72, rows: 26, keys: ['?']},
  {name: 'filter', columns: 62, rows: 22, keys: ['/', 'r', 'e', 'v']},
  {name: 'confirm-popup', columns: 62, rows: 16, initial: {cursorId: 'L/work/example-app#old-a', allClosed: false}, keys: ['x']},
  {name: 'answer-sent', columns: 72, rows: 14, keys: ['n', 'a', 'r', 'e', 't', 'r', 'y', '\r']},
  {name: 'alert-missing-view', columns: 72, rows: 14, keys: ['r'], problems: ['view missing (last good view kept): /work/example-app/.git/herdr-graph/view.json']},
  {name: 'alert-filter-hides-needs', columns: 72, rows: 14, keys: ['/', 'r', 'a', 't', 'e', '\r', 'j', 'o']},
  {name: 'answer-long-scrolled', columns: 64, rows: 18, keys: ['n', 'a', '\x1b[6~'], longQuestion: true, problems: ['view missing (last good view kept): /work/example-app/.git/herdr-graph/view.json']},
  {name: 'alerts-popup', columns: 64, rows: 18, keys: ['r', '!'], problems: ['view missing (last good view kept): /work/example-app/.git/herdr-graph/view.json']},
  {name: 'action-message', columns: 62, rows: 14, initial: {cursorId: RATE}, keys: ['o']},
];

const effects: Effects = mockEffects;
const DIR = captureDir(process.argv.slice(2), process.env, process.cwd());
mkdirSync(DIR, {recursive: true});
for (const shot of SHOTS) {
  const app = render(<App source={new MockSource({...FIXTURE, problems: shot.problems ?? [], lanes: shot.longQuestion ? FIXTURE.lanes.map((l) => (l.lane === 'checkout-retry' ? {...l, question: LONG_Q} : l)) : FIXTURE.lanes})} effects={effects} size={{columns: shot.columns, rows: shot.rows}} initial={shot.initial} mouse={false} />);
  await wait();
  for (const k of shot.keys ?? []) { app.stdin.write(k); await wait(); }
  await wait();
  const frame = app.lastFrame() ?? '';
  writeFileSync(join(DIR, `${shot.name}.ansi`), frame);
  writeFileSync(join(DIR, `${shot.name}.txt`), frame.replace(/\x1b\[[0-9;]*m/g, ''));
  app.unmount();
}
console.log(`wrote ${SHOTS.length} captures to ${DIR}`);
