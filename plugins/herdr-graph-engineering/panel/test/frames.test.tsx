// Fewer full Ink frames: a commit whose screen would not change draws no
// frame (Ink builds one object per cell per frame, so each skipped frame
// saves its garbage). Keys, new snapshots and resizes still draw.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {test} from 'node:test';
import {render as inkRender} from 'ink';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import type {ViewSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const quiet: Effects = {run: async () => OK};
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 20));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\][^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const later = (iso: string, ms: number): string => new Date(Date.parse(iso) + ms).toISOString();

/** A source the test pushes snapshots into. */
class PushSource implements ViewSource {
  private readonly listeners = new Set<(s: ViewSnapshot) => void>();
  constructor(private snap: ViewSnapshot) {}
  current(): ViewSnapshot { return this.snap; }
  subscribe(on: (s: ViewSnapshot) => void): () => void { this.listeners.add(on); return () => { this.listeners.delete(on); }; }
  push(s: ViewSnapshot): void { this.snap = s; for (const l of this.listeners) l(s); }
}

function mount(source: ViewSource, size = {columns: 90, rows: 30}) {
  const app = render(<App source={source} effects={quiet} size={size} mouse={false} />);
  return {app, rerender: (s = size) => app.rerender(<App source={source} effects={quiet} size={s} mouse={false} />)};
}

test('no frame when the state is unchanged: a rerender, a snapshot equal to the shown one', async () => {
  const source = new PushSource(FIXTURE);
  const {app, rerender} = mount(source);
  await tick();
  const before = app.frames.length;
  rerender();
  await tick();
  source.push({...FIXTURE, lanes: [...FIXTURE.lanes], needs: [...FIXTURE.needs]});
  await tick();
  assert.equal(app.frames.length, before, 'no new frame');
  app.unmount();
});

test('a clock tick that does not change the text draws no frame; one that does, draws', async () => {
  const source = new PushSource(FIXTURE);
  const {app} = mount(source);
  await tick();
  const before = app.frames.length;
  const text = strip(app.lastFrame());
  source.push({...FIXTURE, now: later(FIXTURE.now, 1000)});
  await tick();
  assert.equal(app.frames.length, before, 'one second later every minute text is the same: no frame');
  assert.equal(strip(app.lastFrame()), text);
  source.push({...FIXTURE, now: later(FIXTURE.now, 5 * 60_000)});
  await tick();
  assert.equal(app.frames.length, before + 1, 'five minutes later the durations change: one frame');
  assert.notEqual(strip(app.lastFrame()), text);
  app.unmount();
});

test('a key, a new snapshot and a resize still draw', async () => {
  const source = new PushSource(FIXTURE);
  const {app, rerender} = mount(source);
  await tick();
  let n = app.frames.length;
  app.stdin.write('j');
  await tick();
  assert.ok(app.frames.length > n, 'a key draws');
  n = app.frames.length;
  const lane = FIXTURE.lanes[0];
  assert.ok(lane);
  source.push({...FIXTURE, lanes: [{...lane, idea: `${lane.idea} (changed)`}, ...FIXTURE.lanes.slice(1)], writtenAt: later(FIXTURE.writtenAt, 60_000)});
  await tick();
  assert.ok(app.frames.length > n, 'a new snapshot draws');
  n = app.frames.length;
  rerender({columns: 70, rows: 24});
  await tick();
  assert.ok(app.frames.length > n, 'a new size draws');
  app.unmount();
});

test('a terminal resize (SIGWINCH) draws at the new size', async () => {
  // a fake TTY stdout: Ink writes each frame to it and listens for its resize event
  const out = Object.assign(new EventEmitter(), {columns: 90, rows: 30, isTTY: true, writes: [] as string[],
    write(s: string) { this.writes.push(s); return true; }});
  const app = inkRender(<App source={new PushSource(FIXTURE)} effects={quiet} mouse={false} />,
    {stdout: out as unknown as NodeJS.WriteStream, debug: true, patchConsole: false, exitOnCtrlC: false});
  await tick();
  const n = out.writes.length;
  out.columns = 60;
  out.emit('resize');
  await tick();
  assert.ok(out.writes.length > n, 'the resize drew');
  const last = strip(out.writes[out.writes.length - 1]);
  assert.ok(last.split('\n').every((l) => l.length <= 60), 'the last frame fits 60 columns');
  app.unmount();
});
