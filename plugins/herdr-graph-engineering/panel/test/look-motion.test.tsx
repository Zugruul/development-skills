// The Look's motion spinner (chart-styles plan, section 4): one timer, 4 frames a second, only while the
// style is spinner and a running node or its lane row is on the screen; off draws no frame of its own.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import {setDrawLook} from '../src/model/look-cells.js';
import {TODAY} from '../src/model/look.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const SPIN = /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/;

async function framesOver(snap: ViewSnapshot, motion: 'off' | 'spinner', ms: number): Promise<{added: number; last: string}> {
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 120, rows: 40}} mouse={false} initial={{look: {...TODAY, motion}}} />);
  try {
    await sleep(100);
    const before = app.frames.length;
    await sleep(ms);
    return {added: app.frames.length - before, last: app.lastFrame() ?? ''};
  } finally {
    app.unmount();
    setDrawLook(TODAY, 3, 0);
  }
}

test('look motion: spinner with a running lane on the screen draws about 4 frames a second, never more', async () => {
  const r = await framesOver(FIXTURE, 'spinner', 1000);
  assert.match(r.last, SPIN, 'a spinner cell on screen');
  assert.ok(r.added >= 2, `frames in 1 s: ${r.added}`);
  assert.ok(r.added <= 5, `at most 4 a second (one more for timing): ${r.added}`);
});

test('look motion: off draws no frame of its own', async () => {
  const r = await framesOver(FIXTURE, 'off', 700);
  assert.equal(r.added, 0);
  assert.doesNotMatch(r.last, SPIN);
});

test('look motion: spinner with nothing running on the screen starts no timer', async () => {
  const idle: ViewSnapshot = {...FIXTURE, lanes: FIXTURE.lanes.filter((l) => !l.nodes.some((n) => n.status === 'running' || n.status === 'starting'))};
  const r = await framesOver(idle, 'spinner', 700);
  assert.equal(r.added, 0);
});
