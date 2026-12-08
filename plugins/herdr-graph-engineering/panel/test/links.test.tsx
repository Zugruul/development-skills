// Every link of the detail (a segment with `open`): underlined, an OSC 8 hyperlink,
// bold + inverse under the mouse pointer (every piece of a wrapped link together),
// a footer hint with the whole target, and a click opens it. A Ctrl+click is Herdr's (its own link
// click): the panel takes no intent from it, so one Ctrl+click never acts twice.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {fileURLToPath} from 'node:url';
import chalk from 'chalk';
import {Box} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines, reportView} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {fitSegs, lineText, linkHint, seg, type Line} from '../src/model/lines.js';
import {linkSegs, renderMarkdown} from '../src/model/markdown-cells.js';
import type {ReportDoc} from '../src/model/report-doc.js';
import {buildRows, prLinkCols} from '../src/model/rows.js';
import {roundsPopup} from '../src/model/flow-cells.js';
import {popupTextWidth} from '../src/model/layout.js';
import {windowFor} from '../src/model/scroll.js';
import {popupBox} from '../src/model/targets-cells.js';
import {Popup} from '../src/ui/Popup.js';
import type {Lane} from '../src/model/types.js';
import {mouseIntents} from '../src/input/mouse.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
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

test('mouse: a plain click is a click; a Ctrl+click (ctrl bit 16), shift and meta clicks are not', () => {
  assert.deepEqual(mouseIntents('\x1b[<0;5;3M', 1), [{type: 'click', line: 2, col: 3}]);
  assert.deepEqual(mouseIntents('\x1b[<16;5;3M', 1), [], 'a Ctrl+click is left to Herdr, which opens pane links on it');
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

test('a pane mentioned in text gets a [go to] button that opens herdr-pane:<id>', () => {
  const segs = linkSegs('asked in wKH:p2, see `w1:p3`; not wKH:p2x or a/w1:p2');
  assert.deepEqual(segs.filter((s) => s.open).map((s) => [s.text, s.open]), [[' [go to]', 'herdr-pane:wKH:p2'], [' [go to]', 'herdr-pane:w1:p3']]);
  assert.match(segs.map((s) => s.text).join(''), /asked in wKH:p2 \[go to\], see w1:p3 \[go to\];/);
  const md = renderMarkdown('The impl agent waits in wKH:p2.', 80, {dir: '/work'}).lines.flat();
  assert.deepEqual(md.filter((s) => s.open).map((s) => s.open), ['herdr-pane:wKH:p2']);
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
  assert.equal(linkHint(LONG), `click opens ${LONG}`);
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

test('update: hover on a report link sets hoverLink and the pointer; off it clears; a click opens it, a Ctrl+click does nothing', () => {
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
  assert.deepEqual(mouseIntents('\x1b[<16;1;1M', 1, 1), [], 'a Ctrl+click: no intent');
    for (const chunk of ['\x1b[<0;1;1M']) {
    const [click] = mouseIntents(chunk, 1, 1).map((i) => (i.type === 'click' ? {...i, line, col} : i));
    assert.ok(click);
    assert.deepEqual(update(state, click, ctx)[1], {type: 'openUrl', url: URL});
  }
});

test('linkUrl: a path with # ? % and spaces is escaped, and the URL decodes to the same path', () => {
  for (const path of ['/tmp/a#b?.md', '/work/a b/100% done.md', '/work/q?x=1#top']) {
    const url = linkUrl(path);
    assert.ok(url.startsWith('file:///'), url);
    assert.doesNotMatch(url.slice('file://'.length), /[#? ]/, url);
    assert.equal(fileURLToPath(url), path);
    assert.equal(new globalThis.URL(url).hash, '');
    assert.equal(new globalThis.URL(url).search, '');
  }
});

test('a PR number opens on one plain click (a Ctrl+click does nothing), on a selected and an unselected row; the rest of the row only selects', () => {
  const width = 60;
  const rows = buildRows(FIXTURE, {width, flipped: new Set(), allClosed: false, filter: ''});
  const ctx: Context = {rows, lanes: new Map(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: rows.length,
    detail: NO_EXTENT, popup: NO_EXTENT, layout: {listTop: 0, listRows: rows.length, listWidth: width, detail: null}};
  const line = rows.findIndex((r) => r.kind === 'pr');
  const pr = rows[line];
  assert.ok(pr && pr.kind === 'pr');
  const unselected: PanelState = {...INITIAL, cursorId: rows.find((r) => r.kind === 'lane')?.id ?? null};
  assert.notEqual(unselected.cursorId, pr.id);
  const selected: PanelState = {...INITIAL, cursorId: pr.id};
  for (const state of [unselected, selected]) {
    assert.deepEqual(mouseIntents('\x1b[<16;7;1M', 1, 1), [], 'a Ctrl+click: no intent');
    for (const chunk of ['\x1b[<0;7;1M']) {
      const [click] = mouseIntents(chunk, 1, 1).map((i) => (i.type === 'click' ? {...i, line} : i));
      assert.ok(click && click.type === 'click');
      assert.equal(click.col, 6, 'the first column of the number');
      assert.deepEqual(update(state, click, ctx)[1], {type: 'openUrl', url: pr.url}, `${chunk} on ${state.cursorId}`);
    }
  }
  const off = prLinkCols(pr.label).to + 2;
  const [next, effect] = update(unselected, {type: 'click', line, col: off}, ctx);
  assert.equal(effect, null, 'off the number: a first click only selects');
  assert.equal(next.cursorId, pr.id);
});

test('the rounds popup link: a click (not a Ctrl+click) opens the lane history, also scrolled; hover shows its style', () => {
  const lane = FIXTURE.lanes.find((l) => l.lane_file && roundsPopup(l, FIXTURE.now, 0, 60).lines.some((x) => x.some((s) => s.open))) as Lane;
  assert.ok(lane, 'a fixture lane with a lane file');
  const columns = 100;
  const lines = roundsPopup(lane, FIXTURE.now, 0, popupTextWidth(columns)).lines;
  const at = lines.findIndex((x) => x.some((s) => s.open));
  for (const rows of [lines.length + 2, 3]) {
    const win = windowFor(lines.length, rows);
    const scroll = win.max; // the last lines show, the link line with them
    assert.ok(at >= scroll && at < scroll + win.rows, 'the link line shows');
    const popup = {kind: 'rounds' as const, key: laneKey(lane), station: 0, scroll};
    const state: PanelState = {...INITIAL, popup};
    const ctx: Context = {rows: [], lanes: new Map([[laneKey(lane), lane]]), listHeight: 30, detail: NO_EXTENT,
      popup: {total: lines.length, rows, lines}, layout: panelLayout(columns, 30, 'list', 0, false), columns, now: FIXTURE.now};
    const box = popupBox(state, ctx, columns);
    assert.ok(box);
    const line = box.top + 2 + (at - scroll);
    const col = box.textLeft + 1;
    assert.deepEqual(mouseIntents('\x1b[<16;1;1M', 1, 1), [], 'a Ctrl+click: no intent');
    for (const chunk of ['\x1b[<0;1;1M']) {
      const [click] = mouseIntents(chunk, 1, 1).map((i) => (i.type === 'click' ? {...i, line, col} : i));
      assert.ok(click);
      assert.deepEqual(update(state, click, ctx)[1], {type: 'openUrl', url: lane.lane_file}, `rows ${rows}`);
    }
    const [on] = update(state, {type: 'hover', line, col}, ctx);
    assert.equal(on.hoverLink, lane.lane_file);
    assert.equal(on.pointer, 'pointer');
    assert.equal(update(on, {type: 'hover', line: box.top + 1, col}, ctx)[0].hoverLink, null, 'the title is no link');
  }
  // the popup is drawn position absolute: a sized box around it gives it a place in the frame
  const app = render(<Box width={columns} height={34}><Popup popup={{kind: 'rounds', key: laneKey(lane), station: 0, scroll: 0}} lane={lane} columns={columns} listHeight={30}
    alertsAll={[]} message="" snap={FIXTURE} hoverLink={lane.lane_file} /></Box>);
  const frame = (app.lastFrame() ?? '').split('\n').find((l) => l.includes('open lane history') && l.includes('\x1b]8;')) ?? '';
  assert.match(frame, /\x1b\[7m/, 'the hovered link is inverse');
  app.unmount();
});
