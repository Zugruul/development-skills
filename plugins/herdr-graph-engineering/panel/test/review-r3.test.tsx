// Review round 3 of PR 1 (panel-ux-impl-review-r3.md): ONE list of open requests per lane
// (model/requests.ts) that display, the live marker, answer, dismiss and [start] all read; and an
// action bar that fits the real detail width, scrolling when even its keys do not fit.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {addressedKey, applyAddressed} from '../src/model/addressed.js';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {panelLayout} from '../src/model/layout.js';
import {askGen, openRequests, refKey, type AnswerRef, type RequestRef} from '../src/model/requests.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {itemButtons, laneBadges} from '../src/model/targets.js';
import {actionButtons, laneHeadStart, targetAt} from '../src/model/targets-cells.js';
import type {Lane, LiveAsk, Question, ViewSnapshot} from '../src/model/types.js';
import {answerPrompt} from '../src/source/effects.js';
import {INITIAL, NO_EXTENT, settle, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'checkout-retry') as Lane;
const NOW = Date.parse(FIXTURE.now);
const QTEXT = ['Retry or fail the capture?', 'Staging or production?'];
const ATEXT = ['Which port should I use?', 'May I delete the old flag?'];

function makeLane(recorded: number, live: number, where: 'same' | 'other'): Lane {
  const questions: Question[] = Array.from({length: recorded}, (_, i) => ({id: 7 + i, node: 'impl', kind: 'decision', asked_at: '2026-11-30T21:31:00Z', title: QTEXT[i] ?? '', text: QTEXT[i] ?? ''}));
  const asks: LiveAsk[] = Array.from({length: live}, (_, i) => (where === 'same'
    ? {node: 'impl', agent: `claude-impl-${i}`, text: ATEXT[i] ?? ''}
    : {node: ['tests', 'review'][i] ?? 'x', agent: `claude-${['tests', 'review'][i]}`, text: ATEXT[i] ?? ''}));
  return {...base, section: 'needs', base_section: 'working', manual: false, attention: [], questions, asks,
    question: questions.length ? questions.map((x) => x.text).join(' | ') : asks.map((a) => `${a.node} (${a.agent}) asks: ${a.text}`).join('; '),
    question_live: questions.length === 0 && asks.length > 0,
    nodes: base.nodes.map((n) => ({...n, status: n.node === 'impl' && questions.length ? 'blocked' : n.status === 'blocked' ? 'waiting' : n.status, live: ''}))};
}

function ctxOf(snap: ViewSnapshot, state: PanelState = INITIAL): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 118});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 60, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(120, 60, state.mode), needs: snap.needs, now: snap.now};
}
const snapOf = (l: Lane): ViewSnapshot => ({...FIXTURE, needs: [], lanes: [l]});
const titleRows = (rows: readonly Row[]): Extract<Row, {kind: 'title'}>[] => rows.filter((r): r is Extract<Row, {kind: 'title'}> => r.kind === 'title');
const textOf = (l: Lane, ref: RequestRef): string => (ref.kind === 'question' ? QTEXT[ref.id - 7] : ATEXT[l.asks?.findIndex((a) => ref.kind === 'live' && a.node === ref.node && a.agent === ref.agent) ?? -1]) ?? '?';

const CASES = [0, 1, 2].flatMap((r) => [0, 1, 2].flatMap((v) => (v === 0 ? [{r, v, where: 'same' as const}] : [{r, v, where: 'same' as const}, {r, v, where: 'other' as const}])));

for (const {r, v, where} of CASES) {
  test(`requests: ${r} recorded x ${v} live (${where} node): list, rows, marker, start and every answer`, () => {
    const l = makeLane(r, v, where);
    const reqs = openRequests(l);
    // the one list: every recorded question, then every live ask, each with its identity
    assert.deepEqual(reqs.map((x) => refKey(x.ref)), [
      ...Array.from({length: r}, (_, i) => `question:${7 + i}`),
      ...(l.asks ?? []).map((a) => `live:${a.node}:${a.agent}:${askGen(a)}`),
    ]);
    const snap = snapOf(l);
    const ctx = ctxOf(snap);
    const titles = titleRows(ctx.rows);
    assert.deepEqual(titles.map((t) => (t.ref ? refKey(t.ref) : 'none')), reqs.map((x) => refKey(x.ref)), 'one title row per request');
    // the live marker reads the list
    assert.equal(laneBadges(l).includes('asks'), v > 0, 'the asks badge');
    // dismiss: [x] only where a command can remove it (a recorded question)
    for (const t of titles) {
      assert.deepEqual(itemButtons(t, new Map(), new Map()).map((b) => b.text), t.ref?.kind === 'question' ? ['[start]', '[x]'] : ['[start]']);
    }
    // the graph tab shows every request
    const detail = detailLines(l, 'graph', FIXTURE.now, 100).map(lineText).join('\n');
    for (const x of reqs) assert.ok(detail.includes(textOf(l, x.ref)), `detail shows ${textOf(l, x.ref)}`);
    // the lane head carries [start] only when no request row does
    assert.equal(laneHeadStart(l, 100, new Map(), new Map()) !== null, reqs.length === 0);
    if (reqs.length === 0) {
      const head = ctx.rows.find((x) => x.kind === 'lane');
      const [, e] = update({...INITIAL, cursorId: head?.id ?? null}, {type: 'start'}, ctx);
      assert.equal(e?.type === 'startItem' ? e.item.kind : null, 'lane-needs');
    }
    // the picker of a: every request
    const head = ctx.rows.find((x) => x.kind === 'lane');
    const [picked] = update({...INITIAL, cursorId: head?.id ?? null}, {type: 'answer'}, ctx);
    if (reqs.length > 1) assert.deepEqual(picked.popup?.kind === 'pick' ? picked.popup.refs.map(refKey) : null, reqs.map((x) => refKey(x.ref)));
    for (const t of titles) {
      const ref = t.ref as AnswerRef;
      const mine = textOf(l, ref);
      const others = reqs.filter((x) => refKey(x.ref) !== refKey(ref)).map((x) => textOf(l, x.ref));
      // [start] of this request: its own kind, identity and text only
      const [, s] = update({...INITIAL, cursorId: t.id}, {type: 'start'}, ctx);
      assert.equal(s?.type, 'startItem');
      if (s?.type !== 'startItem') continue;
      assert.equal(s.item.kind, ref.kind === 'question' ? 'lane-question' : 'live-ask');
      assert.match(s.message, ref.kind === 'question' ? new RegExp(`^id: ${ref.id}$`, 'm') : new RegExp(`^id: node ${ref.kind === 'live' ? ref.node : ''}, agent ${ref.kind === 'live' ? ref.agent : ''}, ask ${ref.kind === 'live' ? ref.gen : ''}$`, 'm'));
      assert.ok(s.message.includes(mine), `start of ${refKey(ref)} carries its text`);
      for (const o of others) assert.ok(!s.message.split('<<<')[1]?.includes(o), `start of ${refKey(ref)} carries no other text (${o})`);
      // answer this request: the popup, the effect and the prompt name it
      const [opened] = update({...INITIAL, cursorId: t.id}, {type: 'answer'}, ctx);
      assert.equal(opened.popup?.kind === 'answer' ? refKey(opened.popup.ref) : null, refKey(ref));
      const [, send] = update({...opened, popup: opened.popup?.kind === 'answer' ? {...opened.popup, draft: 'yes'} : null}, {type: 'submit'}, ctx);
      assert.equal(send?.type === 'sendAnswer' ? refKey(send.ref) : null, refKey(ref));
      const prompt = answerPrompt(l, ref, mine, 'yes');
      assert.ok(prompt.includes(ref.kind === 'question' ? `question ${ref.id}` : `${ref.kind === 'live' ? ref.agent : ''}`), prompt);
      for (const o of others) assert.ok(!prompt.includes(o), `the prompt of ${refKey(ref)} names no other request`);
      // after it exits 0: only this request goes; the others stay, and the lane stays in NEEDS YOU while any remain
      const after = settle(INITIAL, send as Effect, {ok: true, message: 'sent'}, NOW);
      assert.ok(after.addressed.has(addressedKey(send as Effect) ?? '-'));
      const shown = applyAddressed(snap, after.addressed, NOW).lanes[0] as Lane;
      assert.deepEqual(openRequests(shown).map((x) => refKey(x.ref)), reqs.filter((x) => refKey(x.ref) !== refKey(ref)).map((x) => refKey(x.ref)));
      assert.equal(shown.section, reqs.length > 1 ? 'needs' : 'working');
      assert.equal(laneBadges(shown).includes('asks'), openRequests(shown).some((x) => x.ref.kind === 'live'));
      const rowsAfter = ctxOf(snapOf(shown)).rows.map((x) => ('text' in x ? x.text : 'title' in x ? x.title : '')).join('\n');
      assert.ok(!rowsAfter.includes(mine), `${mine} is gone from the list`);
      for (const o of others) assert.ok(rowsAfter.includes(o), `${o} stays in the list`);
    }
  });
}

test('the action bar fits the real detail width from 8 to 120 pane columns with every mark, key and word; whole buttons drop', () => {
  const l: Lane = {...base, section: 'done', questions: [{id: 7, node: 'impl', kind: 'decision', asked_at: null, title: 'Q?', text: 'Q?'}], asks: [],
    prs: FIXTURE.lanes.flatMap((x) => x.prs).slice(0, 1)};
  const k = laneKey(l);
  const pending = new Map<string, Effect['type']>([[`answer:${k}:question:7`, 'sendAnswer'], [`focus:${k}`, 'focusAgent']]);
  const outcomes = new Map([[`open:${l.prs[0]?.url ?? ''}`, {ok: false, message: 'x'}], [`close:${k}`, {ok: true, message: 'y'}]]);
  const want = ['answer', 'goTo', 'openPr', 'close', 'zoom'];
  for (let columns = 8; columns <= 120; columns += 1) {
    const state: PanelState = {...INITIAL, mode: 'detail', cursorId: `L${k}`, pending, outcomes};
    const layout = panelLayout(columns, 30, 'detail');
    const d = layout.detail;
    assert.ok(d, `a detail at ${columns}`);
    const buttons = actionButtons(l, d.left === 0, pending, outcomes, d.width);
    const cells = buttons.reduce((n, b) => n + b.text.length, 0) + Math.max(0, buttons.length - 1);
    assert.ok(cells <= d.width, `${columns} columns (detail ${d.width}): "${buttons.map((b) => b.text).join(' ')}" is ${cells}`);
    const order = want.filter((t) => t !== 'zoom' || d.left === 0);
    assert.deepEqual(buttons.map((b) => b.intent.type), order.slice(0, buttons.length), `${columns} columns: whole buttons drop from the right`);
    let x = d.left;
    for (const b of buttons) {
      assert.match(b.text, /^\[\S+ \S/, `${columns} columns: key and word on ${b.text}`);
      const hit = targetAt(state, {layout, lane: l}, d.top + d.height - 1, x);
      assert.equal(hit?.intent.type, b.intent.type, `${columns}: a click on ${b.text}`);
      x += b.text.length + 1;
    }
    if (d.width >= 80) assert.deepEqual(buttons.map((b) => b.intent.type), order, `${columns} columns: every action fits`);
  }
});
