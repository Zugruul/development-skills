// The colour of a pull request number says its merge status (view.json prs[].merge_status): green ready,
// amber blocked, grey draft, purple merged, red closed; one that is not known keeps the link colour.
// On every screen where the number is a link or a button. Every name is invented.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey, prLabel, prTone} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {pullCells} from '../src/model/epics-cells.js';
import {lanePulls} from '../src/model/epics.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {ColorName, Line} from '../src/model/lines.js';
import {cardLines} from '../src/model/next-move-cells.js';
import {moveButtons, moves} from '../src/model/next-move.js';
import {buildRows, laneHeadLine} from '../src/model/rows.js';
import {parseStandupSummary} from '../src/model/standup-summary.js';
import {standupScreen} from '../src/model/standup-summary-cells.js';
import {actionBarLine, actionButtons} from '../src/model/targets-cells.js';
import type {Lane, MergeStatus, PullRequest, ViewSnapshot} from '../src/model/types.js';
import {LaneHead} from '../src/ui/LaneHead.js';
import {PrLink, PrNumber} from '../src/ui/PrLink.js';
import {theme} from '../src/ui/theme.js';

chalk.level = 3;
const rgb = (hex: string | undefined): string => {
  const n = parseInt((hex ?? '').slice(1), 16);
  return `38;2;${(n >> 16) & 255};${(n >> 8) & 255};${n & 255}`;
};
const NONE: ReadonlyMap<string, never> = new Map<string, never>();
const NOW = '2026-03-20T10:00:00Z';
const url = (n: number): string => `https://forge.invalid/acme/garden/pull/${n}`;
const pr = (number: number, merge_status: MergeStatus | null, extra: Partial<PullRequest> = {}): PullRequest =>
  ({number, url: url(number), state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, merge_status, ...extra});
const PRS: readonly PullRequest[] = [pr(11, 'ready'), pr(12, 'blocked'), pr(13, 'draft', {isDraft: true}), pr(14, 'merged', {state: 'MERGED', headRefOid: 'abc'}), pr(15, 'closed', {state: 'CLOSED'}), pr(16, null)];
/** The colour of each number, by name; #16 is not known: the link colour. */
const WANT: Readonly<Record<string, ColorName>> = {'#11': 'green', '#12': 'amber', '#13': 'grey', '#14': 'purple', '#15': 'red', '#16': 'blue'};
const BASE = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const make = (prs: readonly PullRequest[], extra: Partial<Lane> = {}): Lane =>
  ({...BASE, lane: 'fence', section: 'working', prs, questions: [], question: '', asks: [], attention: [], nodes: BASE.nodes.map((n) => ({...n, status: 'done', live: '', human: ''})), ...extra});
/** The terminal colour each number is drawn in. */
const drawn = (raw: string): Record<string, string> => {
  const out: Record<string, string> = {};
  let now = '';
  for (const m of raw.replace(/\x1b\]8;;[^\x07]*\x07/g, '').matchAll(/\x1b\[([\d;]*)m|(#\d+)/g)) {
    if (m[2]) out[m[2]] = now;
    else if (m[1]?.startsWith('38;2;')) now = m[1];
  }
  return out;
};
const wantRgb = Object.fromEntries(Object.entries(WANT).map(([n, c]) => [n, rgb(theme[c as 'green'])]));

test('the status: from the engine; an older view gives only what the state itself says', () => {
  assert.deepEqual(PRS.map(prTone), ['ready', 'blocked', 'draft', 'merged', 'closed', 'unknown']);
  const old = (extra: Partial<PullRequest>): PullRequest => { const {merge_status: _, ...p} = pr(1, null, extra); return p; };
  assert.deepEqual([old({}), old({isDraft: true}), old({state: 'MERGED'}), old({state: 'CLOSED'}), old({reviewDecision: 'APPROVED'})].map(prTone), ['unknown', 'draft', 'merged', 'closed', 'unknown'], 'the panel makes no rule of its own');
});

test('the words of a pull request stay as they were', () => {
  assert.equal(prLabel(pr(1, 'blocked', {reviewDecision: 'CHANGES_REQUESTED'})), '#1 · changes requested');
  assert.equal(prLabel(pr(1, 'ready', {reviewDecision: 'APPROVED', checks: 'pass'})), '#1 · approved · checks pass');
  assert.equal(prLabel(pr(1, 'blocked', {reviewDecision: 'REVIEW_REQUIRED'})), '#1 · open · review required');
});

test('a lane row with several pull requests: each number has its own colour', () => {
  assert.deepEqual(drawn(render(<LaneHead lane={make(PRS)} folded selected={false} width={140} />).lastFrame() ?? ''), wantRgb);
  const nums = laneHeadLine(make(PRS), {folded: true, width: 140}).filter((s) => s.open);
  // the main pull request is the first one, the others keep their order
  assert.deepEqual(new Set(nums.map((s) => s.open)), new Set(PRS.map((p) => p.url)), 'each one is still a link');
});

test('the row of a pull request: its number has the colour; under the pointer it is near white', () => {
  const rows = buildRows({...FIXTURE, lanes: [make(PRS)]}, {width: 120, flipped: new Set([laneKey(make(PRS)), `L${laneKey(make(PRS))}`]), allClosed: true, filter: ''}).filter((r) => r.kind === 'pr');
  assert.equal(rows.length, PRS.length);
  const frames = rows.map((r) => (r.kind === 'pr' ? render(<PrLink label={r.label} tone={r.tone} url={r.url} hovered={false} />).lastFrame() ?? '' : ''));
  assert.deepEqual(Object.assign({}, ...frames.map(drawn)), wantRgb);
  assert.ok(render(<PrNumber text="#11" url={url(11)} hovered tone="ready" />).lastFrame()?.includes(rgb(theme.linkHover)));
});

test('the red * stays beside a number in amber', () => {
  const raw = render(<LaneHead lane={make([pr(12, 'blocked', {conflict: true})])} folded selected={false} width={100} />).lastFrame() ?? '';
  assert.equal(drawn(raw)['#12'], rgb(theme.amber));
  assert.match(raw, new RegExp(`${rgb(theme.red)}m\\*`));
});

const colours = (lines: readonly (readonly {readonly text: string; readonly color?: string | undefined}[])[]): Record<string, string | undefined> =>
  Object.fromEntries(lines.flat().filter((s) => /^#1\d$/.test(s.text)).map((s) => [s.text, s.color]));

test('the PRs column of the epics screen, and the ended ones of the details', () => {
  assert.deepEqual(colours([pullCells(lanePulls([make(PRS)]), 80)]), WANT);
  const ended: Line[] = detailLines(make([PRS[3] as PullRequest, PRS[4] as PullRequest]), 'graph', NOW, 80, 0, {height: 40});
  assert.deepEqual(colours(ended.filter((l) => l.some((s) => s.open === url(14)))), {'#14': 'purple', '#15': 'red'});
});

test('the standup screen: going and done', () => {
  const p = (n: number, merge_status?: string) => ({n, url: url(n), ...(merge_status ? {merge_status} : {})});
  const going = (key: string, x: object) => ({key, name: key, status: 'in_progress', started: '2026-03-19', age_days: 1, now: 'paints', pr: x, lanes: []});
  const file = JSON.stringify({view_version: 1, since: '2026-03-18', today: '2026-03-20', still_going: [going('a', p(11, 'ready')), going('b', p(12, 'blocked')), going('c', p(13, 'draft')), going('d', p(16)), going('e', p(17, 'nonsense'))],
    days: [{day: '2026-03-19', done: [{key: 'z', name: 'Mow the lawn', pr: p(14, 'merged'), lanes: [], at: '2026-03-19T10:00:00Z'}]}]});
  const {'#15': _, ...want} = WANT;
  assert.deepEqual(colours(standupScreen(parseStandupSummary(file, '/r/garden') ?? undefined, 100, -1).lines), {...want, '#17': 'blue'});
});

test('the buttons of the card and the action bar: the number has the colour; one that is not known keeps the colour of the button', () => {
  for (const p of PRS) {
    const num = `#${p.number}`;
    const want = p.merge_status ? WANT[num] : undefined;
    const l = make([p], {section: 'landable', next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}});
    const bar = actionBarLine(actionButtons(l, true, NONE, NONE, 140), 140);
    assert.equal(bar.map((s) => s.text).join('').match(/#\d+/)?.[0], num);
    assert.equal(bar.find((s) => s.text === num)?.color, want, `action bar ${num}`);
    if (p.state !== 'OPEN') continue;
    const snap: ViewSnapshot = {...FIXTURE, lanes: [l], needs: []};
    const ms = moves(snap, '');
    const m = ms[0];
    assert.ok(m);
    const card = cardLines({moves: ms, index: 0, now: snap.now, filter: '', working: [], buttons: moveButtons(m, {row: undefined, pending: NONE, outcomes: NONE, real: new Map()})}, 110, 4);
    assert.equal(card.flat().find((s) => s.text === num)?.color, want, `card ${num}`);
  }
});
