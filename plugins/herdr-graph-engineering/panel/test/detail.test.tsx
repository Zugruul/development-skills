// The detail view in a side panel: the lane list stays on screen, and a click
// on a tab name switches the tab within the plan's input-to-output target.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {Effects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {PTY_STATE} from './pty-state.js';
import {budget} from './budget.js';

const quiet: Effects = {run: async () => OK};
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
// the full bar, or (40 columns, five tabs) the active one in full and the others as 3 letters
const TABS = /1 graph●?\s+(2 report(·\d+)?|rep)\s+(3 act(·\d+)?|act)\s+(4 info|inf)/;

/** The frame of a side panel (40 x 30) after n, Enter: the detail of checkout-retry. */
async function detailFrame(columns = 40, rows = 30): Promise<string[]> {
  const app = render(<App initial={{needsOpen: true, cardOpen: true}} source={new MockSource(FIXTURE)} effects={quiet} size={{columns, rows}} mouse={false} />);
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
  const divider = lines.findIndex((l) => /^ ─+$/.test(l));
  assert.ok(divider > 0 && divider < tabs, 'a divider line parts the list from the detail');
  const above = lines.slice(0, divider);
  assert.ok(above.some((l) => /▾ checkout-retry/.test(l)) && above.some((l) => /reload-plugins/.test(l)),
    `the selected lane and the row above it are list rows above the detail:\n${lines.join('\n')}`);
  assert.ok(lines.slice(tabs).some((l) => /PULL REQUESTS/.test(l)), 'the detail body shows the graph tab, from its first line');
});

test('wide pane: the detail opens beside the list, which stays', async () => {
  const lines = await detailFrame(130, 30);
  assert.match(lines[0] ?? '', /▌control│epics│standup/, 'the top tabs are the first line');
  assert.match(lines[1] ?? '', /● \d+ needs/, 'the overview strip is under them (m hides it)');
  assert.match(lines[2] ?? '', /▌ NEEDS YOU/, 'the next move card is under the strip (m hides both)');
  assert.match(lines[8] ?? '', /NEEDS YOU.*checkout-retry.*Esc: back/, `list and detail share the first row under the card (its Reason takes 2 lines):\n${lines.join('\n')}`);
});

const hasScript = spawnSync('script', ['--version']).status === 0;
const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));

test('PTY: a click on a tab name shows that tab within 100 ms', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  // 70 columns: the whole tab bar (six tabs, 63 cells) fits, so each tab name stays where it is between clicks
  const lines = await detailFrame(70);
  const y = lines.findIndex((l) => TABS.test(l)) + 1;
  const tabLine = lines[y - 1] ?? '';
  const at = (name: string): number => tabLine.indexOf(name) + 1;
  const child = spawn('script', ['-qfc', `stty cols 70 rows 30; exec env TZ=UTC XDG_STATE_HOME=${PTY_STATE} node ${BUNDLE} --mock`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
  const chunks: [number, string][] = [];
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => chunks.push([performance.now(), d]));
  const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
  const quietFor = async (ms: number): Promise<void> => {
    while (!chunks.length) await sleep(10);
    while (performance.now() - (chunks.at(-1)?.[0] ?? 0) < ms) await sleep(10);
  };
  const waitFor = async (t0: number, needle: string, timeoutMs = 1000): Promise<number | null> => {
    const end = performance.now() + timeoutMs;
    while (performance.now() < end) {
      // a frame comes in chunks of about 1 KB: search the text since t0, and time the chunk that completes the needle
      let text = '';
      for (const [t, d] of chunks) {
        if (t < t0) continue;
        text += strip(d).replace(/\x1b\[[0-9;?]*[a-zA-Z]/g, '');
        if (text.includes(needle)) return t - t0;
      }
      await sleep(1);
    }
    return null;
  };
  try {
    assert.notEqual(await waitFor(0, 'need you', 10_000), null, 'the first frame');
    // keys only after the panel reads them: it asks for mouse reports once raw mode is on
    for (const end = performance.now() + 10_000; !chunks.some(([, d]) => d.includes('\x1b[?1006h')) && performance.now() < end;) await sleep(10);
    await quietFor(200);
    const moved = performance.now();
    child.stdin.write('n');
    while (!chunks.some(([t]) => t >= moved)) await sleep(5);
    await quietFor(150);
    const opened = performance.now();
    child.stdin.write('\r');
    assert.notEqual(await waitFor(opened, '2 report'), null, 'Enter opened the detail');
    await quietFor(150);
    const times: (number | null)[] = [];
    for (let i = 0; i < 6; i += 1) {
      const [name, needle] = i % 2 ? ['act·', '20:12 impl started'] : ['report', 'No report file'];
      await quietFor(80);
      const t0 = performance.now();
      child.stdin.write(`\x1b[<0;${at(name)};${y}M\x1b[<0;${at(name)};${y}m`);
      times.push(await waitFor(t0, needle));
    }
    assert.ok(times.every((t) => t !== null && t <= budget(100)), `click on a tab to its output, ms: ${JSON.stringify(times)}`);
  } finally {
    child.stdin.write('\x03');
    setTimeout(() => child.kill('SIGKILL'), 300).unref();
  }
});
