// The GitHub facts age. The panel calls no gh: it reads the facts cache
// (gh-facts.json) only through each view.json entry's `gh` block, and shows
// how old those facts are on the status line.
import assert from 'node:assert/strict';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {factsStatus} from '../src/model/facts.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {GhFacts, Lane} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

const NOW = '2026-11-30T21:50:00Z';
const base = FIXTURE.lanes[0] as Lane;
const facts = (extra: Partial<GhFacts>): GhFacts => ({fetched_at: null, ok_at: null, stale_since: null, backoff_until: null, error: null, ...extra});
const withGh = (gh: GhFacts | null): Lane => ({...base, gh});
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');

test('factsStatus: no fetch yet says so', () => {
  assert.equal(factsStatus([withGh(null), withGh(facts({}))], NOW), 'facts: none yet', 'no lane has a fetch time');
});

test('factsStatus: the age of the newest fetch', () => {
  const lanes = [withGh(facts({fetched_at: '2026-11-30T21:40:00Z'})), withGh(facts({fetched_at: '2026-11-30T21:47:00Z'}))];
  assert.equal(factsStatus(lanes, NOW), 'facts 3m', 'the newest fetch is 3 minutes old');
});

test('factsStatus: stale facts and a backoff are named', () => {
  const stale = [withGh(facts({fetched_at: '2026-11-30T21:00:00Z', stale_since: '2026-11-30T21:10:00Z'}))];
  assert.equal(factsStatus(stale, NOW), 'facts 50m (stale: example-app)', 'stale_since marks the facts stale and names the repository');
  const backoff = [withGh(facts({fetched_at: '2026-11-30T21:45:00Z', backoff_until: '2026-11-30T22:00:00Z'}))];
  assert.equal(factsStatus(backoff, NOW), 'facts 5m (GitHub backoff)', 'a backoff that has not ended is named');
  const ended = [withGh(facts({fetched_at: '2026-11-30T21:45:00Z', backoff_until: '2026-11-30T21:46:00Z'}))];
  assert.equal(factsStatus(ended, NOW), 'facts 5m', 'an ended backoff is not named');
});

test('factsStatus: stale facts of closed and done lanes do not mark the facts stale', () => {
  const old = facts({fetched_at: '2026-11-30T21:00:00Z', stale_since: '2026-11-30T21:10:00Z'});
  const fresh = facts({fetched_at: '2026-11-30T21:47:00Z'});
  const lanes = [
    {...withGh(old), repo: '/work/rpg', section: 'closed' as const, closed: '2026-11-30T10:00:00Z'},
    {...withGh(old), repo: '/work/site', section: 'done' as const},
    withGh(fresh),
  ];
  assert.equal(factsStatus(lanes, NOW), 'facts 3m', 'only the open lane counts, for the stale mark and for the age');
  const openStale = [...lanes, {...withGh(old), repo: '/work/rpg/'}];
  assert.equal(factsStatus(openStale, NOW), 'facts 3m (stale: rpg)', 'a stale open lane names its repository');
});

test('parseView keeps the gh block of an entry, and null when it is missing', () => {
  const r = parseView(JSON.stringify([
    {lane: 'a', section: 'working', gh: {fetched_at: '2026-11-30T21:47:00Z', ok_at: null, stale_since: null, backoff_until: null, error: null}},
    {lane: 'b', section: 'working'},
  ]));
  assert.equal(r.lanes[0]?.gh?.fetched_at, '2026-11-30T21:47:00Z', 'the fetch time is kept');
  assert.equal(r.lanes[1]?.gh ?? null, null, 'a missing gh block is null');
});

test('parseView: an open lane with closed "" is not closed, and its facts count', () => {
  const gh = {fetched_at: '2026-11-30T21:47:00Z', ok_at: null, stale_since: null, backoff_until: null, error: null};
  const r = parseView(JSON.stringify([
    {lane: 'a', section: 'working', closed: '', gh},
    {lane: 'b', section: 'working', closed: '  ', gh},
    {lane: 'c', section: 'closed', closed: '2026-11-30T10:00:00Z', gh},
  ]));
  assert.equal(r.lanes[0]?.closed, null, 'an empty close time is null');
  assert.equal(r.lanes[1]?.closed, null, 'a blank close time is null');
  assert.equal(r.lanes[2]?.closed, '2026-11-30T10:00:00Z', 'a real close time is kept');
  assert.equal(factsStatus(r.lanes.slice(0, 2), NOW), 'facts 3m', 'open lanes with closed "" give the facts age');
});

test('mounted: an open lane with closed "" is not in the CLOSED group', () => {
  const quiet: Effects = {run: async () => OK};
  const gh = {fetched_at: '2026-11-30T21:47:00Z', ok_at: null, stale_since: null, backoff_until: null, error: null};
  const view = parseView(JSON.stringify([{lane: 'open-one', section: 'working', closed: '', gh}]));
  const app = render(<App source={new MockSource({...FIXTURE, lanes: view.lanes})} effects={quiet} size={{columns: 140, rows: 30}} mouse={false} />);
  const frame = strip(app.lastFrame());
  assert.doesNotMatch(frame, /CLOSED/, 'no CLOSED group');
  assert.doesNotMatch(frame, /facts: none yet/, 'the facts are not none');
  app.unmount();
});

test('mounted: the status line shows the facts age', () => {
  const quiet: Effects = {run: async () => OK};
  const app = render(<App source={new MockSource(FIXTURE)} effects={quiet} size={{columns: 140, rows: 30}} mouse={false} />);
  assert.match(strip(app.lastFrame()), /facts 3m/, 'the fixture facts are 3 minutes old');
  app.unmount();
});
