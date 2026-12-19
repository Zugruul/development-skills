// Fix D: every answer names its question. Two open questions on a lane: the answer goes to the
// one the user picked, and the prompt to the orchestrator names its id.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import {panelLayout} from '../src/model/layout.js';
import {answerLines} from '../src/model/popup-lines.js';
import {buildRows, ID_SEP} from '../src/model/rows.js';
import type {Lane, Question, ViewSnapshot} from '../src/model/types.js';
import {answerPrompt} from '../src/source/effects.js';
import type {Intent} from '../src/state/intent.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;

const q = (id: number, title: string, text: string): Question => ({id, node: 'impl', kind: 'decision', asked_at: '2026-11-30T21:00:00Z', title, text});
const base = FIXTURE.lanes[0] as Lane;
const two: Lane = {...base, questions: [q(4, 'Which port?', 'Which port should the API use?\nDetail: 8080 or 9090.'), q(7, 'Retry or fail?', 'Retry the capture or fail the order?')], question: 'Which port should the API use? | Retry the capture or fail the order?'};
const one: Lane = {...base, lane: 'one-q', questions: [q(9, 'Ship it?', 'Ship it today?')], question: 'Ship it today?'};

function ctxOf(lanes: Lane[]): (s: PanelState) => Context {
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes};
  return (s) => ({rows: buildRows(snap, {flipped: s.flipped, allClosed: false, filter: '', width: 70}),
    lanes: new Map(lanes.map((l) => [laneKey(l), l])), listHeight: 30, detail: NO_EXTENT, popup: NO_EXTENT, layout: panelLayout(72, 30, s.mode)});
}

function runAll(ctx: (s: PanelState) => Context, s: PanelState, intents: Intent[]): [PanelState, ReturnType<typeof update>[1]] {
  let effect: ReturnType<typeof update>[1] = null;
  for (const i of intents) { const [n, e] = update(s, i, ctx(s)); s = n; effect = e ?? effect; }
  return [s, effect];
}

test('Enter on the title row of question 7, then "yes": the effect carries question 7', () => {
  const ctx = ctxOf([two]);
  const start = {...INITIAL, cursorId: `L${laneKey(two)}${ID_SEP}t7`};
  const [s, e] = runAll(ctx, start, [{type: 'activate'}, {type: 'text', text: 'yes'}, {type: 'submit'}]);
  assert.equal(s.popup?.kind === 'answer' && s.popup.ref.kind === 'question' ? s.popup.ref.id : null, 7);
  assert.deepEqual(e?.type === 'sendAnswer' ? [e.ref.kind === 'question' ? e.ref.id : null, e.title, e.text] : null, [7, 'Retry or fail?', 'yes']);
});

test('a on a lane with two open questions opens a picker; Enter on the second answers question 7', () => {
  const ctx = ctxOf([two]);
  const [picker] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(two)}`}, [{type: 'answer'}]);
  assert.equal(picker.popup?.kind, 'pick');
  const [s] = runAll(ctx, picker, [{type: 'move', delta: 1}, {type: 'submit'}]);
  assert.equal(s.popup?.kind === 'answer' && s.popup.ref.kind === 'question' ? s.popup.ref.id : null, 7);
});

test('a on a lane with one open question opens its draft at once', () => {
  const ctx = ctxOf([one]);
  const [s] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(one)}`}, [{type: 'answer'}]);
  assert.equal(s.popup?.kind === 'answer' && s.popup.ref.kind === 'question' ? s.popup.ref.id : null, 9);
});

test('the prompt names the question id, its node and title, and how to record it', () => {
  assert.equal(answerPrompt(two, {kind: 'question', id: 7}, 'Retry or fail?', 'yes'),
    `Answer for lane ${two.lane}, recorded question 7 (node impl, "Retry or fail?"): yes. Record it with lane.sh answer --repo ${two.root} --lane ${two.lane} --id 7 --text "<the answer>", then send it to the node's agent.`);
  // review round 4: the legacy line names its kind and is never recorded with lane.sh answer
  assert.match(answerPrompt({...two, questions: []}, {kind: 'line'}, '', 'yes'), new RegExp(`^Answer for lane ${two.lane}, legacy item \\(no question id, no agent: ".*"\\): yes\\. `));
});

test('the answer popup shows the chosen question in full, not the lane\'s joined text', () => {
  const text = answerLines(two, {kind: 'question', id: 7}, 60).map(lineText).join('\n');
  assert.match(text, /Retry the capture or fail the order\?/);
  assert.doesNotMatch(text, /Which port/);
  assert.match(answerLines(two, {kind: 'question', id: 4}, 60).map(lineText).join('\n'), /Detail: 8080 or 9090\./);
});

test('the answer popup shows a finding question line by line: sections and numbered options, never one paragraph', () => {
  const text = 'Finding F1 needs your decision (monitor m, round 1).\n\nWhat is wrong: the build waits.\nWhy it matters: work stalls.\n\nWhat we can do (answer with the number or the option text):\n1. fix it (recommended): rerun the build\n2. dismiss: close the finding, nothing changes';
  const lane: Lane = {...base, questions: [{...q(5, 'finding F1', text), kind: 'finding'}]};
  const lines = answerLines(lane, {kind: 'question', id: 5}, 80).map(lineText);
  const at = (re: RegExp) => lines.findIndex((l) => re.test(l));
  assert.ok(at(/^Finding F1 needs your decision/) >= 0);
  assert.ok(at(/^What is wrong: the build waits\.$/) > at(/^Finding F1/));
  assert.ok(at(/^Why it matters/) > at(/^What is wrong/));
  assert.ok(at(/^1\. fix it/) > at(/^What we can do/));
  assert.ok(at(/^2\. dismiss/) === at(/^1\. fix it/) + 1, 'each option on its own line');
  assert.ok(lines.some((l) => l === ''), 'blank lines between the sections stay');
});

test('mounted: a on a lane with two questions shows the picker with both titles', async () => {
  const {render} = await import('ink-testing-library');
  const {App} = await import('../src/ui/App.js');
  const {MockSource} = await import('../src/source/view-source.js');
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: [two]};
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => ({ok: true, message: 'ok'})}} size={{columns: 80, rows: 24}} mouse={false}
    initial={{needsOpen: true, cursorId: `L${laneKey(two)}`}} />);
  app.stdin.write('a');
  await new Promise((r) => setTimeout(r, 10));
  const f = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '');
  assert.match(f, /Which question of/);
  assert.match(f, /4: Which port\?/);
  assert.match(f, /7: Retry or fail\?/);
  app.unmount();
});
