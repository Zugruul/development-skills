// The list never draws from past its end: scrolled to the bottom, the rows shrink
// (a lane leaves, a group folds) and every redraw still shows rows, from one clamped offset.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import type {ViewSource} from '../src/source/view-source.js';
import {INITIAL, listScroll, NO_EXTENT, update, type Context, type PanelState} from '../src/state/update.js';
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const NO_EFFECTS: Effects = {run: async () => ({ok: true, message: ''})};
const SIZE = {columns: 60, rows: 14};

class PushSource implements ViewSource {
  private readonly listeners = new Set<(s: ViewSnapshot) => void>();
  constructor(private snap: ViewSnapshot) {}
  current(): ViewSnapshot { return this.snap; }
  subscribe(on: (s: ViewSnapshot) => void): () => void { this.listeners.add(on); return () => { this.listeners.delete(on); }; }
  push(snap: ViewSnapshot): void { this.snap = snap; for (const l of this.listeners) l(snap); }
}

/** The list part of a frame: the lines above the footer divider that hold any text. */
function listText(frame: string | undefined): string[] {
  const lines = strip(frame).split('\n');
  const end = lines.findIndex((l) => /^\s*─{10,}/.test(l));
  return lines.slice(0, end < 0 ? lines.length : end).filter((l) => l.trim() !== '');
}

function ctxFor(state: PanelState, snap: ViewSnapshot, height: number): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 58});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: height, listWidth: 58, detail: null}};
}

test('listScroll clamps an offset left past the end by rows that shrank', () => {
  const big = ctxFor(INITIAL, FIXTURE, 8);
  const [bottom] = update(INITIAL, {type: 'wheel', lines: 999}, big);
  assert.ok(bottom.scroll > 0, 'the wheel scrolled down');
  assert.equal(update(bottom, {type: 'wheel', lines: 3}, big)[0], bottom, 'more wheel at the bottom changes nothing: no redraw');
  const small: ViewSnapshot = {...FIXTURE, lanes: FIXTURE.lanes.slice(0, 2)};
  const ctx = ctxFor(bottom, small, 8);
  const top = listScroll(bottom, ctx);
  assert.ok(top <= Math.max(0, ctx.rows.length - 1), `offset ${top} is inside ${ctx.rows.length} rows`);
  assert.ok(ctx.rows.slice(top, top + 8).length > 0, 'the window holds rows');
});

test('mounted: scrolled to the bottom, most lanes leaving never draws an empty list', async () => {
  const source = new PushSource(FIXTURE);
  const app = render(<App source={source} effects={NO_EFFECTS} size={SIZE} mouse={false} />);
  try {
    await sleep(30);
    app.stdin.write('G'); // last row: the list scrolls to the bottom
    await sleep(30);
    assert.ok(listText(app.lastFrame()).length > 0, 'the bottom of the list is drawn');
    const frames: string[][] = [];
    // redraws with new snapshots of the same data: the frame stays the same
    for (let i = 0; i < 3; i++) {
      source.push({...source.current(), lanes: [...source.current().lanes]});
      await sleep(20);
      frames.push(listText(app.lastFrame()));
    }
    // the content shrinks while scrolled down: most lanes leave
    source.push({...FIXTURE, lanes: FIXTURE.lanes.slice(0, 2)});
    await sleep(30);
    frames.push(listText(app.lastFrame()));
    source.push({...FIXTURE, lanes: FIXTURE.lanes.slice(0, 2).map((l) => ({...l}))});
    await sleep(30);
    frames.push(listText(app.lastFrame()));
    for (const [i, f] of frames.entries()) assert.ok(f.length > 0, `frame ${i} is not empty`);
    assert.deepEqual(frames[1], frames[0], 'a redraw with the same rows keeps the offset');
    assert.deepEqual(frames[4], frames[3], 'a redraw after the shrink keeps the clamped offset');
  } finally {
    app.unmount();
  }
});

test('mounted: scrolled to the bottom, [collapse] of every group (-) never draws an empty list', async () => {
  const source = new PushSource(FIXTURE);
  const app = render(<App source={source} effects={NO_EFFECTS} size={SIZE} mouse={false} />);
  try {
    await sleep(30);
    app.stdin.write('G');
    await sleep(30);
    for (let i = 0; i < 6; i++) {
      app.stdin.write('-');
      await sleep(20);
      assert.ok(listText(app.lastFrame()).length > 0, `frame after collapse ${i} is not empty`);
      app.stdin.write('k');
      await sleep(20);
    }
  } finally {
    app.unmount();
  }
});

test('content shrinks under an offset near the end: the offset clamps, no blank rows under hidden rows', () => {
  const H = 20;
  const big = ctxFor(INITIAL, FIXTURE, H);
  const [bottom] = update(INITIAL, {type: 'wheel', lines: 999}, big);
  assert.equal(bottom.scroll, big.rows.length - H, 'the wheel stops at the last row: no blank room');
  // short content that fits: the first row on screen is the first content row
  const short = ctxFor(bottom, {...FIXTURE, lanes: FIXTURE.lanes.slice(0, 1)}, H);
  assert.ok(short.rows.length <= H, `${short.rows.length} rows fit in ${H}`);
  assert.equal(listScroll(bottom, short), 0);
  // shorter content that still overflows: the window stays full
  const mid = ctxFor(bottom, {...FIXTURE, lanes: FIXTURE.lanes.slice(0, 6)}, H);
  assert.ok(mid.rows.length > H && mid.rows.length < bottom.scroll, `${mid.rows.length} rows still overflow, and end above the old offset`);
  const top = listScroll(bottom, mid);
  assert.equal(top, mid.rows.length - H);
  assert.equal(mid.rows.slice(top, top + H).length, H, 'no blank row under the last row');
});

test('the viewport grows under an offset near the end: the offset clamps, no blank rows under hidden rows', () => {
  const small = ctxFor(INITIAL, FIXTURE, 8);
  const [bottom] = update(INITIAL, {type: 'wheel', lines: 999}, small);
  const total = small.rows.length;
  assert.equal(listScroll(bottom, ctxFor(bottom, FIXTURE, total + 10)), 0, 'all rows fit: the first content row is first');
  const taller = ctxFor(bottom, FIXTURE, total - 2);
  assert.equal(listScroll(bottom, taller), 2, 'the window ends at the last row');
});
