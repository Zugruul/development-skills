// PR 1 targets: numbered tabs (graph · report · act · info) drawn and hit-tested from one
// model, keys 1-6, badges, the narrow form with arrows, the report tab's file list, and the
// click origin taken from the layout.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText} from '../src/model/lines.js';
import {buildRows} from '../src/model/rows.js';
import {reportFiles} from '../src/model/targets.js';
import {tabSegments, targetAt} from '../src/model/targets-cells.js';
import type {Lane} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const withRefs: Lane = {...lane('rate-limit'), nodes: lane('rate-limit').nodes.map((n, i) =>
  i === 0 ? {...n, ref: 'reports/impl.md'} : i === 1 ? {...n, ref: '/abs/tests.md'} : i === 2 ? {...n, ref: 'https://github.com/o/r/pull/1'} : n)};

function ctxFor(state: PanelState, columns: number, height = 30, top = 0): Context {
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'rate-limit' ? withRefs : l))};
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, top)};
}

test('tab bar: numbered tabs with badges; the graph tab has a red dot when the lane asks', () => {
  assert.deepEqual(tabSegments(withRefs, 'graph', 80).map((s) => s.text), [' 1 graph ', ' 2 report·2 ', ' 3 act·11 ', ' 4 info ', ' 5 observability ', ' 6 standup ']);
  const asks = tabSegments(lane('checkout-retry'), 'graph', 80);
  assert.equal(asks[0]?.text, ' 1 graph● ');
  assert.equal(asks[0]?.dot, true);
});

test('tab bar below 45 columns: the active tab in full, the others as 3 letters, and ‹ › arrows', () => {
  const segs = tabSegments(withRefs, 'report', 40);
  assert.deepEqual(segs.map((s) => s.text), ['‹', ' gra ', ' 2 report·2 ', ' act ', ' inf ', ' obs ', ' sta ', '›']);
  assert.ok(segs.reduce((n, s) => n + s.text.length, 0) <= 40, 'it fits');
});

test('keys 1-4 jump to a tab; in the list they open the detail of the selected lane on it', () => {
  for (const [k, tab] of [['1', 'graph'], ['2', 'report'], ['3', 'activity'], ['4', 'info']] as const) {
    assert.deepEqual(keyToIntent(k, {} as Key, 'list'), {type: 'tabTo', tab});
  }
  const s = {...INITIAL, cursorId: `L${laneKey(withRefs)}`};
  const [opened] = update(s, {type: 'tabTo', tab: 'info'}, ctxFor(s, 80));
  assert.equal(opened.mode, 'detail');
  assert.equal(opened.tab, 'info');
  const [none] = update(INITIAL, {type: 'tabTo', tab: 'info'}, ctxFor(INITIAL, 80));
  assert.equal(none.mode, 'list', 'no lane selected: nothing opens');
});

test('target maps at 40, 80 and 120 columns: a click on each tab shows that tab', () => {
  for (const columns of [40, 80, 120]) {
    const s: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'graph'};
    const ctx = ctxFor(s, columns);
    const d = ctx.layout.detail;
    assert.ok(d);
    let x = 0;
    for (const seg of tabSegments(withRefs, 'graph', d.width)) {
      const t = targetAt(s, {layout: ctx.layout, lane: withRefs}, d.top + 1, d.left + x);
      if (seg.tab) {
        const [next] = update(s, {type: 'click', line: d.top + 1, col: d.left + x}, ctx);
        assert.equal(next.tab, seg.tab, `${columns} columns: ${seg.text}`);
        assert.ok(t, `a target on ${seg.text}`);
      }
      x += seg.text.length;
    }
  }
});

test('narrow tab bar: a click on ‹ or › steps the tab', () => {
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'report'};
  const ctx = ctxFor(s, 44);
  const d = ctx.layout.detail;
  assert.ok(d && d.width < 44);
  const [prev] = update(s, {type: 'click', line: d.top + 1, col: d.left}, ctx);
  assert.equal(prev.tab, 'graph');
  const width = tabSegments(withRefs, 'report', d.width).reduce((n, g) => n + g.text.length, 0);
  const [next] = update(s, {type: 'click', line: d.top + 1, col: d.left + width - 1}, ctx);
  assert.equal(next.tab, 'activity');
});

test('the click origin comes from the layout: a list two rows down maps line 2 to its first row', () => {
  const s = {...INITIAL};
  const ctx = ctxFor(s, 80, 30, 2);
  const first = ctx.rows.findIndex((r) => r.kind === 'title' || r.kind === 'lane' || r.kind === 'pr' || r.kind === 'prompt');
  const [picked] = update(s, {type: 'click', line: 2 + first, col: 4}, ctx);
  assert.equal(picked.cursorId, ctx.rows[first]?.id, 'the row under the click, counted from the list top');
  const [above] = update(s, {type: 'click', line: 1, col: 4}, ctx);
  assert.deepEqual(above, s, 'a click above the list does nothing');
});

test('report tab: the lane\'s report files in node order, a relative path joined to the lane root; URLs are not files', () => {
  assert.deepEqual(reportFiles(withRefs).map((f) => [f.node, f.path]), [['impl', '/work/example-app/reports/impl.md'], ['tests', '/abs/tests.md']]);
  const text = detailLines(withRefs, 'report', FIXTURE.now, 80).map(lineText).join('\n');
  assert.match(text, /impl\s+\/work\/example-app\/reports\/impl\.md/);
  assert.match(detailLines(lane('checkout-retry'), 'report', FIXTURE.now, 80).map(lineText).join('\n'), /No report file/);
});

test('report tab: a click on the file line opens that file', () => {
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'report', fileCursor: 1};
  const ctx = ctxFor(s, 80);
  const d = ctx.layout.detail;
  assert.ok(d);
  const body = d.top + 3; // header, tabs, blank row
  const lines = detailLines(withRefs, 'report', FIXTURE.now, d.width, 1).map(lineText);
  const at = lines.findIndex((l) => l.includes('/abs/tests.md'));
  const [, effect] = update(s, {type: 'click', line: body + at, col: d.left + (lines[at] ?? '').indexOf('/abs') + 1}, ctx);
  assert.deepEqual(effect, {type: 'openUrl', url: '/abs/tests.md'});
});

test('graph tab: the goal line is at the top, under the pull requests; the goals tab is gone', () => {
  const lines = detailLines(lane('rate-limit'), 'graph', FIXTURE.now, 80).map(lineText);
  assert.equal(lines[0], 'PULL REQUESTS');
  assert.match(lines[lines.indexOf('') + 1] ?? '', /◎ tests: The gate passes with the new limiter on/);
});

test('mounted: the tab bar shows the numbered tabs; key 2 shows the report tab', async () => {
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: 80, rows: 30}} mouse={false} />);
  for (const k of ['n', '\r']) { app.stdin.write(k); await new Promise((r) => setTimeout(r, 5)); }
  assert.match(strip(app.lastFrame()), /1 graph●\s+2 report\s+3 act·2\s+4 info/);
  app.stdin.write('2');
  await new Promise((r) => setTimeout(r, 5));
  assert.match(strip(app.lastFrame()), /No report file/);
  app.unmount();
});
