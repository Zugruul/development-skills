// The whole app in a fake terminal (ink-testing-library): frames, keys, timings.
import assert from 'node:assert/strict';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {bigFixture, FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {budget} from './budget.js';

const quiet: Effects = {run: async () => OK};
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');

function mount(snap: ViewSnapshot = FIXTURE, columns = 70, rows = 30) {
  return render(<App initial={{needsOpen: true, cardOpen: true}} source={new MockSource(snap)} effects={quiet} size={{columns, rows}} mouse={false} />);
}

test('the first frame starts with NEEDS YOU and the orchestrator need', () => {
  const app = mount();
  const frame = strip(app.lastFrame());
  assert.match(frame.split('\n')[0] ?? '', /▌control│epics│standup/, 'the top tabs on top');
  assert.match(frame.split('\n')[1] ?? '', /●2 need/, 'the overview strip under them (m hides it)');
  assert.match(frame.split('\n')[2] ?? '', /▌ NEEDS YOU  ● Reload the plugins/, 'the next move card under the strip: the first move');
  assert.match(frame.split('\n')[8] ?? '', /NEEDS YOU \(3\) ▾/, 'the list under the card (a Reason of 2 lines and the also: line: two or more items need you)');
  assert.match(frame, /▶ \/reload-plugins/);
  app.unmount();
});

test('mounted: n a "retry" Enter sends the answer effect and shows its result', async () => {
  const seen: string[] = [];
  const effects: Effects = {run: async (e) => ({ok: true, message: e.type === 'sendAnswer' ? `sent "${e.text}"` : 'other'})};
  const app = render(<App initial={{needsOpen: true, cardOpen: true}} source={new MockSource(FIXTURE)} effects={effects} size={{columns: 70, rows: 30}} mouse={false}
    onEffect={(e) => seen.push(e.type)} />);
  for (const k of ['n', 'a', 'r', 'e', 't', 'r', 'y', '\r']) { app.stdin.write(k); await tick(); }
  await tick();
  assert.deepEqual(seen, ['sendAnswer'], 'Enter in the answer popup started exactly one effect');
  assert.match(strip(app.lastFrame()), /sent "retry"/, 'the footer shows the effect result');
  app.unmount();
});

test('mounted: x on a closed lane, then Enter, confirms and clears it', async () => {
  const seen: string[] = [];
  const app = render(<App source={new MockSource(FIXTURE)} effects={quiet} size={{columns: 70, rows: 30}} mouse={false}
    initial={{needsOpen: true, cardOpen: true, cursorId: 'L/work/example-app#old-a'}} onEffect={(e) => seen.push(e.type === 'closeLane' ? `close ${e.lane.lane}` : e.type)} />);
  app.stdin.write('x');
  await tick();
  assert.match(strip(app.lastFrame()), /Clear old-a\?/, 'the confirm popup is open');
  app.stdin.write('\r');
  await tick();
  assert.deepEqual(seen, ['close old-a']);
  assert.doesNotMatch(strip(app.lastFrame()), /Clear old-a\?/, 'the popup closed');
  app.unmount();
});

test('mounted: a burst "nnn" in one write moves three times', async () => {
  const app = render(<App initial={{needsOpen: true, cardOpen: true}} source={new MockSource(FIXTURE)} effects={quiet} size={{columns: 130, rows: 30}} mouse={false} />);
  app.stdin.write('nnn');
  await tick();
  // n wraps over the two lanes that need you: 1st, 2nd, then the 1st again
  assert.match(strip(app.lastFrame()), /checkout-retry\s+needs · pair/);
  app.stdin.write('nn');
  await tick();
  assert.match(strip(app.lastFrame()), /checkout-retry\s+needs · pair/, 'two more: back to the same lane');
  app.stdin.write('n');
  await tick();
  assert.match(strip(app.lastFrame()), /flaky-login-test\s+needs · solo/);
  app.unmount();
});

test('a wide pane shows the selected lane beside the list', async () => {
  const app = mount(FIXTURE, 130, 30);
  app.stdin.write('n');
  await tick();
  assert.match(strip(app.lastFrame()), /checkout-retry\s+needs · pair/);
  app.unmount();
});

test('n, Enter, Tab: the detail view of the lane, on the report tab', async () => {
  const app = mount();
  app.stdin.write('n');
  await tick();
  app.stdin.write('\r');
  await tick();
  app.stdin.write('\t');
  await tick();
  const frame = strip(app.lastFrame());
  assert.match(frame, /No report file/);
  app.unmount();
});

// Layout-level budgets (fake terminal, not terminal output) on a big view (8 copies: 136 lanes),
// input to the frame string. bench/pty-bench.mjs measures input to real terminal output.
const BUDGET_MS = {first: 250, move: 16, page: 16, detail: 30, back: 30, filter: 30};

test(`layout-level time per action stays within budget on 136 lanes ${JSON.stringify(BUDGET_MS)}`, async () => {
  const t = (): number => performance.now();
  let s = t();
  const app = mount(bigFixture(8), 80, 50);
  const first = t() - s;
  const timeIt = async (input: string, n = 20): Promise<number> => {
    const start = t();
    for (let i = 0; i < n; i += 1) { app.stdin.write(input); await new Promise((r) => setImmediate(r)); }
    return (t() - start) / n;
  };
  const move = await timeIt('j');
  const page = await timeIt('\x1b[6~', 5);
  const detail = await timeIt('\r', 1);
  const back = await timeIt('\x1b', 1);
  s = t();
  app.stdin.write('/'); app.stdin.write('r'); app.stdin.write('a');
  await new Promise((r) => setImmediate(r));
  const filter = (t() - s) / 3;
  const got = {first, move, page, detail, back, filter};
  console.log('timings ms', Object.fromEntries(Object.entries(got).map(([k, v]) => [k, Number(v.toFixed(2))])));
  for (const [k, v] of Object.entries(got)) {
    assert.ok(v <= budget(BUDGET_MS[k as keyof typeof BUDGET_MS]), `${k} took ${v.toFixed(1)} ms, budget ${budget(BUDGET_MS[k as keyof typeof BUDGET_MS])} ms`);
  }
  app.unmount();
});
