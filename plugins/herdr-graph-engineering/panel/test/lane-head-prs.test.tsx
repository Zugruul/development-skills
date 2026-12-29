// A lane row shows its pull request numbers after "<pattern> · <repository>": "#N" in the link colour,
// each a link (OSC 8, and one plain click opens it), the main one first, as many whole numbers as fit,
// " +N" for the rest when that fits; nothing for a lane without a pull request. Rows start folded.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, laneHeadPrs} from '../src/model/rows.js';
import type {Lane, PullRequest} from '../src/model/types.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {LaneHead} from '../src/ui/LaneHead.js';
import {theme} from '../src/ui/theme.js';

chalk.level = 3;

const strip = (s: string): string => s.replace(/\x1b\]8;;[^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const rgb = (hex: string | undefined): string => {
  const n = parseInt((hex ?? '').slice(1), 16);
  return `38;2;${(n >> 16) & 255};${(n >> 8) & 255};${n & 255}`;
};
const BASE = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const ONE = BASE.prs[0] as PullRequest;
const pr = (number: number): PullRequest => ({...ONE, number, url: `https://github.com/example/app/pull/${number}`, headRefOid: undefined});
const make = (name: string, prs: readonly PullRequest[], section: Lane['section'] = 'working'): Lane =>
  ({...BASE, lane: name, section, prs, questions: [], question: '', nodes: BASE.nodes.map((n) => ({...n, status: 'done', live: '', human: ''}))});
const frame = (lane: Lane, width: number): string =>
  render(<LaneHead lane={lane} folded selected={false} width={width} />).lastFrame() ?? '';
const repo = BASE.repo.split('/').at(-1) ?? '';

test('a lane with one pull request shows "#N" after the repository, a state that is not known in the link colour, linked to its URL', () => {
  const lane = make('one-pr', [{...pr(3627), isDraft: false, merge_status: null}]);
  const out = frame(lane, 100);
  assert.ok(strip(out).includes(`pair · ${repo} #3627`), strip(out));
  assert.ok(out.includes(`\x1b]8;;${lane.prs[0]?.url}\x07`), 'an OSC 8 link to the pull request');
  assert.ok(out.includes(rgb(theme.link)), 'the link colour');
});

test('a lane without a pull request shows nothing after the repository', () => {
  const lane = make('no-pr', []);
  assert.deepEqual(laneHeadPrs(lane, 100, false, undefined), {prs: [], more: ''});
  assert.doesNotMatch(strip(frame(lane, 100)), /#\d/);
});

test('several pull requests: the main one first, as many whole numbers as fit, +N when it fits, never a cut number', () => {
  const lane = make('many-prs', [pr(101), pr(102), {...pr(4567), headRefOid: 'abc'}, pr(103)]);
  const wide = laneHeadPrs(lane, 120, false, undefined);
  assert.deepEqual(wide.prs.map((p) => p.text), ['#4567', '#101', '#102', '#103']);
  assert.equal(wide.more, '');
  assert.ok(strip(frame(lane, 120)).includes(`pair · ${repo} #4567 #101 #102 #103`));
  for (let width = 40; width <= 70; width++) {
    const {prs, more} = laneHeadPrs(lane, width, false, undefined);
    const text = strip(frame(lane, width));
    for (const p of prs) assert.ok(text.includes(` ${p.text}`), `${width}: ${p.text} in ${text}`);
    if (prs.length < 4 && more) assert.equal(more, ` +${4 - prs.length}`);
    // every number shown is whole: none of the hidden ones shows, not even a part of it
    const shown = [...text.matchAll(/#(\d+)/g)].map((m) => `#${m[1]}`);
    assert.deepEqual(shown, prs.map((p) => p.text), `${width}: ${text}`);
  }
  // a narrow row: only some fit, the main one first, and +N for the rest
  const narrow = [...Array(31).keys()].map((i) => laneHeadPrs(lane, 40 + i, false, undefined)).filter((x) => x.prs.length >= 1 && x.prs.length < 4);
  assert.ok(narrow.length > 0, 'some widths show only some of the numbers');
  for (const x of narrow) assert.equal(x.prs[0]?.text, '#4567');
  assert.ok(narrow.some((x) => x.more !== ''), '+N shows where it fits');
});

test('in every section, with the rows folded by default, one plain click on a number opens its pull request', () => {
  const width = 100;
  const sections: Lane['section'][] = ['working', 'landable', 'queued', 'done', 'closed'];
  const lanes = sections.map((s, i) => make(`prs-${s}`, [pr(900 + i), pr(950 + i)], s));
  const snap = {...FIXTURE, lanes};
  const rows = buildRows(snap, {width, flipped: new Set(), allClosed: true, filter: ''});
  const ctx: Context = {rows, lanes: new Map(lanes.map((l) => [laneKey(l), l])), listHeight: rows.length,
    detail: NO_EXTENT, popup: NO_EXTENT, layout: {listTop: 0, listRows: rows.length, listWidth: width, detail: null}};
  const state: PanelState = {...INITIAL, cursorId: null};
  for (const l of lanes) {
    const line = rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === l.lane);
    const row = rows[line];
    assert.ok(row && row.kind === 'lane', `${l.section}: a lane row`);
    assert.equal(row.folded, true, `${l.section}: folded by default`);
    const {prs} = laneHeadPrs(l, width, false, undefined);
    assert.equal(prs.length, 2);
    for (const p of prs) {
      assert.deepEqual(update(state, {type: 'click', line, col: p.from}, ctx)[1], {type: 'openUrl', url: p.url}, `${l.section} ${p.text}`);
      assert.deepEqual(update(state, {type: 'click', line, col: p.to - 1}, ctx)[1], {type: 'openUrl', url: p.url});
    }
    const [next, effect] = update(state, {type: 'click', line, col: (prs[0]?.from ?? 0) - 2}, ctx);
    assert.equal(effect, null, 'off the number: a first click only selects');
    assert.equal(next.cursorId, row.id);
  }
});
