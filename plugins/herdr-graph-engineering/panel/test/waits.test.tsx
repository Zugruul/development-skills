// Fix H: a question AFK decides, a cleanup question, a close question and the advice wait for
// nobody: no NEEDS YOU title row, no [x], not a candidate of a, not the oldest ask.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey, waitsForUser} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import {panelLayout} from '../src/model/layout.js';
import type {Lane, Question, ViewSnapshot} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL, NO_EXTENT, update, type Context} from '../src/state/update.js';

const q = (id: number, kind: string, extra: Partial<Question> = {}): Question =>
  ({id, node: 'approve', kind, asked_at: '2026-11-30T21:00:00Z', title: `q${id} ${kind}`, text: `Question ${id} (${kind})?`, ...extra});

const base = FIXTURE.lanes[0] as Lane;
const lane: Lane = {...base, questions: [q(3, 'human', {afk: true}), q(4, 'cleanup'), q(5, 'human'), q(6, 'close'), q(7, 'advice')], question: 'Question 5 (human)?'};
const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: [lane]};

test('waitsForUser: not afk, and not close, advice or cleanup (the rule of view.sh)', () => {
  assert.deepEqual(lane.questions.filter(waitsForUser).map((x) => x.id), [5]);
});

test('parse-view keeps the afk mark of a question', () => {
  const [l] = parseView(JSON.stringify([{lane: 'a', repo: '/r', root: '/r', section: 'needs', questions: [q(3, 'human', {afk: true}), q(5, 'human')]}])).lanes;
  assert.deepEqual(l?.questions.map((x) => x.afk === true), [true, false]);
});

test('NEEDS YOU shows one title row with one [x] for the one question that waits for the user', () => {
  const titles = buildRows(snap, {flipped: new Set(), allClosed: false, filter: '', width: 70}).filter((r) => r.kind === 'title');
  assert.deepEqual(titles.map((r) => r.kind === 'title' && r.dismiss.kind === 'question' ? r.dismiss.id : null), [5]);
});

test('a on the lane opens the answer for the human question at once', () => {
  const rows = buildRows(snap, {flipped: new Set(), allClosed: false, filter: '', width: 70});
  const ctx: Context = {rows, lanes: new Map([[laneKey(lane), lane]]), listHeight: 30, detail: NO_EXTENT, popup: NO_EXTENT, layout: panelLayout(72, 30, 'list')};
  const [s] = update({...INITIAL, cursorId: `L${laneKey(lane)}`}, {type: 'answer'}, ctx);
  assert.equal(s.popup?.kind, 'answer');
});
