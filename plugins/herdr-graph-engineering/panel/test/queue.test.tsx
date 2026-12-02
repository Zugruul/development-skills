// Fix E: the engine writes queue: "queue 2/5" (src/view.sh queue_json), empty when none.
import assert from 'node:assert/strict';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const one = (queue: unknown) => parseView(JSON.stringify([{lane: 'q', repo: '/r', root: '/r', section: 'working', ...(queue === undefined ? {} : {queue})}])).lanes[0];

test('parse-view reads "queue 2/5" as place 2 of 5', () => {
  assert.deepEqual(one('queue 2/5')?.queue, {place: 2, of: 5});
});

test('parse-view gives no queue for empty, malformed, numeric or missing values', () => {
  for (const v of ['', 'queue x/5', 'queue 2/', 'line 2/5', 7, null, undefined]) assert.equal(one(v)?.queue, null, `queue ${JSON.stringify(v)}`);
});

test('the lane head shows the queue badge from view.json', () => {
  const lanes = parseView(JSON.stringify([{lane: 'queued-one', repo: '/r', root: '/r', section: 'working', queue: 'queue 2/5'}])).lanes;
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes};
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 80, rows: 20}} mouse={false} />);
  assert.match(strip(app.lastFrame()), /queue 2\/5/);
  app.unmount();
});
