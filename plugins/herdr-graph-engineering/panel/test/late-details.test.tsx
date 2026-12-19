// A click on another task while details are open: its selection is drawn first, its details in the next
// frame, and a newer click takes the place of details that are not drawn yet. Counts and frames, no time.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {test} from 'node:test';
import {render as inkRender} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {graphLines} from '../src/model/detail-lines.js';
import type {Lane} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import type {PanelState} from '../src/state/update.js';
import {App} from '../src/ui/App.js';
import {SNAP} from './epics-fixture.js';
import {OK} from './ok.js';

const wait = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
/** Waits for `ok`, at most 5 s: a loaded computer is slow, and no test here is about time. */
async function until(ok: () => boolean): Promise<void> {
  for (let i = 0; i < 500 && !ok(); i++) await wait(10);
}
const plain = (s: string): string => s.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
const NAMES = ['paint-fence', 'fill-beds', 'post-holes'] as const;
const laneOf = (name: string): Lane => SNAP.lanes.find((l) => l.lane === name) as Lane;
const BACK = {tab: 'graph', detailScroll: 0, station: 0, fileCursor: 0, graphNode: null, zoom: false} as const;
const open = (name: string): Partial<PanelState> => ({screen: 'epics', tab: 'graph', inPlace: {key: laneKey(laneOf(name)), back: BACK}});

/** The panel on the epics screen with the details of one task open; `frames` are the frames drawn. */
async function mounted(f: (p: {frames: string[]; click: (name: string) => void; shown: (frame: string) => string | undefined}) => Promise<void>): Promise<void> {
  const frames: string[] = [];
  const out = Object.assign(new EventEmitter(), {columns: 180, rows: 45, isTTY: true, write: (s: string) => { const t = plain(s); if (t.trim()) frames.push(t); return true; }});
  const pending: string[] = [];
  const stdin = Object.assign(new EventEmitter(), {isTTY: true, setEncoding() {}, setRawMode() {}, ref() {}, unref() {}, read: () => pending.shift() ?? null});
  const app = inkRender(<App source={new MockSource(SNAP)} effects={{run: async () => OK}} initial={open(NAMES[0])} />,
    {stdout: out as unknown as NodeJS.WriteStream, stdin: stdin as unknown as NodeJS.ReadStream, debug: true, patchConsole: false, exitOnCtrlC: false});
  const shown = (frame: string): string | undefined => NAMES.find((n) => new RegExp(`│ *${n}  \\S+ · .*Esc: back`).test(frame));
  const click = (name: string): void => {
    const lines = (frames.at(-1) ?? '').split('\n');
    const row = lines.findIndex((l) => new RegExp(`^ *\\S ${name} `).test(l.slice(0, 60))) + 1;
    assert.ok(row > 0, `${name} is in the list:\n${lines.join('\n')}`);
    pending.push(`\x1b[<0;14;${row}M\x1b[<0;14;${row}m`);
    stdin.emit('readable');
  };
  try { await until(() => frames.length > 0); await wait(80); assert.equal(shown(frames.at(-1) ?? ''), NAMES[0]); await f({frames, click, shown}); } finally { app.unmount(); }
}

test('a click on another task draws the selection first, then the details', async () => {
  await mounted(async ({frames, click, shown}) => {
    const from = frames.length;
    const before = frames.at(-1);
    click('fill-beds');
    await until(() => shown(frames.at(-1) ?? '') === 'fill-beds');
    const drawn = frames.slice(from);
    assert.notEqual(drawn[0], before, 'the first frame shows the selection');
    assert.equal(shown(drawn[0] ?? ''), 'paint-fence', 'beside the details that were there');
    assert.equal(shown(drawn.at(-1) ?? ''), 'fill-beds', 'then its own details');
  });
});

test('a second click before the details: only the details of the last one are made', async () => {
  await mounted(async ({frames, click, shown}) => {
    const runs = graphLines.runs();
    click('fill-beds');
    click('post-holes');
    await until(() => shown(frames.at(-1) ?? '') === 'post-holes');
    assert.equal(shown(frames.at(-1) ?? ''), 'post-holes');
    assert.equal(graphLines.runs() - runs, 1);
  });
});
