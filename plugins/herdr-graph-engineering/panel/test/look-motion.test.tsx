// The Look's motion spinner (chart-styles plan, section 4): one timer, only while the style is spinner and
// the selected lane runs a node on the screen; off draws no frame of its own. The bench measured 4 frames
// a second over the budget, so the plan's fallbacks hold: 2 frames a second, the selected lane only.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import {laneKey} from '../src/model/derive.js';
import {ID_SEP} from '../src/model/row-model.js';
import {setDrawLook} from '../src/model/look-cells.js';
import {TODAY} from '../src/model/look.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const SPIN = /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/;

const rowOf = (name: string): string => `L${laneKey(FIXTURE.lanes.find((l) => l.lane === name) ?? FIXTURE.lanes[0]!)}`;

async function framesOver(snap: ViewSnapshot, motion: 'off' | 'spinner', ms: number, selected = 'rate-limit', cursorId = rowOf(selected)): Promise<{added: number; last: string}> {
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 120, rows: 40}} mouse={false} initial={{look: {...TODAY, motion}, cursorId}} />);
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

test('look motion: spinner with the selected lane running draws 2 frames a second, never more', async () => {
  const r = await framesOver(FIXTURE, 'spinner', 1500);
  assert.match(r.last, SPIN, 'a spinner cell on screen');
  assert.ok(r.added >= 2, `frames in 1.5 s: ${r.added}`);
  assert.ok(r.added <= 4, `at most 2 a second (one more for timing): ${r.added}`);
});

test('look motion: the cursor on a child row of the running lane (its goal) still turns the spinner on its lane row', async () => {
  const one: ViewSnapshot = {...FIXTURE, needs: [], lanes: FIXTURE.lanes.filter((l) => l.lane === 'rate-limit')};
  const r = await framesOver(one, 'spinner', 1100, 'rate-limit', `${rowOf('rate-limit')}${ID_SEP}goal`);
  assert.match(r.last.split('\n').find((l) => /[▾▸] rate-limit/.test(l)) ?? '', SPIN, 'the lane row has the spinner');
  assert.ok(r.added >= 1, `frames: ${r.added}`);
});

test('look motion: a running lane that is not selected draws no spinner and starts no timer', async () => {
  const r = await framesOver(FIXTURE, 'spinner', 700, 'dark-mode-tokens');
  assert.equal(r.added, 0);
  assert.doesNotMatch(r.last, SPIN);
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
