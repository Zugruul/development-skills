// The files of a question in the answer popup (a NEEDS YOU item's [a answer]): each is a line a click
// opens, with the card's opener and rules (open-files.sh, a blocked file's folder), and Alt+<n> opens
// it from the keyboard. Neither closes the popup or loses the text typed.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import type {FileRef} from '../src/model/file-refs.js';
import {splitWidth} from '../src/model/layout.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {popupBox} from '../src/model/targets-cells.js';
import type {Lane, LiveAsk, Question, ViewSnapshot} from '../src/model/types.js';
import {createTextKeys, type TextIntent} from '../src/input/text-keys.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';

const COLS = 80;
const ROWS = 40;
const LONG = `/repo/.git/graph/reports/${'a-very-long-folder-name/'.repeat(4)}scenes-impl-20261219.md`;
const FILES: readonly FileRef[] = [
  {path: LONG, kind: 'file', label: 'report'},
  {path: '/repo/logs/gate.log', kind: 'file'},
  {path: '/repo/bin/run.sh', kind: 'blocked'},
];
const base = FIXTURE.lanes[0] as Lane;
const q: Question = {id: 7, node: 'impl', kind: 'agent', asked_at: null, title: 'Which scene?', text: 'Which scene?', waits: true, files: FILES};
const live: LiveAsk = {node: 'draw', agent: 'claude-draw', text: 'NEED DECISION: keep the colours?', gen: 'g1', files: [{path: '/repo/logs/draw.log', kind: 'file'}]};
const laneOf = (questions: readonly Question[], asks: readonly LiveAsk[] = []): Lane =>
  ({...base, lane: 'scenes', section: 'needs', root: '/repo', goal: null, nodes: [], questions, asks, question: 'Which scene?', attention: []});

function harness(lane: Lane) {
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: [lane]};
  const lanes = new Map(snap.lanes.map((l) => [laneKey(l), l]));
  const ctxFor = (s: PanelState) => contextFor(s, {snap, lanes, columns: COLS, paneRows: ROWS, listWidth: splitWidth(COLS).list, rowsFor: createRowsCache()});
  const run = (s: PanelState, ...intents: Intent[]): PanelState => intents.reduce((x, i) => update(x, i, ctxFor(x))[0], s);
  return {ctxFor, run, start: {...INITIAL, needsOpen: true, cursorId: `L${laneKey(lane)}`} as PanelState};
}

/** Every line of the answer popup's scrolling part that opens files, with its pane line and first column. */
function fileTargets(s: PanelState, ctxFor: (s: PanelState) => ReturnType<typeof contextFor>) {
  const ctx = ctxFor(s);
  const box = popupBox(s, ctx, COLS);
  assert.ok(box);
  const out: {line: number; col: number; text: string; files: readonly string[]}[] = [];
  (ctx.popup.lines ?? []).forEach((l, i) => {
    let x = box.textLeft;
    for (const seg of l) {
      if (seg.files) out.push({line: box.top + 2 + i, col: x, text: seg.text, files: seg.files});
      x += seg.text.length;
    }
  });
  return out;
}

test('answer popup: every file of the question is a click target with its full path; a long path is short on screen', () => {
  const {ctxFor, run, start} = harness(laneOf([q]));
  const s = run(start, {type: 'answer'});
  assert.equal(s.popup?.kind, 'answer');
  const t = fileTargets(s, ctxFor);
  assert.deepEqual(t.map((x) => x.files), [[LONG], ['/repo/logs/gate.log'], ['/repo/bin']], 'a blocked file opens its folder, as on the card');
  const long = t[0];
  assert.ok(long && long.text.includes('…') && long.text.endsWith('scenes-impl-20261219.md'), `shortened, the name kept: ${long?.text}`);
  assert.ok(t.every((x) => x.col + x.text.length <= 2 + 2 + COLS), 'inside the popup');
});

test('answer popup: a click on a file opens it with open-files.sh, the popup stays and the typed text survives', () => {
  const {ctxFor, run, start} = harness(laneOf([q]));
  const typed = run(start, {type: 'answer'}, {type: 'text', text: 'scene two'});
  const target = fileTargets(typed, ctxFor)[1];
  assert.ok(target);
  const [after, effect] = update(typed, {type: 'click', line: target.line, col: target.col + 1}, ctxFor(typed));
  assert.deepEqual(effect, {type: 'openFiles', paths: ['/repo/logs/gate.log']});
  assert.equal(after.popup?.kind, 'answer', 'the popup stays open');
  assert.equal(after.popup?.kind === 'answer' ? after.popup.draft : null, 'scene two', 'the text typed stays');
  const more = run(after, {type: 'text', text: '!'});
  assert.equal(more.popup?.kind === 'answer' ? more.popup.draft : null, 'scene two!', 'typing goes on');
});

test('answer popup: Alt+<n> opens file n from the keyboard, and the hint names the keys', () => {
  const keys: TextIntent[] = [];
  const reader = createTextKeys((i) => keys.push(i), () => () => undefined);
  reader.feed('\x1b2');
  reader.feed('\x1b[51;3u');
  reader.feed('2');
  assert.deepEqual(keys, [{type: 'answerFile', index: 1}, {type: 'answerFile', index: 2}, {type: 'text', text: '2'}], 'ESC 2 and the kitty Alt+3 are keys; a plain 2 is text');
  const {ctxFor, run, start} = harness(laneOf([q]));
  const typed = run(start, {type: 'answer'}, {type: 'text', text: 'ok'});
  const [after, effect] = update(typed, {type: 'answerFile', index: 0}, ctxFor(typed));
  assert.deepEqual(effect, {type: 'openFiles', paths: [LONG]}, 'the full path opens');
  assert.equal(after.popup?.kind === 'answer' ? after.popup.draft : null, 'ok');
  const [none, nothing] = update(typed, {type: 'answerFile', index: 8}, ctxFor(typed));
  assert.equal(nothing, null);
  assert.equal(none.popup?.kind, 'answer');
  const hint = (ctxFor(typed).popup.lines ?? []).map((l) => l.map((x) => x.text).join('')).find((l) => l.startsWith('files'));
  assert.match(hint ?? '', /Alt\+1\.\.3/);
});

test('answer popup of a live ask: its files are click targets too', () => {
  const {ctxFor, run, start} = harness(laneOf([], [live]));
  const s = run(start, {type: 'answer'});
  assert.equal(s.popup?.kind, 'answer');
  assert.deepEqual(fileTargets(s, ctxFor).map((x) => x.files), [['/repo/logs/draw.log']]);
});
