// The Look on the control screen (chart-styles plan, section 1 "Where it shows"): the costs bars in
// eighths, the observe and stats sparks with marks, the flow map and Mermaid boxes, the spinner on the
// running node and its lane row, and the lane row's pie. Today's look draws what it drew before.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {costsLines} from '../src/model/costs-cells.js';
import {reportView} from '../src/model/detail-lines.js';
import type {ReportDoc} from '../src/model/report-doc.js';
import {FIXTURE} from '../src/model/fixture.js';
import {mapLines} from '../src/model/flow-cells.js';
import {lineText, type Line} from '../src/model/lines.js';
import {setDrawLook, SPINNER} from '../src/model/look-cells.js';
import {TODAY, type Look} from '../src/model/look.js';
import {mermaidLines} from '../src/model/mermaid-cells.js';
import {sparkMarks} from '../src/model/observe-cells.js';
import {statsLines} from '../src/model/stats-cells.js';
import type {Lane} from '../src/model/types.js';
import {LaneHead} from '../src/ui/LaneHead.js';

const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const NOW = FIXTURE.now;

function withLook<T>(look: Partial<Look>, fn: () => T, frame = 0): T {
  setDrawLook({...TODAY, ...look}, 3, frame);
  try {
    return fn();
  } finally {
    setDrawLook(TODAY, 3, 0);
  }
}

test('look screen: today draws byte for byte what the control screen drew before', () => {
  const l = lane('rate-limit');
  const before = [text(costsLines(l, 80, FIXTURE.lanes)), text(mapLines(l, NOW, 124, 30)), text(mapLines(l, NOW, 48, 40)), text(statsLines(FIXTURE, 120)), text(mermaidLines('flowchart LR\n  a[Plan] --> b[Build]', 80))];
  const after = withLook({motion: 'off'}, () => [text(costsLines(l, 80, FIXTURE.lanes)), text(mapLines(l, NOW, 124, 30)), text(mapLines(l, NOW, 48, 40)), text(statsLines(FIXTURE, 120)), text(mermaidLines('flowchart LR\n  a[Plan] --> b[Build]', 80))]);
  assert.deepEqual(after, before);
});

test('look bars eighths: the costs bars step in eighths of a cell', () => {
  const l = lane('rate-limit');
  const today = text(costsLines(l, 80, FIXTURE.lanes));
  const eighths = withLook({bars: 'eighths'}, () => text(costsLines(l, 80, FIXTURE.lanes)));
  assert.doesNotMatch(today, /[▏▎▍▌▋▊▉]/);
  assert.match(eighths, /[▏▎▍▌▋▊▉]/);
  for (const line of eighths.split('\n')) assert.ok(line.length <= 80, line);
});

test('look spark marks: the control screen sparks show ↓min ↑max (no thresholds); the stats line keeps its fit', () => {
  assert.equal(sparkMarks([3, null, 9, 0]), ' ↓0 ↑9');
  assert.equal(sparkMarks([null, null]), '');
  const today = text(statsLines(FIXTURE, 120));
  const marked = withLook({spark: 'marks'}, () => text(statsLines(FIXTURE, 120)));
  if (/[▁▂▃▄▅▆▇█]/.test(today)) assert.match(marked, /↓\d+ ↑\d+/);
  for (const line of withLook({spark: 'marks'}, () => statsLines(FIXTURE, 40))) assert.ok(lineText(line).length <= 40, lineText(line));
});

test('look diagrams boxes: the wide flow map draws stations as boxes by state, ▶ arrows, and the retry loop as a labelled edge', () => {
  const l = lane('rate-limit');
  const t = withLook({diagrams: 'boxes'}, () => text(mapLines(l, NOW, 124, 30)));
  assert.match(t, /╭─+╮/, 'a done station: rounded');
  assert.match(t, /┏━+┓/, 'the now station: heavy');
  assert.match(t, /┌╌+┐/, 'a station ahead: dashed');
  assert.match(t, /─▶/, 'arrowheads join the boxes');
  assert.match(t, /✓ impl/, 'the state as a mark, not only as colour');
  assert.match(t, /▶ tests/, 'the now mark');
  assert.match(t, /╰─ retry ×1 ◀─*╯/, 'the retry loop as a labelled edge');
  assert.match(t, /NOW /, 'NOW, NEXT and the rest stay');
  for (const line of t.split('\n')) assert.ok(line.length <= 124, line);
});

test('look diagrams boxes: the tall map keeps its marks, and a boxed row that does not fit keeps today\'s wide map', () => {
  const l = lane('rate-limit');
  assert.equal(withLook({diagrams: 'boxes'}, () => text(mapLines(l, NOW, 48, 40))), text(mapLines(l, NOW, 48, 40)));
  const many: Lane = {...l, nodes: Array.from({length: 12}, (_, i) => ({...(l.nodes[0] as Lane['nodes'][number]), node: `a-long-node-name-${i}`, needs: i ? [`a-long-node-name-${i - 1}`] : []}))};
  assert.equal(withLook({diagrams: 'boxes'}, () => text(mapLines(many, NOW, 124, 30, -1, 'wide'))), text(mapLines(many, NOW, 124, 30, -1, 'wide')));
});

test('look diagrams boxes: Mermaid plain boxes get rounded corners', () => {
  const src = 'flowchart LR\n  a[Plan] --> b[Build]';
  assert.match(text(mermaidLines(src, 80)), /┌/);
  const boxed = withLook({diagrams: 'boxes'}, () => text(mermaidLines(src, 80)));
  assert.match(boxed, /╭/);
  assert.doesNotMatch(boxed, /┌/);
});

test('look diagrams boxes: the report tab draws its Mermaid again after a diagrams change, on the same doc', () => {
  const base = lane('rate-limit');
  const l: Lane = {...base, nodes: base.nodes.map((n, i) => (i === 0 ? {...n, ref: '/abs/impl.md'} : n))};
  const md = '# Impl\n\n```mermaid\nflowchart LR\n  a[start] --> b[end]\n```\n';
  const doc: ReportDoc = {path: '/abs/impl.md', state: 'ok', text: md, cut: false, size: md.length};
  const today = text(reportView(l, 60, 0, doc).lines);
  assert.match(today, /┌/);
  const boxed = withLook({diagrams: 'boxes'}, () => text(reportView(l, 60, 0, doc).lines));
  assert.match(boxed, /╭/);
  assert.doesNotMatch(boxed, /┌/);
  assert.match(text(reportView(l, 60, 0, doc).lines), /┌/, 'back to today draws square corners again');
});

test('look motion spinner: the running node draws the frame\'s braille cell on both maps; off keeps its mark', () => {
  const l = lane('rate-limit');
  for (const frame of [0, 3]) {
    const cell = SPINNER[frame] ?? '';
    assert.ok(withLook({motion: 'spinner'}, () => text(mapLines(l, NOW, 124, 30)), frame).includes(cell), `wide, frame ${frame}`);
    assert.ok(withLook({motion: 'spinner'}, () => text(mapLines(l, NOW, 48, 40)), frame).includes(cell), `tall, frame ${frame}`);
  }
  assert.doesNotMatch(text(mapLines(l, NOW, 124, 30)), /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/);
});

test('look on the lane row: a spinner while a node runs, and with eighths+pie the done count ◑ n/m, dropped whole when it does not fit', () => {
  const l = lane('rate-limit');
  const head = (width: number): string => render(<LaneHead lane={l} folded={false} selected={false} width={width} />).lastFrame() ?? '';
  const today = head(100);
  assert.doesNotMatch(today, /[○◔◑◕●] \d+\/\d+/);
  const done = l.nodes.filter((n) => n.status === 'done').length;
  const pie = withLook({bars: 'eighths+pie'}, () => head(100));
  assert.match(pie, new RegExp(`[○◔◑◕●] ${done}/${l.nodes.length}`), pie);
  const narrow = withLook({bars: 'eighths+pie'}, () => head(30));
  assert.doesNotMatch(narrow, /\d+\/\d+/, 'dropped whole at a narrow width');
  assert.doesNotMatch(narrow, /[○◔◑◕●]/, 'never the pie without its count');
  assert.ok(withLook({motion: 'spinner'}, () => head(100), 2).includes(SPINNER[2] ?? ''), 'the spinner on the row of a lane with a running node');
  const idle = lane('dark-mode-tokens');
  assert.doesNotMatch(withLook({motion: 'spinner'}, () => render(<LaneHead lane={idle} folded={false} selected={false} width={100} />).lastFrame() ?? ''), /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/, 'no spinner without a running node');
});
