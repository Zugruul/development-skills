// The next move card shows the item's number (moveId) under the pager, right of the Reason's first line:
// "#610" for a session need, "#1" for a lane question, dim, its last character in the column of the pager's "]".
// The Reason wraps in a box left of the pager's column, so no row is left empty beside the id.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {FIXTURE} from '../src/model/fixture.js';
import {moveId, moves, type Move} from '../src/model/next-move.js';
import {cardLines, cardRows, idColumn, reasonRows} from '../src/model/next-move-cells.js';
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
  const rows = cardRows(INITIAL, 40, true, false, reasonRows(m, undefined, [], width, 40, ms.length));
  return cardLines({moves: ms, index, buttons: [], now: FIXTURE.now, filter: '', working: []}, width, rows).map((l) => l.map((s) => s.text));
};

test('the id: #<need id> for a session need, #<question id> for a lane question, none for a lane move', () => {
  const ms = movesOf([need(610)], [lane('checkout-retry', [q(1)])]);
  assert.deepEqual(ms.map(moveId).filter((x) => x !== null), ['#610', '#1']);
  assert.equal(moveId({...(ms[0] as Move), ref: {kind: 'lane', key: 'x'}}), null);
});

test('the id sits under the pager beside the Reason, right-aligned to its ], dim, for ids of 1, 3 and 5 digits at widths 60, 80, 100 and 160', () => {
  const long = (id: number): OrchestratorNeed => ({...need(id), text: Array.from({length: 40}, (_, i) => `word${i}`).join(' ')});
  for (const id of [7, 610, 66666]) {
    for (const width of [60, 80, 100, 160]) {
      for (const ms of [movesOf([need(id)], []), movesOf([long(id), need(2), need(3)], [])]) {
        const lines = draw(ms, 0, width);
        const head = lines[0]?.join('') ?? '';
        const row = lines[1]?.join('') ?? '';
        const pager = `1 of ${ms.length} [‹][›]`;
        assert.ok(head.endsWith(pager), `line 1 ends with the pager: ${head}`);
        assert.equal(head.length, width, `line 1 fills the card (${id} at ${width})`);
        assert.equal(row.length, width, `the id row is as wide as line 1 (${id} at ${width})`);
        assert.match(row, new RegExp(`^▌ Reason: .* +#${id}$`), `the Reason and the id share the row under line 1: "${row}"`);
        // the Reason box ends left of the pager's column, with at least 1 column of gap, on every line
        const col = idColumn(width, ms.length, `#${id}`);
        assert.ok(col >= pager.length, `the right column holds the pager (${col})`);
        const box = width - col - 1;
        for (const line of lines.slice(1).filter((l) => /^▌ (?!\[)/.test(l.join('')))) {
          const text = line.join('').replace(/ +#\d+$/, '').trimEnd();
          assert.ok(text.length <= box, `the Reason stays in its box (${text.length} <= ${box} at ${width}): "${text}"`);
        }
        const segs = cardLines({moves: ms, index: 0, buttons: [], now: FIXTURE.now, filter: '', working: []}, width, cardRows(INITIAL, 40, true, false, 1))[1] ?? [];
        assert.equal(segs.at(-1)?.tone, 'dim', 'the id is dim');
        assert.equal(segs.at(-1)?.text, `#${id}`);
      }
    }
  }
});

test('paging with [‹][›] changes the id and keeps the Reason box: a session need, then a lane question', () => {
  const ms = movesOf([need(610)], [lane('checkout-retry', [q(1)])]);
  assert.equal(ms.length, 2);
  assert.match((draw(ms, 0, 80)[1] ?? []).join(''), /^▌ Reason: .* +#610$/);
  assert.match((draw(ms, 1, 80)[1] ?? []).join(''), /^▌ Reason: .* +#1$/);
  assert.equal((draw(ms, 1, 80)[1] ?? []).join('').length, 80);
  assert.equal(idColumn(80, 2, '#610'), idColumn(80, 2, '#1'), 'the right column keeps its width from item to item');
});

test('the id takes no row of its own; a card too narrow for the two boxes draws no id', () => {
  assert.equal(cardRows(INITIAL, 40, true, false, 1), 4);
  assert.equal(cardRows(INITIAL, 21, true, false, 1), 1, 'the one-line card has no id line');
  const ms = movesOf([need(610)], []);
  assert.equal(draw(ms, 0, 80).length, 4, 'line 1, the Reason with the id, the buttons, the rule');
  assert.equal(idColumn(24, 1, '#610'), 0);
  assert.doesNotMatch(draw(ms, 0, 24).join('\n'), /#610/, 'no room for the id beside the Reason');
});
