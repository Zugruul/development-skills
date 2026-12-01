// The detail view in a side panel: the lane list stays on screen, and a click
// on a tab name switches the tab within the plan's input-to-output target.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {Effects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

const quiet: Effects = {run: async () => 'ok'};
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const TABS = /graph\s+goals\s+activity\s+info/;

/** The frame of a side panel (40 x 30) after n, Enter: the detail of checkout-retry. */
async function detailFrame(columns = 40, rows = 30): Promise<string[]> {
  const app = render(<App source={new MockSource(FIXTURE)} effects={quiet} size={{columns, rows}} mouse={false} />);
  app.stdin.write('n');
  await tick();
  app.stdin.write('\r');
  await tick();
  const lines = strip(app.lastFrame()).split('\n');
  app.unmount();
  return lines;
}

test('side panel: the lane list stays on top with the detail open', async () => {
  const lines = await detailFrame();
  const tabs = lines.findIndex((l) => TABS.test(l));
  assert.ok(tabs > 0, `the detail has a tab bar:\n${lines.join('\n')}`);
  assert.match(lines[0] ?? '', /NEEDS YOU/, 'the list starts at the top of the pane');
  const above = lines.slice(0, tabs);
  assert.ok(above.some((l) => /checkout-retry/.test(l)) && above.some((l) => /flaky-login-test/.test(l)),
    `the selected lane and its neighbour are list rows above the detail:\n${lines.join('\n')}`);
  assert.ok(lines.slice(tabs).some((l) => /Retry with the same idempotency key/.test(l)), 'the detail body shows the graph tab');
});

test('wide pane: the detail opens beside the list, which stays', async () => {
  const lines = await detailFrame(130, 30);
  assert.match(lines[0] ?? '', /NEEDS YOU.*checkout-retry.*Esc: back/, `list and detail share the first row:\n${lines.join('\n')}`);
});

const hasScript = spawnSync('script', ['--version']).status === 0;
const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));

test('PTY: a click on a tab name shows that tab within 100 ms', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const lines = await detailFrame();
  const y = lines.findIndex((l) => TABS.test(l)) + 1;
  const tabLine = lines[y - 1] ?? '';
  const at = (name: string): number => tabLine.indexOf(name) + 1;
  const child = spawn('script', ['-qfc', `stty cols 40 rows 30; exec node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  const chunks: [number, string][] = [];
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => chunks.push([performance.now(), d]));
  const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
  const quietFor = async (ms: number): Promise<void> => {
    while (!chunks.length) await sleep(10);
    while (performance.now() - (chunks.at(-1)?.[0] ?? 0) < ms) await sleep(10);
  };
  const waitFor = async (t0: number, needle: string): Promise<number | null> => {
    while (performance.now() < t0 + 1000) {
      const hit = chunks.find(([t, d]) => t >= t0 && strip(d).replace(/\x1b\[[0-9;?]*[a-zA-Z]/g, '').includes(needle));
      if (hit) return hit[0] - t0;
      await sleep(1);
    }
    return null;
  };
  try {
    await quietFor(400);
    child.stdin.write('n');
    await quietFor(150);
    child.stdin.write('\r');
    await quietFor(150);
    const times: (number | null)[] = [];
    for (let i = 0; i < 6; i += 1) {
      const [name, needle] = i % 2 ? ['activity', 'retry or fail on 409'] : ['goals', 'Captures survive'];
      await quietFor(80);
      const t0 = performance.now();
      child.stdin.write(`\x1b[<0;${at(name)};${y}M\x1b[<0;${at(name)};${y}m`);
      times.push(await waitFor(t0, needle));
    }
    assert.ok(times.every((t) => t !== null && t <= 100), `click on a tab to its output, ms: ${JSON.stringify(times)}`);
  } finally {
    child.stdin.write('\x03');
    setTimeout(() => child.kill('SIGKILL'), 300).unref();
  }
});
