// The info tab's "Last review": the lane's newest review summary from view.json ("review", the
// reviewer's <report>.summary.json): node and round, verdict and counts, the target, one line per
// finding, and the earlier rounds' findings with their verdict.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import type {Lane, ReviewSummary} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const REVIEW: ReviewSummary = {
  node: 'review', round: 2, verdict: 'changes', pr: 'https://example.invalid/pull/7', file: '', head: 'abcdef1234567890',
  findings: [
    {n: 1, severity: 'critical', title: 'Endpoint identity can select the wrong server'},
    {n: 2, severity: 'major', title: 'Shared fetches can starve a scope'},
  ],
  earlier: [{n: 1, title: 'Lock file kept', verdict: 'fixed'}, {n: 2, title: 'Retry count off', verdict: 'partly fixed'}],
};

const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const info = (lane: Lane, width = 70): string[] => detailLines(lane, 'info', FIXTURE.now, width).map(lineText);

test('info tab: Last review shows round, verdict, counts, target, findings and earlier rounds', () => {
  const lines = info({...base, review: REVIEW});
  const at = lines.indexOf('Last review');
  assert.ok(at > 0, `a Last review heading:\n${lines.join('\n')}`);
  assert.deepEqual(lines.slice(at, at + 9), [
    'Last review',
    '  review, round 2 · changes · 1 critical, 1 major, 0 minor',
    '  https://example.invalid/pull/7 at abcdef12',
    '  1 critical  Endpoint identity can select the wrong server',
    '  2 major     Shared fetches can starve a scope',
    '  Earlier rounds',
    '  1 fixed        Lock file kept',
    '  2 partly fixed Retry count off',
    '',
  ]);
  assert.ok(lines.indexOf('idea') > at, 'the idea stays below it');
});

test('info tab: a clean review says no findings; a lane without one has no section', () => {
  const clean = info({...base, review: {...REVIEW, verdict: 'pass', round: 1, pr: '', file: '/r/plan.md', findings: [], earlier: []}});
  const at = clean.indexOf('Last review');
  assert.deepEqual(clean.slice(at + 1, at + 4), ['  review, round 1 · pass · 0 critical, 0 major, 0 minor', '  /r/plan.md at abcdef12', '  No findings.']);
  assert.equal(info({...base, review: null}).indexOf('Last review'), -1);
  assert.equal(info(base).indexOf('Last review'), -1);
});

test('info tab: a long title wraps under its own column, nothing is cut', () => {
  const long = 'A finding title that is far longer than a side panel of forty columns can hold on one line';
  const lines = info({...base, review: {...REVIEW, findings: [{n: 1, severity: 'minor', title: long}], earlier: []}}, 40);
  const at = lines.findIndex((l) => l.startsWith('  1 minor'));
  const joined = lines.slice(at, at + 4).map((l, i) => (i === 0 ? l.slice(14) : l.trim())).join(' ').replace(/\s+/g, ' ');
  assert.ok(joined.includes(long), `the whole title is shown:\n${lines.join('\n')}`);
  assert.ok(lines.every((l) => l.length <= 40), 'no line is wider than the pane');
});

test('view.json: review is parsed field by field; a bad one gives null', () => {
  const raw = (review: unknown): string => JSON.stringify([{lane: 'x', repo: '/r', root: '/r', section: 'reviewing', review}]);
  const r = parseView(raw({node: 'review', round: 2.7, verdict: 'changes', head: 'abc', findings: [{n: 1, severity: 'major', title: 't'}, 'junk'], earlier: [{title: 'e', verdict: 'fixed'}]})).lanes[0]?.review;
  assert.deepEqual(r, {node: 'review', round: 2, verdict: 'changes', pr: '', file: '', head: 'abc',
    findings: [{n: 1, severity: 'major', title: 't'}], earlier: [{n: null, title: 'e', verdict: 'fixed'}]});
  assert.equal(parseView(raw('nope')).lanes[0]?.review, null);
  assert.equal(parseView(raw(undefined)).lanes[0]?.review, null);
});

test('the detail view: key 4 opens the info tab with Last review', async () => {
  const quiet: Effects = {run: async () => OK};
  const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'checkout-retry' ? {...l, review: REVIEW} : l))};
  const app = render(<App source={new MockSource(snap)} effects={quiet} size={{columns: 80, rows: 60}} mouse={false} />);
  app.stdin.write('n');
  await tick();
  app.stdin.write('\r');
  await tick();
  app.stdin.write('4');
  await tick();
  const frame = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '');
  app.unmount();
  assert.match(frame, /Last review/, frame);
  assert.match(frame, /review, round 2 · changes/, frame);
  assert.match(frame, /1 critical\s+Endpoint identity can select the wrong server/, frame);
});
