// Pure model: derive.ts and rows.ts. No Ink, no terminal.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {chainText, duration, gateBar, prLabel, wrap} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, isSelectable} from '../src/model/rows.js';

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 60};

test('duration gives minutes, then hours with padded minutes', () => {
  assert.equal(duration('2026-11-30T21:00:00Z', '2026-11-30T21:45:00Z'), '45m');
  assert.equal(duration('2026-11-30T19:47:00Z', '2026-11-30T21:50:00Z'), '2h 03m');
  assert.equal(duration(null, '2026-11-30T21:50:00Z'), '', 'an unknown start gives no time');
});

test('chainText shows marks, times and gate progress', () => {
  const lane = FIXTURE.lanes.find((l) => l.lane === 'rate-limit');
  assert.ok(lane, 'the fixture has rate-limit');
  assert.equal(chainText(lane, FIXTURE.now), 'impl ✓ 40m → tests ⟳ 45m 212/340 → review · → land ·');
});

test('prLabel names draft, review and checks', () => {
  const [p] = FIXTURE.lanes.find((l) => l.lane === 'review-pr-790')?.prs ?? [];
  assert.ok(p);
  assert.equal(prLabel(p), '#790 · open · review required · checks pass');
});

test('prLabel names each check of the facts cache list, not [object Object]', () => {
  const [base] = FIXTURE.lanes.find((l) => l.lane === 'review-pr-790')?.prs ?? [];
  assert.ok(base);
  const p = {...base, state: 'MERGED' as const, checks: [
    {__typename: 'CheckRun', name: 'tests', status: 'COMPLETED', conclusion: 'SUCCESS'},
    {__typename: 'StatusContext', context: 'ci/lint', state: 'PENDING'},
  ]};
  assert.equal(prLabel(p), '#790 · merged · checks tests success, ci/lint pending');
});

test('gateBar fills width cells and shows a failure with at least one cell', () => {
  const b = gateBar(212, 3, 340, 20);
  assert.equal(b.ok.length + b.bad.length + b.rest.length, 20);
  assert.equal(b.bad.length, 1, 'three failures of 340 still show');
});

test('wrap keeps lines within width and cuts a long word', () => {
  for (const l of wrap('a '.repeat(40) + 'x'.repeat(30), 12)) assert.ok(l.length <= 12, `"${l}" is too long`);
});

test('buildRows orders sections as the engine does and starts with NEEDS YOU', () => {
  const headers = buildRows(FIXTURE, OPT).filter((r) => r.kind === 'header').map((r) => r.kind === 'header' && r.section);
  assert.deepEqual(headers, ['needs', 'paused', 'planning', 'working', 'reviewing', 'landable', 'merged', 'done', 'closed']);
});

test('CLOSED shows five lanes, then "… n more"; allClosed shows every one', () => {
  const closedLanes = (all: boolean): number =>
    buildRows(FIXTURE, {...OPT, allClosed: all}).filter((r) => r.kind === 'lane' && r.lane.section === 'closed').length;
  assert.equal(closedLanes(false), 5);
  assert.equal(closedLanes(true), 7);
  assert.ok(buildRows(FIXTURE, OPT).some((r) => r.kind === 'more' && r.hidden === 2));
});

test('the filter keeps matching lanes and hides the orchestrator needs', () => {
  const rows = buildRows(FIXTURE, {...OPT, filter: 'rate'});
  assert.deepEqual(rows.filter((r) => r.kind === 'lane').map((r) => r.kind === 'lane' && r.lane.lane), ['rate-limit']);
  assert.ok(!rows.some((r) => r.kind === 'orch'));
});

test('row ids are unique, so React keys and the cursor are stable', () => {
  const ids = buildRows(FIXTURE, {...OPT, allClosed: true}).map((r) => r.id);
  assert.equal(new Set(ids).size, ids.length);
});

test('headers and gaps are not selectable', () => {
  for (const r of buildRows(FIXTURE, OPT)) {
    if (r.kind === 'header' || r.kind === 'gap') assert.equal(isSelectable(r), false);
  }
});
