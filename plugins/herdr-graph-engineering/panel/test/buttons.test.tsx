// Every button says the truth: a bright one does something, a grey one does nothing now and a press
// says why; one style on the card, the details, the popups, the list and the status line.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {buttonOff, buttonTone} from '../src/model/button-state.js';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {cardLines, fitButtons} from '../src/model/next-move-cells.js';
import {moveButtons, moves, type Move} from '../src/model/next-move.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {actionList, popupButtons} from '../src/model/targets.js';
import {statusParts} from '../src/model/targets-cells.js';
import type {GraphNode, Lane, LiveAsk, OrchestratorNeed, PullRequest, Question, ViewSnapshot} from '../src/model/types.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as START, update, type PanelState} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import {ButtonText} from '../src/ui/ButtonText.js';
import {StartButton} from '../src/ui/StartButton.js';
import {NO_COLOR, theme} from '../src/ui/theme.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const mk = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, section, owner: 'head', questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null, ...extra,
});
const agent = (kind: string, live = 'idle'): GraphNode => ({...(base.nodes[0] as GraphNode), node: 'impl', status: 'running', agent: `${kind}-a-impl`, live});
const ask = (kind: string): LiveAsk => ({node: 'impl', agent: `${kind}-a-impl`, text: 'Which port?', gen: 'g1'}) as LiveAsk;
const q = (id: number): Question => ({id, node: 'plan', kind: 'decision', asked_at: '2026-12-11T09:50:00Z', title: `Question ${id}`, text: `Question ${id} text`});
const PR: PullRequest = {number: 7, url: 'https://example.com/pull/7', state: 'OPEN', isDraft: true, reviewDecision: '', mergedAt: null, checks: null};
const snapOf = (lanes: Lane[], needs: OrchestratorNeed[] = []): ViewSnapshot => ({...FIXTURE, needs, lanes});
const ctxFor = (state: PanelState, snap: ViewSnapshot, columns = 110) => contextFor(state, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: 40,
  listWidth: splitWidth(columns).list, rowsFor: createRowsCache()});
const NO_MARKS = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};
/** The buttons of the card's button line with their tones: "[answer]:on [focus]:off". */
const golden = (snap: ViewSnapshot, width = 110, state = INITIAL): string => {
  const ctx = ctxFor(state, snap, width);
  return (ctx.card.lines.at(-2) ?? []).filter((s) => s.intent).map((s) => `${s.text}:${s.tone}`).join(' ');
};

test('an agent that asks has a bright [answer] first: each section, each kind of agent, a live and a recorded ask', () => {
  for (const section of ['needs', 'paused', 'working', 'reviewing', 'landable', 'merged', 'done'] as const) {
    for (const kind of ['claude', 'codex', 'opencode']) {
      for (const extra of [{asks: [ask(kind)]}, {questions: [q(1)]}]) {
        const lane = mk('a', section, {...extra, nodes: [agent(kind, 'blocked')]});
        const name = `${section} ${kind} ${Object.keys(extra)[0]}`;
        const snap = snapOf([lane]);
        assert.match(golden(snap), /^\[answer\]:on /, name);
        const details = actionList(lane, false, new Map(), new Map()).find((b) => b.text === '[a answer]');
        assert.deepEqual([details?.text, details?.off], ['[a answer]', undefined], `${name}: the details`);
        const m = moves(snap, '')[0] as Move;
        assert.equal(update(INITIAL, {type: 'card', move: m.ref, act: 'answer'}, ctxFor(INITIAL, snap))[0].popup?.kind, 'answer', `${name}: a press opens the box`);
        const buttons = moveButtons(m, NO_MARKS);
        assert.deepEqual(fitButtons(buttons, 10).map((b) => b.text), ['[answer]'], `${name}: the last one that a narrow card drops`);
        const short = cardLines({moves: [m], index: 0, buttons, now: snap.now, filter: '', working: []}, 80, 1)[0] ?? [];
        assert.ok(short.some((s) => s.text === '[answer]' && s.tone === 'on'), `${name}: the one-line card`);
      }
    }
  }
  assert.equal(moves(snapOf([mk('a', 'closed', {asks: [ask('claude')]})]), '').length, 0, 'not a CLOSED lane');
});

test('golden: the buttons of the card with their tones', () => {
  const need: OrchestratorNeed = {session: 'graph', id: 1, title: 'Reload', text: 'Reload', prompts: ['/x']};
  assert.equal(golden(snapOf([mk('a', 'needs', {questions: [q(1)], nodes: [agent('claude')]})])), '[answer]:on [start]:start [focus]:on [dismiss]:on');
  assert.equal(golden(snapOf([mk('a', 'needs', {questions: [q(1)]})])), '[answer]:on [start]:start [focus]:off [dismiss]:on');
  assert.equal(golden(snapOf([mk('a', 'needs', {questions: [q(1)], owner: ''})])), '[answer]:off [start]:off [focus]:off [dismiss]:on');
  assert.equal(golden(snapOf([mk('a', 'merged', {prs: [PR]})])), '[move to DONE]:on [open PR :on #7:on ]:on [show]:on [dismiss]:on');
  assert.equal(golden(snapOf([mk('a', 'done', {finished: false})])), '[move to CLOSED]:off [show]:on [dismiss]:on');
  assert.equal(golden(snapOf([], [need])), '[send]:start [dismiss]:on');
  const sent = 'prompt:graph:1:0';
  assert.equal(golden(snapOf([], [need]), 110, {...INITIAL, pending: new Map([[sent, 'typePrompt']])} as PanelState), '[send …]:off [dismiss]:on');
  assert.equal(golden(snapOf([], [need]), 110, {...INITIAL, outcomes: new Map([[sent, {ok: false, message: 'waiting: it is busy'}]])} as PanelState), '[waiting]:start [dismiss]:on', 'a press cancels the queued prompt');
});

test('each button of the card: a grey one sends nothing and says why, a bright one does something', () => {
  const lanes = [
    mk('q', 'needs', {questions: [q(1)], nodes: [agent('claude')]}), mk('lost', 'needs', {questions: [q(2)], owner: ''}), mk('live', 'paused', {asks: [ask('codex')]}),
    mk('why', 'needs', {question: 'stuck', manual: true}), mk('m', 'merged', {prs: [PR]}), mk('m2', 'merged', {owner: ''}), mk('d', 'done', {finished: true}), mk('d2', 'done', {finished: false}),
    mk('f', 'working', {nodes: [{...agent('claude', ''), status: 'failed'}]}),
  ];
  const snap = snapOf(lanes);
  const ctx = ctxFor(INITIAL, snap);
  let off = 0;
  for (const m of moves(snap, '')) {
    for (const b of moveButtons(m, NO_MARKS)) {
      const [next, effect] = update(INITIAL, {type: 'card', move: m.ref, act: b.act}, ctx);
      const name = `${m.name} ${b.text}`;
      if (b.off) {
        off++;
        assert.deepEqual([next.message, effect, next.popup, next.cardArmed, next.mode], [b.off, null, null, null, INITIAL.mode], name);
      } else assert.ok(effect || next.popup || next.cardArmed || next.mode !== INITIAL.mode, `${name} does something: ${next.message}`);
    }
  }
  assert.ok(off >= 6, `${off} grey buttons tested`);
});

test('[focus] with no live agent: f says so on the list too, and sends nothing', () => {
  const lane = mk('a', 'needs', {questions: [q(1)]});
  const s: PanelState = {...INITIAL, needsOpen: true, cursorId: `L${laneKey(lane)}`};
  const [next, effect] = update(s, {type: 'goTo'}, ctxFor(s, snapOf([lane])));
  assert.deepEqual([next.message, effect], ['no live agent in a to focus', null]);
});

test('[focus] with an agent that Herdr does not show by its name: the footer names it and says what to do', () => {
  const says = (nodes: GraphNode[]): string => buttonOff({act: 'focus', lane: mk('a', 'working', {nodes})});
  const lost = (name: string): string => `no agent named ${name} is live in Herdr; if it still runs, it lost its name: herdr agent list shows its pane id, then run herdr agent rename <pane id> ${name}`;
  const gone = agent('claude', '');
  const lane = mk('a', 'working', {nodes: [gone]});
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(lane)}`};
  const [next, effect] = update(s, {type: 'goTo'}, ctxFor(s, snapOf([lane])));
  assert.deepEqual([next.message, effect], [lost('claude-a-impl'), null]);
  const old = {...gone, node: 'plan', agent: 'claude-a-plan', status: 'done'} as GraphNode;
  assert.equal(says([gone, old]), lost('claude-a-impl'), 'the one that runs, before a finished one');
  assert.equal(says([old, {...gone, status: 'done'}]), lost('claude-a-impl'), 'all finished: the last one');
  assert.equal(says([{...gone, agent: ''}]), 'no live agent in a to focus', 'no agent recorded: nothing to name');
  assert.equal(says([gone, agent('codex')]), '', 'another agent of the lane is live');
});

test('[‹][›] are grey while the card has one item', () => {
  const step = (lanes: Lane[]): (string | undefined)[] => (ctxFor(INITIAL, snapOf(lanes)).card.lines[0] ?? []).filter((s) => /^\[[‹›]\]$/.test(s.text)).map((s) => s.tone);
  const one = mk('a', 'needs', {questions: [q(1)]});
  assert.deepEqual(step([one]), ['off', 'off']);
  assert.deepEqual(step([one, mk('b', 'needs', {questions: [q(2)]})]), ['on', 'on']);
});

test('[Enter send] is grey while nothing is typed; the status line greys the keys that find nothing', () => {
  const popup = (draft: string) => popupButtons({kind: 'answer', key: 'k', ref: {kind: 'question', id: 1}, draft, scroll: 0}).map((b) => b.off);
  assert.deepEqual([popup(' '), popup('yes')], [['type an answer first', undefined], [undefined, undefined]]);
  const chips = (state: PanelState, lanes: Lane[]): string[] => {
    const off = ctxFor(state, snapOf(lanes)).chipsOff;
    return statusParts({needs: 0, alertsOrMore: false, filter: '', filterEditing: false, writtenAt: FIXTURE.writtenAt, facts: '', off}).filter((p) => p.off).map((p) => p.text.trim());
  };
  assert.deepEqual(chips(INITIAL, [mk('a', 'paused')]), ['[n next]', '[e]', '[d]']);
  assert.deepEqual(chips(INITIAL, [mk('a', 'needs', {questions: [q(1)]}), mk('b', 'done')]), ['[b]', '[e]']);
  assert.deepEqual(chips({...INITIAL, screen: 'standup'}, [mk('a', 'paused')]), ['[/ filter]', '[n next]', '[b]', '[e]', '[d]'], 'the standup screen takes none of them');
});

test('one style: blue works, grey does nothing now, green and red are the mark of the last press', {skip: NO_COLOR}, () => {
  const look = (text: string, off = false) => { const p = ButtonText({text, off}).props as {color?: string; backgroundColor?: string}; return [p.color, p.backgroundColor]; };
  assert.deepEqual(look('[focus]'), [theme.blue, undefined]);
  assert.deepEqual(look('[focus]', true), [theme.grey, undefined]);
  assert.deepEqual(look('[focus …]'), [theme.grey, undefined], 'a second press while it runs does nothing');
  assert.deepEqual(look('[focus ✓]'), [theme.green, undefined]);
  assert.deepEqual(look('[focus ✗]'), [theme.red, undefined]);
  assert.deepEqual(look('[confirm?]'), [theme.startFg, theme.red]);
  const start = StartButton({text: '[start]', off: true}).props as {color?: string; backgroundColor?: string};
  assert.deepEqual([start.color, start.backgroundColor], [theme.grey, undefined]);
  assert.equal(buttonTone('[start]', false, true), 'start');
  assert.equal(buttonOff({act: 'focus', lane: null}), 'no lane agent for this one');
  assert.ok(render(<ButtonText text="[focus]" />).lastFrame()?.includes('[focus]'));
});
