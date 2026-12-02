// PR 1 (parity with the bash panel): a lane whose section or last activity line changed since
// the last key press shows • before its name. In memory only.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneSignature, laneSignatures} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import type {ViewSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

class PushSource implements ViewSource {
  private listener: ((s: ViewSnapshot) => void) | null = null;
  constructor(private snap: ViewSnapshot) {}
  current(): ViewSnapshot { return this.snap; }
  subscribe(fn: (s: ViewSnapshot) => void): () => void { this.listener = fn; return () => { this.listener = null; }; }
  push(s: ViewSnapshot): void { this.snap = s; this.listener?.(s); }
}

test('the signature is the section and the last activity line', () => {
  const l = FIXTURE.lanes.find((x) => x.lane === 'rate-limit') as Lane;
  assert.notEqual(laneSignature(l), laneSignature({...l, section: 'reviewing'}));
  assert.notEqual(laneSignature(l), laneSignature({...l, recent: [...l.recent, '2026-11-30T21:49:00Z tests done pass']}));
  assert.equal(laneSignature(l), laneSignature({...l, idea: 'other words'}));
  assert.equal(laneSignatures(FIXTURE.lanes).size, FIXTURE.lanes.length);
});

test('mounted: a lane that changed shows • until the next key press', async () => {
  const src = new PushSource(FIXTURE);
  const app = render(<App source={src} effects={{run: async () => OK}} size={{columns: 80, rows: 40}} mouse={false} />);
  await sleep(5);
  assert.doesNotMatch(strip(app.lastFrame()), /• rate-limit/, 'nothing changed yet');
  src.push({...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'rate-limit' ? {...l, recent: [...l.recent, '2026-11-30T21:49:00Z tests: 4 failing']} : l))});
  await sleep(10);
  assert.match(strip(app.lastFrame()), /• rate-limit/, 'the changed lane has the mark');
  assert.doesNotMatch(strip(app.lastFrame()), /• cache-headers/, 'an unchanged lane has none');
  app.stdin.write('j');
  await sleep(10);
  assert.doesNotMatch(strip(app.lastFrame()), /• rate-limit/, 'a key press clears it');
  app.unmount();
});
