// A lane with a failed node shows "<node> failing" after "<pattern> · <repository>"
// on its head line, in red (theme.red, not faint: faint text loses contrast), unfolded and folded.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {failingTag} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {GraphNode, Lane} from '../src/model/types.js';
import {LaneHead} from '../src/ui/LaneHead.js';
import {NO_COLOR, theme} from '../src/ui/theme.js';

chalk.level = 3; // truecolor escapes in the fake terminal, as a real one gets them

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const rgb = (hex: string | undefined): string => {
  const n = parseInt((hex ?? '').slice(1), 16);
  return `38;2;${(n >> 16) & 255};${(n >> 8) & 255};${n & 255}`;
};

const BASE = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const [IMPL, TESTS, REVIEW] = BASE.nodes as [GraphNode, GraphNode, GraphNode];
const GATE: GraphNode = {...TESTS, status: 'failed', result: 'fail', role: 'gate'};
const withNodes = (nodes: readonly GraphNode[]): Lane => ({...BASE, lane: 'data-pane-mouse', section: 'working', questions: [], prs: [], nodes});

const head = (lane: Lane, folded = false, width = 100): string =>
  render(<LaneHead lane={lane} folded={folded} selected={false} width={width} />).lastFrame() ?? '';

test('failingTag: none failed gives no tag; a retried node that runs again is not failing', () => {
  assert.equal(failingTag(withNodes([IMPL, TESTS, REVIEW]), 80), '');
  assert.equal(failingTag(withNodes([{...IMPL, status: 'running', retries: 1}, TESTS, REVIEW]), 80), '');
  assert.equal(failingTag(withNodes([IMPL, {...TESTS, status: 'running', retries: 2}, REVIEW]), 80), '');
});

test('failingTag: a failed gate node, a failed agent node, two failed nodes', () => {
  assert.equal(failingTag(withNodes([{...IMPL, status: 'done', result: 'pass'}, GATE, REVIEW]), 80), 'tests failing');
  assert.equal(failingTag(withNodes([{...IMPL, status: 'failed', result: 'fail'}, TESTS, REVIEW]), 80), 'impl failing');
  assert.equal(failingTag(withNodes([IMPL, GATE, {...REVIEW, status: 'failed'}]), 80), 'tests, review failing');
});

test('failingTag: too little room lists the first failed node and +N', () => {
  const lane = withNodes([{...IMPL, status: 'failed'}, GATE, {...REVIEW, status: 'failed'}]);
  assert.equal(failingTag(lane, 80), 'impl, tests, review failing');
  assert.equal(failingTag(lane, 20), 'impl +2 failing');
});

test('head line: "pair · <repo> · tests failing" for a failed gate, unfolded and folded', () => {
  const lane = withNodes([{...IMPL, status: 'done', result: 'pass'}, GATE, REVIEW]);
  const repo = lane.repo.split('/').at(-1) ?? '';
  assert.ok(strip(head(lane)).includes(`pair · ${repo} · tests failing`), strip(head(lane)));
  assert.ok(strip(head(lane, true)).includes(`pair · ${repo} · tests failing`), strip(head(lane, true)));
});

test('head line: two failed nodes are listed; no failed node shows no tag', () => {
  assert.ok(strip(head(withNodes([IMPL, GATE, {...REVIEW, status: 'failed'}]))).includes(' · tests, review failing'));
  assert.ok(!strip(head(withNodes([IMPL, TESTS, REVIEW]))).includes('failing'));
});

test('head line: the tag is red (theme.red), without the faint attribute', () => {
  const lane = withNodes([IMPL, GATE, REVIEW]);
  const frame = head(lane);
  const before = frame.slice(0, frame.indexOf('tests failing'));
  const open = before.slice(before.lastIndexOf(lane.repo.split('/').at(-1) ?? ''));
  assert.doesNotMatch(open, /\x1b\[2m/, `not faint: ${JSON.stringify(open)}`);
  if (!NO_COLOR && theme.red) assert.ok(open.includes(rgb(theme.red)), `red: ${JSON.stringify(open)}`);
});
