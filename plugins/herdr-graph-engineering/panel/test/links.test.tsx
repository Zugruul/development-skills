// Every link of the detail (a segment with `open`): underlined, an OSC 8 hyperlink,
// bold + inverse under the mouse pointer (every piece of a wrapped link together),
// a footer hint with the whole target, and a click or Ctrl+click opens it.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines, reportView} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {fitSegs, lineText, linkHint, seg, type Line} from '../src/model/lines.js';
import {linkSegs, renderMarkdown} from '../src/model/markdown.js';
import type {ReportDoc} from '../src/model/report-doc.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {mouseIntents} from '../src/input/mouse.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/update.js';
import {LinesView, linkUrl, SegText} from '../src/ui/LinesView.js';

chalk.level = 3;

const URL = 'https://github.com/o/r/pull/9';
const LONG = '/work/example-app/.git/herdr-graph/reports/a-very-long-lane-name-impl-20261203T170156.md';

test('a link segment is underlined and an OSC 8 hyperlink; hovered it is bold and inverse too', () => {
  const plain = render(<SegText s={{...seg('the PR', 'blue'), open: URL}} />);
  const off = plain.lastFrame() ?? '';
  assert.match(off, /\x1b\[4m/, 'underline');
  assert.doesNotMatch(off, /\x1b\[7m/, 'not inverse while not hovered');
  assert.ok(off.includes(`\x1b]8;;${URL}\x07`), 'OSC 8 link');
  plain.unmount();
  const hot = render(<SegText s={{...seg('the PR', 'blue'), open: URL}} hoverOpen={URL} />);
  const on = hot.lastFrame() ?? '';
  assert.match(on, /\x1b\[7m/, 'inverse');
  assert.match(on, /\x1b\[1m/, 'bold');
  assert.match(on, /\x1b\[4m/, 'underline');
  hot.unmount();
  const text = render(<SegText s={seg('no link', 'blue')} hoverOpen={URL} />);
  assert.doesNotMatch(text.lastFrame() ?? '', /\x1b\[4m|\x1b\]8;/, 'text that is no link: no underline, no OSC 8');
  text.unmount();
});

test('linkUrl: a URL as it is, an absolute path as file://, a home path as none', () => {
  assert.equal(linkUrl(URL), URL);
  assert.equal(linkUrl('/work/a b.md'), 'file:///work/a%20b.md');
  assert.equal(linkUrl('~/notes.md'), '');
});

test('mouse: a plain click and a Ctrl+click (ctrl bit 16) are both clicks; shift and meta clicks are not', () => {
  assert.deepEqual(mouseIntents('\x1b[<0;5;3M', 1), [{type: 'click', line: 2, col: 3}]);
  assert.deepEqual(mouseIntents('\x1b[<16;5;3M', 1), [{type: 'click', line: 2, col: 3}]);
  assert.deepEqual(mouseIntents('\x1b[<16;5;3m', 1), [], 'a release is no click');
  assert.deepEqual(mouseIntents('\x1b[<4;5;3M\x1b[<8;5;3M', 1), []);
});

test('a wrapped path is one link: each piece opens the whole path, and both show the hover style', () => {
  const lines = fitSegs([seg('report   ', 'grey'), {...seg(LONG, 'blue'), open: LONG}], 40, 9);
  assert.ok(lines.length >= 2, 'the path wraps');
  const pieces = lines.flatMap((l) => l.filter((s) => s.open));
  assert.ok(pieces.length >= 2);
  assert.ok(pieces.every((s) => s.open === LONG));
  const app = render(<LinesView lines={lines} scroll={0} rows={10} keys="" hoverOpen={LONG} />);
  const frame = (app.lastFrame() ?? '').split('\n');
  assert.ok(frame.filter((l) => l.includes('\x1b[7m')).length >= 2, 'both lines inverse');
  app.unmount();
});

test('each link kind carries its target: markdown link, bare URL, absolute path, history line, node report', () => {
  const md = renderMarkdown('See [the PR](https://github.com/o/r/pull/9), https://x.org/a and /work/notes/log.md.', 80, {dir: '/work'}).lines.flat();
  assert.deepEqual([...new Set(md.filter((s) => s.open).map((s) => s.open))], [URL, 'https://x.org/a', '/work/notes/log.md']);
  assert.deepEqual(linkSegs('gate failed: see /work/r/gate.log').filter((s) => s.open).map((s) => s.open), ['/work/r/gate.log']);
  const lane = FIXTURE.lanes.find((l) => l.nodes.length > 0) as Lane;
  const node = lane.nodes[0];
  assert.ok(node);
  const withLinks: Lane = {...lane, lane_file: '/work/lanes/x.json', recent: [`12:00 ${node.node} wrote /work/r/hist.md`],
    nodes: lane.nodes.map((n, i) => (i === 0 ? {...n, ref: LONG} : n))};
  const graph = detailLines(withLinks, 'graph', FIXTURE.now, 60, 0, {graphNode: node.node}).flat();
  const opens = new Set(graph.filter((s) => s.open).map((s) => s.open));
  assert.ok(opens.has(LONG), 'the node report path');
  assert.ok(opens.has('/work/r/hist.md'), 'a path in a history line');
});

test('linkHint: the whole target, also of a cut path; none without a link', () => {
  assert.equal(linkHint(LONG), `click or Ctrl+click opens ${LONG}`);
  assert.equal(linkHint(null), '');
});

const IMPL = '/work/example-app/reports/impl.md';
const MD = '# Impl\n\nSee [the PR](https://github.com/o/r/pull/9) and /work/notes/log.md.\n';
const doc: ReportDoc = {path: IMPL, state: 'ok', text: MD, cut: false, size: MD.length};
const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const withRefs: Lane = {...base, nodes: base.nodes.map((n, i) => (i === 0 ? {...n, ref: 'reports/impl.md'} : n))};

function ctxFor(state: PanelState): Context {
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'rate-limit' ? withRefs : l))};
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 98});
  const layout = panelLayout(100, 30, state.mode, 0, state.zoom);
  const d = layout.detail;
  const view = d ? reportView(withRefs, d.width, 0, doc) : null;
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 30,
    detail: view && d ? {total: view.lines.length, rows: d.height - 4} : NO_EXTENT, popup: NO_EXTENT, layout, columns: 100, report: doc, headings: []};
}

test('update: hover on a report link sets hoverLink and the pointer; off it clears; a click and a Ctrl+click open it', () => {
  const state: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'report'};
  const ctx = ctxFor(state);
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines: readonly Line[] = reportView(withRefs, d.width, 0, doc).lines;
  const at = lines.findIndex((l) => lineText(l).includes('the PR'));
  const col = d.left + lineText(lines[at] ?? []).indexOf('the PR') + 1;
  const line = d.top + 3 + at;
  const [on] = update(state, {type: 'hover', line, col}, ctx);
  assert.equal(on.hoverLink, URL);
  assert.equal(on.pointer, 'pointer');
  assert.equal(update(on, {type: 'hover', line, col: col + 1}, ctx)[0], on, 'the same link: no new state');
  assert.equal(update(on, {type: 'hover', line: d.top + 3 + 2, col: d.left}, ctx)[0].hoverLink, null);
  for (const chunk of ['\x1b[<0;1;1M', '\x1b[<16;1;1M']) {
    const [click] = mouseIntents(chunk, 1, 1).map((i) => (i.type === 'click' ? {...i, line, col} : i));
    assert.ok(click);
    assert.deepEqual(update(state, click, ctx)[1], {type: 'openUrl', url: URL});
  }
});
