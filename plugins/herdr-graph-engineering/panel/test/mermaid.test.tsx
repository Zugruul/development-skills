// Mermaid in the terminal (PR 3 of the panel UX plan, decision D2: an own renderer). A
// ```mermaid fence in a report draws boxes, in process, with the plan's fallbacks: LR too
// wide is drawn TD, still too wide is a list, over 30 nodes or 8 KiB is framed source, and
// another diagram type is framed source with its type name. v toggles a drawing and its
// source in the report tab (the graph tab draws its boxes inline: test/graph-inline.test.tsx).
import {typed} from './typed.js';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {renderMarkdown} from '../src/model/markdown-cells.js';
import {laneGraph, parseFlowchart, MAX_NODES} from '../src/model/mermaid.js';
import {mermaidLines, drawGraph} from '../src/model/mermaid-cells.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {budget} from './budget.js';

const text = (lines: readonly Line[]): string[] => lines.map(lineText);
const draw = (src: string, width = 80): string[] => text(mermaidLines(src, width));
const widest = (lines: readonly string[]): number => Math.max(0, ...lines.map((l) => l.length));
const rowOf = (lines: readonly string[], re: RegExp): number => lines.findIndex((l) => re.test(l));

test('parse: directions, shapes, edges with labels, chains, &, subgraphs; comments and styles skipped', () => {
  const g = parseFlowchart([
    'flowchart LR',
    '  %% a comment',
    '  classDef hot fill:#f00',
    '  style a fill:#0f0',
    '  a[Start here] --> b(Round) -.-> c{Choice?}',
    '  c ==>|yes| d((Circle)) & e([Stadium])',
    '  c -- no --> f',
    '  subgraph g1 [Group one]',
    '    d --- e',
    '  end',
  ].join('\n'));
  assert.ok(g && 'graph' in g, 'a flowchart');
  if (!g || !('graph' in g)) return;
  assert.equal(g.graph.dir, 'LR');
  const shape = (id: string): string | undefined => g.graph.nodes.find((n) => n.id === id)?.shape;
  assert.deepEqual(g.graph.nodes.map((n) => n.id), ['a', 'b', 'c', 'd', 'e', 'f']);
  assert.equal(g.graph.nodes[0]?.text, 'Start here');
  assert.deepEqual([shape('a'), shape('b'), shape('c'), shape('d'), shape('e')], ['rect', 'round', 'diamond', 'circle', 'stadium']);
  const edge = (f: string, t: string) => g.graph.edges.find((e) => e.from === f && e.to === t);
  assert.equal(edge('a', 'b')?.style, 'solid');
  assert.equal(edge('b', 'c')?.style, 'dotted');
  assert.equal(edge('c', 'd')?.style, 'thick');
  assert.equal(edge('c', 'd')?.label, 'yes');
  assert.equal(edge('c', 'e')?.label, 'yes', 'a & b: one edge each');
  assert.equal(edge('c', 'f')?.label, 'no', '-- label -->');
  assert.equal(edge('d', 'e')?.head, 'none', '--- has no head');
  assert.equal(edge('a', 'b')?.head, 'arrow');
  assert.equal(edge('a', 'b')?.tail, 'none');
  assert.deepEqual(g.graph.groups, [{title: 'Group one', ids: ['d', 'e']}]);
  for (const dir of ['TD', 'TB', 'BT', 'RL']) {
    const d = parseFlowchart(`graph ${dir}\n a --> b`);
    assert.ok(d && 'graph' in d && d.graph.dir === (dir === 'TB' ? 'TD' : dir), dir);
  }
  const semi = parseFlowchart('graph TD; a-->b; b-->c');
  assert.ok(semi && 'graph' in semi && semi.graph.edges.length === 2, '; separates statements');
});

test('golden: a chain, top down', () => {
  assert.deepEqual(draw('graph TD\n a --> b --> c'), [
    '┌───┐',
    '│ a │',
    '└─┬─┘',
    '  │',
    '  ▼',
    '┌───┐',
    '│ b │',
    '└─┬─┘',
    '  │',
    '  ▼',
    '┌───┐',
    '│ c │',
    '└───┘',
  ]);
});

test('golden: a chain, left to right', () => {
  assert.deepEqual(draw('flowchart LR\n a --> b'), [
    '┌───┐  ┌───┐',
    '│ a ├─▶│ b │',
    '└───┘  └───┘',
  ]);
});

test("golden: fork and join", () => {
  assert.deepEqual(draw("graph TD\n a --> b\n a --> c\n b --> d\n c --> d"), [
    "    ┌───┐",
    "    │ a │",
    "    └─┬─┘",
    "  ┌───┴──┐",
    "  ▼      ▼",
    "┌───┐  ┌───┐",
    "│ b │  │ c │",
    "└─┬─┘  └─┬─┘",
    "  └───┬──┘",
    "      ▼",
    "    ┌───┐",
    "    │ d │",
    "    └───┘",
  ]);
});

test("golden: a cycle", () => {
  assert.deepEqual(draw("graph TD\n a --> b\n b --> c\n c --> a"), [
    "   ┌───┐",
    "   │ a │",
    "   └─┬─┘",
    "     │",
    "     ▼",
    "   ┌───┐",
    "   │ b │",
    "   └─┬─┘",
    "     │",
    "     ▼",
    "┌────────┐",
    "│ c      │",
    "│ ↺ to a │",
    "└────────┘",
  ]);
});

test("golden: labels", () => {
  assert.deepEqual(draw("graph TD\n a -->|yes| b\n a -- no --> c"), [
    "    ┌───┐",
    "    │ a │",
    "    └─┬─┘",
    "  ┌───┴──┐",
    " yes    no",
    "  ▼      ▼",
    "┌───┐  ┌───┐",
    "│ b │  │ c │",
    "└───┘  └───┘",
  ]);
});

test("golden: a subgraph", () => {
  assert.deepEqual(draw("graph TD\n x --> a\n subgraph G [Build]\n a --> b\n end"), [
    "        ┌───┐",
    "        │ x │",
    "        └─┬─┘",
    "          │",
    "          │",
    "┌─ Build ─│─────┐",
    "│         ▼     │",
    "│       ┌───┐   │",
    "│       │ a │   │",
    "│       └─┬─┘   │",
    "│         │     │",
    "│         │     │",
    "│         │     │",
    "│         ▼     │",
    "│       ┌───┐   │",
    "│       │ b │   │",
    "│       └───┘   │",
    "└───────────────┘",
  ]);
});

test('bottom up and right to left: the heads point the other way', () => {
  const bt = draw('graph BT\n a --> b');
  assert.ok(rowOf(bt, /│ b │/) < rowOf(bt, /│ a │/), `b above a:\n${bt.join('\n')}`);
  assert.ok(bt.some((l) => l.includes('▲')), 'an up head');
  const rl = draw('graph RL\n a --> b');
  assert.ok(rl.some((l) => /│ b │◀─*┤ a │/.test(l)), `b left of a:\n${rl.join('\n')}`);
});

test('fork and join: one exit splits, two links join into one head', () => {
  const t = draw('graph TD\n a --> b\n a --> c\n b --> d\n c --> d');
  for (const id of ['a', 'b', 'c', 'd']) assert.equal(t.filter((l) => l.includes(`│ ${id} │`)).length, 1, `${id} once:\n${t.join('\n')}`);
  assert.ok(t.some((l) => l.includes('┴')), `the fork splits:\n${t.join('\n')}`);
  assert.equal(t.join('\n').split('▼').length - 1, 3, `two heads under a, one shared head into d:\n${t.join('\n')}`);
  const b = rowOf(t, /│ b │/);
  assert.ok(t[b]?.includes('│ c │'), 'b and c on one row');
});

test('a cycle: the back edge is a ↺ note under its source, not a line', () => {
  const t = draw('graph TD\n a --> b\n b --> c\n c --> a');
  assert.ok(t.some((l) => l.includes('↺ to a')), `the note:\n${t.join('\n')}`);
  assert.ok(rowOf(t, /↺ to a/) > rowOf(t, /│ c/), 'under c');
  assert.equal(t.join('\n').split('▼').length - 1, 2, 'only the forward edges have heads');
  assert.ok(draw('graph TD\n a --> a').some((l) => l.includes('↺ to a')), 'a self loop');
});

test('labels sit on the edge; dotted and thick edges', () => {
  const t = draw('graph TD\n a -->|yes| b\n a -- no --> c');
  assert.ok(t.some((l) => l.includes('yes')) && t.some((l) => l.includes('no')), t.join('\n'));
  assert.ok(rowOf(t, /yes/) > rowOf(t, /│ a │/) && rowOf(t, /yes/) < rowOf(t, /│ b │/), 'between a and b');
  const lr = draw('graph LR\n a -->|yes| b');
  assert.ok(lr.some((l) => /│ a ├─+yes─*▶│ b │/.test(l)), lr.join('\n'));
  assert.ok(draw('graph TD\n a -.-> b').some((l) => l.includes('┆')), 'dotted');
  assert.ok(draw('graph TD\n a ==> b').some((l) => l.includes('┃')), 'thick');
  assert.ok(draw('graph LR\n a -.-> b').some((l) => l.includes('┄')), 'dotted across');
  assert.ok(draw('graph LR\n a ==> b').some((l) => l.includes('━')), 'thick across');
});

// ---- review round 1: parallel links, label room, link ends ----

const ends = (src: string): {head?: string; tail?: string; style?: string} => {
  const g = parseFlowchart(src);
  const e = g && 'graph' in g ? g.graph.edges[0] : undefined;
  return {head: e?.head, tail: e?.tail, style: e?.style};
};

test('parallel links: each label and style stays; identical links draw once', () => {
  const labels = draw('graph TD\n a -->|yes| b\n a -->|no| b');
  assert.ok(labels.some((l) => l.includes('yes')) && labels.some((l) => l.includes('no')), `both labels:\n${labels.join('\n')}`);
  const styles = draw('graph TD\n a --> b\n a -.-> b');
  assert.ok(styles.some((l) => l.includes('→')) && styles.some((l) => l.includes('┄')), `both styles:\n${styles.join('\n')}`);
  const lr = draw('graph LR\n a ==>|go| b\n a --x b');
  assert.ok(lr.some((l) => l.includes('go')) && lr.some((l) => l.includes('━')) && lr.some((l) => l.includes('✕')), `thick and cross:\n${lr.join('\n')}`);
  const same = draw('graph TD\n a --> b\n a --> b');
  assert.ok(same.some((l) => l.includes('│ a │')) && same.some((l) => l.includes('▼')), `the same link twice is one drawn link:\n${same.join('\n')}`);
});

test('labels: each one whole, none over another label or another link', () => {
  const cases = [
    ['graph TD\n a -->|a very long label| b\n a -->|another long label| c', ['a very long label', 'another long label']],
    ['graph TD\n a --> b & c\n b -->|first long label| d\n c -->|second long label| e', ['first long label', 'second long label']],
    ['graph TD\n a -->|xxxxxxxxxxxxxxxxxx| b\n a -->|yyyyyyyyyyyyyyyyy| c\n a -->|zzzzzzzzzzzzzzzzzzzz| d', ['xxxxxxxxxxxxxxxxxx', 'yyyyyyyyyyyyyyyyy', 'zzzzzzzzzzzzzzzzzzzz']],
    ['graph TD\n a -->|p| c\n b -->|q| c', ['(p)', '(q)']],
    ['graph LR\n a -->|one| c\n b -->|two| c', ['(one)', '(two)']],
  ] as const;
  for (const [src, want] of cases) {
    const t = draw(src, 80);
    for (const w of want) assert.ok(t.some((l) => l.includes(w)), `${w} whole in:\n${t.join('\n')}`);
    assert.ok(widest(t) <= 80, t.join('\n'));
  }
  // drawn, not listed: every head is still there, and a label leaves the other link's line whole
  const fork = draw(cases[0][0], 80);
  assert.equal(fork.join('\n').split('▼').length - 1, 2, fork.join('\n'));
  const row = fork.find((l) => l.includes('another long label')) ?? '';
  assert.ok(/│/.test(row.replace(/another long label|a very long label/g, '')), `the other line passes the label row:\n${fork.join('\n')}`);
});

test('link ends: both ends, crosses and circles in every style; never a plain arrow', () => {
  assert.deepEqual(ends('graph TD\n a <--> b'), {head: 'arrow', tail: 'arrow', style: 'solid'});
  assert.deepEqual(ends('graph TD\n a --x b'), {head: 'cross', tail: 'none', style: 'solid'});
  assert.deepEqual(ends('graph TD\n a --o b'), {head: 'circle', tail: 'none', style: 'solid'});
  assert.deepEqual(ends('graph TD\n a x--x b'), {head: 'cross', tail: 'cross', style: 'solid'});
  assert.deepEqual(ends('graph TD\n a o--o b'), {head: 'circle', tail: 'circle', style: 'solid'});
  assert.deepEqual(ends('graph TD\n a <-.-> b'), {head: 'arrow', tail: 'arrow', style: 'dotted'});
  assert.deepEqual(ends('graph TD\n a -.-x b'), {head: 'cross', tail: 'none', style: 'dotted'});
  assert.deepEqual(ends('graph TD\n a <==> b'), {head: 'arrow', tail: 'arrow', style: 'thick'});
  assert.deepEqual(ends('graph TD\n a ==o b'), {head: 'circle', tail: 'none', style: 'thick'});
  assert.deepEqual(ends('graph TD\n a <-- go --> b'), {head: 'arrow', tail: 'arrow', style: 'solid'});
  const both = draw('graph TD\n a <--> b');
  assert.ok(rowOf(both, /▲/) > rowOf(both, /│ a │/) && rowOf(both, /▼/) < rowOf(both, /│ b │/), `▲ under a, ▼ over b:\n${both.join('\n')}`);
  const lr = draw('graph LR\n a <--> b');
  assert.ok(lr.some((l) => /◀─*▶/.test(l)), lr.join('\n'));
  for (const [src, mark] of [['graph TD\n a --x b', '✕'], ['graph TD\n a --o b', '○'], ['graph LR\n a -.-x b', '✕'], ['graph TD\n a ==o b', '○'], ['graph BT\n a --x b', '✕']] as const) {
    const t = draw(src);
    assert.ok(t.some((l) => l.includes(mark)), `${mark}:\n${t.join('\n')}`);
    assert.ok(!t.some((l) => /[▼▲▶◀]/.test(l)), `no arrow head:\n${t.join('\n')}`);
  }
  const x2 = draw('graph TD\n a x--x b');
  assert.equal(x2.join('\n').split('✕').length - 1, 2, x2.join('\n'));
  assert.ok(draw('graph TD\n a --> b\n b --x a').some((l) => l.includes('↺') && l.includes('✕')), 'a back edge note keeps its end');
  const join = draw('graph TD\n a --> c\n b --o c');
  assert.ok(join.some((l) => l.includes('○')) && join.some((l) => /→|▼/.test(l)), `two ends into one box both show:\n${join.join('\n')}`);
});

test('shapes: round, diamond and stadium boxes', () => {
  const t = draw('graph LR\n a(Round) --> b{Pick} --> c([Stop])');
  const all = t.join('\n');
  assert.ok(all.includes('╭') && all.includes('╰'), `round corners:\n${all}`);
  assert.ok(all.includes('╱') && all.includes('╲'), 'diamond corners');
  assert.ok(/\( Stop \)/.test(all), 'stadium sides');
});

test('a subgraph is a titled frame', () => {
  const t = draw('graph TD\n x --> a\n subgraph G [Build]\n a --> b\n end');
  assert.ok(t.some((l) => /┌─ Build ─.*┐/.test(l)), `frame title (the link into a crosses its border):\n${t.join('\n')}`);
  const top = rowOf(t, /Build/);
  assert.ok(top > rowOf(t, /│ x │/) && top < rowOf(t, /│ a │/), 'the frame starts under x, above a');
});

test('fit: LR wider than the pane is drawn top down; still too wide is a list', () => {
  const chain = 'graph LR\n alpha --> bravo --> charlie --> delta --> echo --> foxtrot';
  const wide = draw(chain, 200);
  assert.equal(rowOf(wide, /alpha/), rowOf(wide, /foxtrot/), 'one row when it fits');
  const narrow = draw(chain, 40);
  assert.ok(widest(narrow) <= 40, `fits 40:\n${narrow.join('\n')}`);
  assert.ok(rowOf(narrow, /foxtrot/) > rowOf(narrow, /alpha/), 'top down');
  const fan = `graph TD\n root --> ${Array.from({length: 12}, (_, i) => `child${i}`).join(' & ')}`;
  const list = draw(fan, 40);
  assert.ok(widest(list) <= 40, list.join('\n'));
  assert.match(list.slice(0, 2).join(' ').replace(/\s+/g, ' '), /too wide for 40 columns: shown as a list/);
  assert.ok(list.some((l) => l.includes('root → child0, child1')), list.join('\n'));
});

test('limits: over 30 nodes or 8 KiB shows the framed source with the reason; memoised by text and width', () => {
  const big = `graph TD\n${Array.from({length: MAX_NODES + 1}, (_, i) => ` n${i} --> n${i + 1}`).join('\n')}`;
  const t = draw(big);
  assert.match(t[0] ?? '', /┌─ mermaid.*32 nodes, over 30/);
  assert.ok(t.some((l) => l.includes('n0 --> n1')), 'the source');
  const huge = `graph TD\n a --> b\n${'%% padding padding padding padding\n'.repeat(260)}`;
  assert.match(draw(huge)[0] ?? '', /over 8 KiB/);
  assert.equal(mermaidLines('graph TD\n a-->b', 50), mermaidLines('graph TD\n a-->b', 50), 'the same lines object');
});

test('other diagram types: framed source with the type; a sequence diagram as lines', () => {
  const g = draw('gantt\n title Plan\n section A\n task :a1, 2026-01-01, 3d');
  assert.match(g[0] ?? '', /┌─ mermaid gantt \(source\)/);
  assert.ok(g.some((l) => l.includes('title Plan')));
  for (const type of ['classDiagram', 'stateDiagram-v2', 'erDiagram']) assert.match(draw(`${type}\n A --> B`)[0] ?? '', new RegExp(`mermaid ${type}`));
  const s = draw('sequenceDiagram\n participant A as Alice\n A->>B: hello\n B-->>A: hi back\n Note over A: thinks\n loop every day\n A-)B: ping\n end');
  assert.ok(s.some((l) => l.includes('Alice → B: hello')), s.join('\n'));
  assert.ok(s.some((l) => l.includes('B → Alice: hi back')), s.join('\n'));
  assert.ok(s.some((l) => l.includes('note over Alice: thinks')), s.join('\n'));
  assert.ok(s.some((l) => l.includes('loop every day')), s.join('\n'));
});

test('a line the parser does not know: framed source with the line number, never a wrong picture', () => {
  const t = draw('graph TD\n a --> b\n a ~~~> ??? weird');
  assert.match(t[0] ?? '', /┌─ mermaid .*line 3/);
});

test('hostile text is cleaned; nothing wider than the pane', () => {
  const t = draw('graph TD\n a["\x1b[31mred\u202e"] --> b[一二]', 30);
  assert.ok(t.every((l) => !/[\x00-\x1f\u202e]/.test(l)), t.join('\n'));
  assert.ok(t.some((l) => l.includes('□□')), 'wide characters are □');
  for (const w of [20, 30, 44, 80]) assert.ok(widest(draw('graph TD\n a --> b & c & d\n b --> e', w)) <= w, `width ${w}`);
});

test('performance: 30 nodes draw in 20 ms or less', () => {
  const src = `graph TD\n${Array.from({length: 29}, (_, i) => ` n${Math.floor(i / 2)} --> n${i + 1}`).join('\n')}`;
  for (let i = 0; i < 5; i++) mermaidLines(`${src}\n%% warm ${i}`, 100);
  const times: number[] = [];
  for (let i = 0; i < 9; i++) {
    const t0 = performance.now();
    mermaidLines(`${src}\n%% run ${i}`, 100);
    times.push(performance.now() - t0);
  }
  times.sort((a, b) => a - b);
  assert.ok((times[4] ?? 99) <= budget(20), `median ${times[4]} ms`);
});

test('report tab: a mermaid fence draws boxes; the source option shows the framed source', () => {
  const md = 'Intro.\n\n```mermaid\ngraph TD\n a --> b\n```\n\nAfter.';
  const drawn = text(renderMarkdown(md, 60).lines);
  assert.ok(drawn.some((l) => l.includes('│ a │')) && drawn.some((l) => l.includes('▼')), drawn.join('\n'));
  assert.ok(drawn.some((l) => /mermaid.*v: source/.test(l)), 'says how to see the source');
  const src = text(renderMarkdown(md, 60, {mermaid: 'source'}).lines);
  assert.ok(src.some((l) => /┌─ mermaid \(source; v draws it\)/.test(l)), src.join('\n'));
  assert.ok(src.some((l) => l.includes('a --> b')) && !src.some((l) => l.includes('▼')));
});

// ---- the graph tab's box view (v) ----

const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;

test('lane graph: needs as edges, the status mark and colour in each box', () => {
  const l = lane('checkout-retry');
  const g = laneGraph(l.nodes);
  assert.deepEqual(g.nodes.map((n) => n.id), l.nodes.map((n) => n.node));
  assert.equal(g.edges.length, l.nodes.reduce((k, n) => k + n.needs.length, 0));
  const lines = drawGraph(g, 80);
  const t = text(lines);
  for (const n of l.nodes) assert.ok(t.some((x) => x.includes(n.node)), `${n.node}:\n${t.join('\n')}`);
  const running = l.nodes.find((n) => n.status === 'running');
  if (running) {
    assert.ok(t.some((x) => x.includes(`⟳ ${running.node}`)), 'the mark');
    assert.ok(lines.flat().some((s) => s.text.includes(running.node) && s.color === 'amber'), 'the colour');
  }
});

function ctxFor(state: PanelState, columns = 100, height = 30): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(FIXTURE.lanes.map((x) => [laneKey(x), x])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0, state.zoom), columns};
}

test('keys: v stays the source key of the report tab', () => {
  assert.deepEqual(keyToIntent('v', {} as Key, 'list'), {type: 'boxes'});
  assert.deepEqual(typed('v'), [{type: 'text', text: 'v'}], 'typing a v in a field');
});

test('update: v toggles the source in the report tab only (the graph tab draws its boxes inline)', () => {
  const l = lane('checkout-retry');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'graph'};
  assert.equal(update(at, {type: 'boxes'}, ctxFor(at))[0], at);
  const rep: PanelState = {...at, tab: 'report'};
  const [s] = update(rep, {type: 'boxes'}, ctxFor(rep));
  assert.equal(s.mermaidSource, true);
  assert.equal(s.graphView, 'map', 'the graph view stays');
  const [d] = update(s, {type: 'boxes'}, ctxFor(s));
  assert.equal(d.mermaidSource, false);
});

// Review round 2 of #746: a long link label keeps its whole text, in a drawing, a cycle note or the list.
test('a long link label is never cut: forward links fall back to the list, cycle notes wrap', () => {
  const fwd = draw('graph TD; a -->|abcdefghijklmnopqrstUV| b').join('\n');
  assert.ok(fwd.includes('abcdefghijklmnopqrstUV'), `the whole forward label:\n${fwd}`);
  assert.ok(!fwd.includes('…'), 'no cut label');
  const twin = draw('graph TD\n a -->|abcdefghijklmnopqrstONE| b\n a -->|abcdefghijklmnopqrstTWO| c').join('\n');
  assert.ok(twin.includes('abcdefghijklmnopqrstONE') && twin.includes('abcdefghijklmnopqrstTWO'), `labels with a shared prefix stay apart:\n${twin}`);
  const cyc = draw('graph TD\n a --> b\n b -->|abcdefghijklmnopqrstUV| a');
  const joined = cyc.map((l) => l.replace(/[│ ]+/g, ' ').trim()).join(' ');
  assert.ok(!cyc.join('\n').includes('…'), `no cut note:\n${cyc.join('\n')}`);
  assert.ok(joined.replace(/\s+/g, '').includes('↺toa(abcdefghijklmnopqrstUV)'), `the whole cycle note:\n${cyc.join('\n')}`);
  const cyc2 = draw('graph TD\n a --> b\n a --> c\n b -->|abcdefghijklmnopqrstONE| a\n c -->|abcdefghijklmnopqrstTWO| a').join('\n');
  assert.ok(cyc2.includes('abcdefghijklmnopqrstONE') && cyc2.includes('abcdefghijklmnopqrstTWO') && !cyc2.includes('…'), `shared-prefix cycle notes stay apart:\n${cyc2}`);
  // a short label still draws on its link
  assert.ok(draw('graph TD; a -->|yes| b').some((l) => l.includes('yes') && !l.includes('list')));
});
