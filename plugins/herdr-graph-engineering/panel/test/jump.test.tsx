// The Herdr actions next-blocked, next-failed, next-done: panel-action.sh writes panel-jump.json
// ({kind, at, tab, id}); the panel of that tab reads it on its poll and runs nextKind once.
import assert from 'node:assert/strict';
import {mkdtempSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import {JumpReader, jumpPath} from '../src/source/jump.js';
import type {ViewSource} from '../src/source/view-source.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {App} from '../src/ui/App.js';

const dir = mkdtempSync(join(tmpdir(), 'jump-'));
const NOW = Date.parse('2026-12-11T10:00:30Z');
const put = (file: string, v: unknown): void => writeFileSync(file, JSON.stringify(v));

test('jumpPath: herdr-graph/panel-jump.json under XDG_STATE_HOME, else HOME/.local/state', () => {
  assert.equal(jumpPath({XDG_STATE_HOME: '/s'}), '/s/herdr-graph/panel-jump.json');
  assert.equal(jumpPath({HOME: '/h'}), '/h/.local/state/herdr-graph/panel-jump.json');
});

test('a new jump for this tab runs once; another tab, an old one or a broken file does not', async () => {
  const file = join(dir, 'a.json');
  const r = new JumpReader(file, 'w1:t1', () => NOW);
  assert.equal(await r.check(), null, 'no file: nothing');
  put(file, {kind: 'failed', at: '2026-12-11T10:00:28Z', tab: 'w1:t1', id: '1'});
  assert.equal(await r.check(), 'failed');
  assert.equal(await r.check(), null, 'the same jump runs once');
  put(file, {kind: 'done', at: '2026-12-11T10:00:29Z', tab: 'w2:t1', id: '2'});
  assert.equal(await r.check(), null, 'another tab\'s panel acts on it, not this one');
  put(file, {kind: 'done', at: '2026-12-11T10:00:10Z', tab: 'w1:t1', id: '3'});
  assert.equal(await r.check(), null, 'older than 10 s: a restart never jumps');
  put(file, {kind: 'soon', at: '2026-12-11T10:00:29Z', tab: 'w1:t1', id: '4'});
  assert.equal(await r.check(), null, 'an unknown kind');
  writeFileSync(file, '{not json');
  assert.equal(await r.check(), null, 'a broken file');
  put(file, {kind: 'blocked', at: '2026-12-11T10:00:29Z', tab: 'w1:t1', id: '5'});
  assert.equal(await r.check(), 'blocked', 'a new id in the same second is a new jump');
});

test('a panel with no tab (outside Herdr) never jumps', async () => {
  const file = join(dir, 'b.json');
  put(file, {kind: 'failed', at: '2026-12-11T10:00:28Z', tab: '', id: '1'});
  assert.equal(await new JumpReader(file, '', () => NOW).check(), null);
});

/** A source whose poll the test runs by hand. */
class PollSource implements ViewSource {
  private polls = new Set<() => void>();
  constructor(private readonly snap: ViewSnapshot) {}
  current(): ViewSnapshot { return this.snap; }
  subscribe(): () => void { return () => undefined; }
  onPoll(f: () => void): () => void { this.polls.add(f); return () => this.polls.delete(f); }
  poll(): void { for (const f of this.polls) f(); }
}

test('mounted: a jump on the poll moves the cursor and says it in the footer', async () => {
  const file = join(dir, 'c.json');
  const source = new PollSource(FIXTURE);
  const jump = new JumpReader(file, 'w1:t1', () => NOW);
  const app = render(<App source={source} effects={{run: async () => ({ok: true, message: ''})}} size={{columns: 100, rows: 40}} mouse={false} jump={jump} />);
  put(file, {kind: 'failed', at: '2026-12-11T10:00:29Z', tab: 'w1:t1', id: '1'});
  source.poll();
  // the read is asynchronous: wait for the footer, at most 5 s
  for (let i = 0; i < 500 && !/failed 1 of 1/.test(app.lastFrame() ?? ''); i++) await new Promise((r) => setTimeout(r, 10));
  assert.match(app.lastFrame() ?? '', /failed 1 of 1 · rate-limit/);
  app.unmount();
});
