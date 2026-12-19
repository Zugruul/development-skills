// The next move card shows the item's number (moveId) on its own line under the pager: "#610" for a
// session need, "#1" for a lane question, dim, its last character in the column of the pager's "]".
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {FIXTURE} from '../src/model/fixture.js';
import {moveId, moves, type Move} from '../src/model/next-move.js';
import {cardLines, cardRows} from '../src/model/next-move-cells.js';
import type {Lane, OrchestratorNeed, Question, ViewSnapshot} from '../src/model/types.js';
import {INITIAL} from '../src/state/hit.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const lane = (name: string, questions: Question[]): Lane => ({
  ...base, lane: name, section: 'needs', branch: `feat/${name}`, questions, asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null,
});
const q = (id: number): Question => ({id, node: 'plan', kind: 'decision', asked_at: '2026-12-11T09:50:00Z', title: `Question ${id}`, text: `Question ${id} text`});
const need = (id: number): OrchestratorNeed => ({session: 'graph', id, title: `Need ${id}`, text: `Need ${id} now`, prompts: []});
const movesOf = (needs: OrchestratorNeed[], lanes: Lane[]): readonly Move[] => moves({...FIXTURE, needs, lanes} as ViewSnapshot, '');
/** The card's lines at a width, with the rows the panel gives it (an id line when the move has one). */
const draw = (ms: readonly Move[], index: number, width: number): string[][] => {
  const m = ms[index] as Move;
  const rows = cardRows(INITIAL, 40, true, false, 1, moveId(m) !== null);
  return cardLines({moves: ms, index, buttons: [], now: FIXTURE.now, filter: '', working: []}, width, rows).map((l) => l.map((s) => s.text));
};

test('the id: #<need id> for a session need, #<question id> for a lane question, none for a lane move', () => {
  const ms = movesOf([need(610)], [lane('checkout-retry', [q(1)])]);
  assert.deepEqual(ms.map(moveId).filter((x) => x !== null), ['#610', '#1']);
  assert.equal(moveId({...(ms[0] as Move), ref: {kind: 'lane', key: 'x'}}), null);
});

test('the id line sits under the pager, right-aligned to its ], dim, for ids of 1, 3 and 5 digits at two widths', () => {
  for (const id of [7, 610, 66666]) {
    for (const width of [60, 100]) {
      const ms = movesOf([need(id)], []);
      const lines = draw(ms, 0, width);
      const head = lines[0]?.join('') ?? '';
      const row = lines[1]?.join('') ?? '';
      assert.ok(head.endsWith('[‹][›]'), `line 1 ends with the pager: ${head}`);
      assert.equal(head.length, width, `line 1 fills the card (${id} at ${width})`);
      assert.equal(row.length, width, `the id line is as wide as line 1 (${id} at ${width})`);
      assert.ok(row.endsWith(`#${id}`), `the id ends in the pager's column: "${row}"`);
      assert.match(row, new RegExp(`^▌ +#${id}$`), 'the id is alone on its line');
      assert.match(lines[2]?.join('') ?? '', /^▌ Reason: /, 'the Reason follows the id line');
      const segs = cardLines({moves: ms, index: 0, buttons: [], now: FIXTURE.now, filter: '', working: []}, width, cardRows(INITIAL, 40, true, false, 1, true))[1] ?? [];
      assert.equal(segs.at(-1)?.tone, 'dim', 'the id is dim');
    }
  }
});

test('paging with [‹][›] changes the id: a session need, then a lane question', () => {
  const ms = movesOf([need(610)], [lane('checkout-retry', [q(1)])]);
  assert.equal(ms.length, 2);
  assert.match((draw(ms, 0, 80)[1] ?? []).join(''), /#610$/);
  assert.match((draw(ms, 1, 80)[1] ?? []).join(''), /#1$/);
  assert.equal((draw(ms, 1, 80)[1] ?? []).join('').length, 80);
});

test('a move without a number draws no id line and keeps its rows', () => {
  assert.equal(cardRows(INITIAL, 40, true, false, 1, false), 4);
  assert.equal(cardRows(INITIAL, 40, true, false, 1, true), 5);
  assert.equal(cardRows(INITIAL, 21, true, false, 1, true), 1, 'the one-line card has no id line');
});
