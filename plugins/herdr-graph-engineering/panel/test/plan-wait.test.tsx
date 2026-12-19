// A plan that waits for the user (lane.sh plan): NEEDS YOU shows its Approve, Decline, Steer and Fix
// buttons and an [open plan] link that opens the plan's HTML view in the browser, with no report file
// listed. approve and decline send at once; steer and fix open the answer popup for the text.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {planHtml} from '../src/model/approval.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {choiceRowButtons} from '../src/model/targets-cells.js';
import type {Lane, Question, ViewSnapshot} from '../src/model/types.js';
import type {Intent} from '../src/state/intent.js';
import {INITIAL as FOLDED, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';

const INITIAL: PanelState = {...FOLDED, needsOpen: true};
const HTML = '/scratch/credits-plan.html';
const MD = '/scratch/pw-plan-r2.md';
const OPTIONS = ['approve', 'decline', 'steer', 'fix'];
const planQ = (ref: string): Question => ({id: 3, node: '', kind: 'human', asked_at: null, title: 'Plan r1 waits for you: credits-plan.html',
  text: `Plan waits.\nOpen: file://${ref}`, waits: true, purpose: 'plan-approval', approval_ok: true, ref, options: OPTIONS});
const base = FIXTURE.lanes[0] as Lane;
const laneOf = (ref: string): Lane => ({...base, lane: 'pw', section: 'needs', root: '/repo', nodes: [], questions: [planQ(ref)], question: 'Plan'});

function ctxOf(lane: Lane): (s: PanelState) => Context {
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: [lane]};
  // no report file is listed: the link must not need one
  return (s) => ({rows: buildRows(snap, {flipped: s.flipped, allClosed: false, filter: '', width: 118}),
    lanes: new Map([[laneKey(lane), lane]]), listHeight: 30, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(120, 30, s.mode), columns: 120, real: new Map()});
}
const choices = (rows: readonly Row[]) => rows.filter((r): r is Extract<Row, {kind: 'choices'}> => r.kind === 'choices');
const buttonsOf = (lane: Lane) => {
  const c = ctxOf(lane)(INITIAL);
  return choices(c.rows).flatMap((r) => choiceRowButtons(lane, r, 118, new Map(), new Map()));
};
function run(lane: Lane, intents: Intent[]): [PanelState, Effect | null] {
  const ctx = ctxOf(lane);
  let s = INITIAL; let e: Effect | null = null;
  for (const i of intents) { const [n, x] = update(s, i, ctx(s)); s = n; e = x ?? e; }
  return [s, e];
}

test('NEEDS YOU: a waiting plan shows [open plan], then approve, decline, steer and fix: [open HTML] link', () => {
  const lane = laneOf(HTML);
  const c = ctxOf(lane)(INITIAL);
  assert.ok(c.rows.some((r) => r.kind === 'title' && r.text.includes('Plan r1 waits for you')), 'its title is in NEEDS YOU');
  assert.deepEqual(buttonsOf(lane).map((b) => b.text), ['[open plan]', '[approve]', '[decline]', '[steer]', '[fix]']);
});

test('[open plan] opens the plan HTML in the browser, with no report file listed', () => {
  const html = buttonsOf(laneOf(HTML)).find((b) => b.text === '[open plan]');
  assert.deepEqual(html?.intent, {type: 'openPlan', path: HTML, view: 'html'});
  const [, e] = run(laneOf(HTML), [html?.intent as Intent]);
  assert.deepEqual(e?.type === 'openUrl' ? e.url : null, HTML);
  const md = buttonsOf(laneOf(MD)).find((b) => b.text === '[open plan]');
  assert.deepEqual(md?.intent, {type: 'openPlan', path: '/scratch/pw-plan-r2.html', view: 'html'}, 'a Markdown plan opens its HTML view');
  assert.equal(planHtml(HTML), HTML, 'an HTML plan is its own HTML view');
});

test('Approve and Decline send at once; Steer and Fix open the answer popup for the text', () => {
  const lane = laneOf(HTML);
  for (const label of ['approve', 'decline']) {
    const [, e] = run(lane, [{type: 'choose', key: laneKey(lane), id: 3, label}]);
    assert.deepEqual(e?.type === 'sendAnswer' ? [e.ref.kind === 'question' ? e.ref.id : null, e.text] : null, [3, label]);
  }
  for (const label of ['steer', 'fix']) {
    const [s, e] = run(lane, [{type: 'choose', key: laneKey(lane), id: 3, label}]);
    assert.equal(e, null, label);
    assert.equal(s.popup?.kind === 'answer' ? s.popup.draft : null, `${label}: `);
    const [, sent] = run(lane, [{type: 'choose', key: laneKey(lane), id: 3, label}, {type: 'text', text: 'use the queue'}, {type: 'submit'}]);
    assert.equal(sent?.type === 'sendAnswer' ? sent.text : null, `${label}: use the queue`);
  }
});

test('a new revision replaces the item; an answered or withdrawn plan leaves NEEDS YOU', () => {
  const r2: Lane = {...laneOf(MD), questions: [{...planQ(MD), id: 4, title: 'Plan r2 waits for you: pw-plan-r2.md'}]};
  const rows = ctxOf(r2)(INITIAL).rows;
  assert.deepEqual(choices(rows).map((r) => r.qid), [4], 'only the open revision has buttons');
  assert.ok(rows.some((r) => r.kind === 'title' && r.text.includes('Plan r2')));
  const cleared: Lane = {...r2, section: 'working', questions: [], question: ''};
  assert.equal(choices(ctxOf(cleared)(INITIAL).rows).length, 0);
});
