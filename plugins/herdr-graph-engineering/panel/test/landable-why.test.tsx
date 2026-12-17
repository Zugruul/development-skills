// A LANDABLE lane that has not merged says why in one line, "waiting: <step>: <reason>", from the
// engine's next step (view.json next_step), else the merge check's reason (waiting_merge): under the
// lane in the list, and near the top of the graph tab (tall and wide map), cut to the width.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {waitingText} from '../src/model/flow.js';
import {mapLines} from '../src/model/flow-cells.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {laneKey} from '../src/model/derive.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';

const NOW = '2026-12-01T00:00:00Z';
const BASE = FIXTURE.lanes.find((l) => l.lane === 'i18n-dates') as Lane;
const CI: Lane = {...BASE, next_step: {station: 'ci', kind: 'post', waits_for: '12 running'}};

const rowTexts = (lane: Lane, width = 100): string[] =>
  buildRows({lanes: [lane], needs: [], writtenAt: NOW, now: NOW}, {flipped: new Set([laneKey(lane)]), allClosed: false, filter: '', width})
    .map((r) => ('text' in r ? r.text : ''));

test('waitingText: the engine next step of a LANDABLE lane, its post-PR step by its map name', () => {
  assert.equal(waitingText(CI), 'waiting: CI: 12 running');
  assert.equal(waitingText({...BASE, next_step: {station: 'queue', kind: 'post', waits_for: 'place 2/4'}}), 'waiting: queue: place 2/4');
  assert.equal(waitingText({...BASE, next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}}), 'waiting: merge: you: auto-merge is off');
});

test('waitingText: no next step falls back to the merge check reason; nothing known gives ""', () => {
  assert.equal(waitingText({...BASE, next_step: null, waiting_merge: 'the pull request is a draft'}), 'waiting: the pull request is a draft');
  assert.equal(waitingText({...BASE, next_step: null, waiting_merge: ''}), '');
});

test('waitingText: only a LANDABLE lane says it', () => {
  assert.equal(waitingText({...CI, section: 'working'}), '');
  assert.equal(waitingText({...CI, section: 'merged'}), '');
});

test('list: one waiting line under a LANDABLE lane, cut to the panel width', () => {
  assert.ok(rowTexts(CI).includes('waiting: CI: 12 running'), rowTexts(CI).join('\n'));
  const long: Lane = {...BASE, next_step: {station: 'merge', kind: 'post', waits_for: 'x'.repeat(200)}};
  const lines = rowTexts(long, 40).filter((t) => t.startsWith('waiting: '));
  assert.equal(lines.length, 1);
  assert.ok(lines[0]!.length <= 40, lines[0]);
  assert.ok(!rowTexts({...CI, section: 'working'}).some((t) => t.startsWith('waiting: ')));
});

test('graph tab: the waiting line sits right after "next", in the tall and the wide map', () => {
  for (const layout of ['tall', 'wide'] as const) {
    const lines = mapLines(CI, NOW, 120, 60, -1, layout).map(lineText);
    const at = lines.findIndex((t) => t.trim() === 'waiting: CI: 12 running');
    assert.ok(at > 0, `${layout}:\n${lines.join('\n')}`);
    assert.match(lines[at - 1]!, /next/i, layout);
  }
});
