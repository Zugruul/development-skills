// Nothing the user must read is cut: wrapped lines, scrolling popups and detail.
import assert from 'node:assert/strict';
import {OK} from './ok.js';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import {fitSegs, lineText, seg} from '../src/model/lines.js';
import {buildRows} from '../src/model/rows.js';
import {indentFor} from '../src/model/detail-lines.js';
import type {GraphNode, Lane, ViewSnapshot} from '../src/model/types.js';
import type {Effects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const PGDN = '\x1b[6~';

const LONG_Q = `${'Should the retry use the same idempotency key for every attempt of the capture call? '.repeat(6)}Answer only if CONDITION-AT-END holds.`;
const PROBLEM = 'view missing (last good view kept): /very/long/path/to/a/repository/.git/herdr-graph/view.json';

function withLane(patch: (l: Lane) => Lane, extra: Partial<ViewSnapshot> = {}): ViewSnapshot {
  return {...FIXTURE, ...extra, lanes: FIXTURE.lanes.map((l) => (l.lane === 'checkout-retry' ? patch(l) : l))};
}

test('fitSegs keeps every word and colour, and no line is wider than the width', () => {
  const lines = fitSegs([seg('label ', 'grey'), seg(LONG_Q, 'red'), seg(' xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx', 'blue')], 24, 2);
  for (const l of lines) assert.ok(lineText(l).length <= 24, `"${lineText(l)}" is wider than 24`);
  const words = (t: string): string => t.replace(/\s+/g, '');
  assert.equal(words(lines.map(lineText).join('')), words(`label ${LONG_Q} ${'x'.repeat(39)}`), 'no character is lost');
  assert.ok(lines.some((l) => l.some((s) => s.color === 'blue')), 'colours survive the wrap');
});

test('fitSegs keeps an indent before the first word (the graph tree), and drops spaces at a wrap', () => {
  assert.equal(lineText(fitSegs([seg('    '), seg('└ '), seg('tests running')], 40)[0] ?? []), '    └ tests running');
  const wrapped = fitSegs([seg('aaaa bbbb cccc')], 9);
  assert.deepEqual(wrapped.map(lineText), ['aaaa bbbb', 'cccc']);
});

test('a deep graph never indents past a quarter of the width', () => {
  assert.equal(indentFor(3, 64), '      ');
  assert.equal(indentFor(29, 64).length, 16);
  assert.match(indentFor(29, 64), /┄ $/);
});

test('list rows wrap: a long note is shown whole, and no row is wider than the list', () => {
  const width = 40;
  const rows = buildRows(FIXTURE, {flipped: new Set(), allClosed: true, filter: '', width});
  const note = '‼ needs manual intervention: awaiting-user unhandled after two reminders';
  const pieces = rows.filter((r) => r.kind === 'attention' && r.id.includes('flaky-login-test')).map((r) => ('text' in r ? r.text : ''));
  assert.equal(pieces.join(' ').replace(/\s+/g, ' ').includes(note), true, 'the note is complete across rows');
  for (const r of rows) {
    // orchestrator rows have no tree indent; lane rows lose 4 columns to it and 2 to the continuation indent
    const limit = r.kind === 'orch' ? width - 2 : width - 4 - 2;
    if ('text' in r && r.kind !== 'prompt') assert.ok(r.text.length <= limit, `row "${r.text}" is too wide`);
  }
});

test('mounted: a long question in a short pane scrolls in the answer popup to its last line; alerts stay visible', async () => {
  const sent: string[] = [];
  const effects: Effects = {run: async (e) => { if (e.type === 'sendAnswer') sent.push(e.text); return OK; }};
  const snap = withLane((l) => ({...l, question: LONG_Q}), {problems: [PROBLEM]});
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(snap)} effects={effects} size={{columns: 64, rows: 18}} mouse={false} />);
  for (const k of ['n', 'a']) { app.stdin.write(k); await sleep(5); }
  let f = strip(app.lastFrame());
  assert.match(f, /Answer checkout-retry/);
  assert.match(f, /↓ lines 1–\d+ of \d+/, 'the popup says there are more lines');
  assert.doesNotMatch(f, /CONDITION-AT-END/, 'the end is not on screen yet');
  for (let i = 0; i < 10 && !/CONDITION-AT-END/.test(f); i += 1) { app.stdin.write(PGDN); await sleep(5); f = strip(app.lastFrame()); }
  assert.match(f, /CONDITION-AT-END/, 'PgDn reaches the last line of the question');
  const lines = f.split('\n');
  assert.match(lines.at(-1) ?? '', /need you/, 'the status line is still the last line');
  assert.ok(lines.some((l) => l.startsWith(' ! view missing')), 'the alert line is still visible');
  for (const k of ['y', 'e', 's', '\r']) { app.stdin.write(k); await sleep(5); }
  assert.deepEqual(sent, ['yes'], 'scrolling did not disturb the draft');
  app.unmount();
});

test('mounted: the detail view scrolls a long graph to its last node; the question is under the pull requests', async () => {
  const nodes: GraphNode[] = Array.from({length: 30}, (_, i) => ({
    node: `step${i}`, status: 'waiting', result: '', retries: 0, needs: i ? [`step${i - 1}`] : [], when: '', retry: null,
    agent: '', live: '', ref: '', human: null, gate: null, progress: '',
  }));
  const snap = withLane((l) => ({...l, question: LONG_Q, nodes}), {problems: [PROBLEM]});
  // the overview strip off (m): this test counts the detail's rows (one more row: the top tabs)
  const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 64, rows: 31}} mouse={false} initial={{needsOpen: true, strip: false}} />);
  for (const k of ['n', '\r']) { app.stdin.write(k); await sleep(5); }
  let f = strip(app.lastFrame());
  assert.match(f, /Question \(live, a: answer\)/, 'the question opens the graph tab');
  assert.doesNotMatch(f, /step29/);
  app.stdin.write('G');
  await sleep(5);
  f = strip(app.lastFrame());
  assert.match(f, /step29/, 'G shows the last node');
  assert.match(f, /lines \d+–\d+ of \d+/);
  app.stdin.write('g');
  await sleep(5);
  assert.match(strip(app.lastFrame()), /PULL REQUESTS[\s\S]*Question \(live, a: answer\)/, 'g goes back to the top: the pull requests, the question');
  app.stdin.write('\x1b[<65;5;10M'); // the wheel scrolls the detail, not the list
  await sleep(5);
  assert.match(strip(app.lastFrame()), /↑/, 'the wheel scrolled the detail');
  assert.ok(strip(app.lastFrame()).split('\n').some((l) => l.startsWith(' ! view missing')), 'the alert line stays');
  app.unmount();
});

test('mounted: "!" shows every problem in full, though the footer cuts it', async () => {
  // one more row than before: the top tabs
  const app = render(<App source={new MockSource({...FIXTURE, problems: [PROBLEM]})} effects={{run: async () => OK}}
    size={{columns: 60, rows: 25}} mouse={false} initial={{needsOpen: true, strip: false}} />);
  assert.doesNotMatch(strip(app.lastFrame()), /herdr-graph\/view\.json/, 'the footer line is cut');
  app.stdin.write('!');
  await sleep(5);
  // the popup sits over the list: the list carets left of its border are no part of the text
  const f = strip(app.lastFrame()).replace(/[│▾▸●\s]+/g, '');
  assert.ok(f.includes(PROBLEM.replace(/\s+/g, '')), 'the popup has the whole text');
  app.unmount();
});
