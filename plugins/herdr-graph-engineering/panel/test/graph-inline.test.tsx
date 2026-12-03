// The graph tab draws the lane graph as boxes inline, under the map or the time view, with a
// "Node: <name>" section for the selected node under them. < > and a click on a box select a
// node; the default is the running or last-started node. v does nothing in the graph tab now.
// A pane too narrow for the boxes shows the graph as text and says so in one dim line.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {detailBodyRows, panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {KEY_HELP, keyToIntent} from '../src/input/keys.js';
import {chosenNode, INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/update.js';

const text = (lines: readonly Line[]): string[] => lines.map(lineText);
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const nodeLine = (lines: readonly string[]): string => lines.find((l) => l.startsWith('Node: ')) ?? '';

function ctxFor(state: PanelState, columns = 100, height = 40): Context {
  const rows = buildRows(FIXTURE, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(FIXTURE.lanes.map((x) => [laneKey(x), x])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0, state.zoom), columns, now: FIXTURE.now, peers: FIXTURE.lanes};
}

test('graph tab: the map, a blank margin, the boxes, a blank margin, then Node: <selected>', () => {
  const t = text(detailLines(lane('checkout-retry'), 'graph', FIXTURE.now, 80, 0, {height: 20}));
  const sw = t.findIndex((l) => /map │ time$/.test(l));
  const head = t.findIndex((l) => /^graph \(click a box or < > to select a node\)/.test(l));
  const node = t.findIndex((l) => l.startsWith('Node: '));
  assert.ok(sw >= 0 && head > sw && node > head, t.join('\n'));
  assert.equal(t[head - 1], '', 'a blank margin above the boxes');
  assert.equal(t[node - 1], '', 'a blank margin above the node section');
  assert.ok(t.slice(head, node).some((l) => /┌─+┐/.test(l)) && t.slice(head, node).some((l) => l.includes('? impl')), 'the boxes');
  assert.equal(nodeLine(t), 'Node: impl', 'default: the last started node');
  assert.ok(t.some((l) => /^status +\? blocked/.test(l)) && t.some((l) => /^agent +claude-checkout-retry-impl/.test(l)), t.join('\n'));
  // the time view keeps the boxes and the node section under it
  const time = text(detailLines(lane('checkout-retry'), 'graph', FIXTURE.now, 80, 0, {graphView: 'time', height: 20}));
  assert.ok(time.some((l) => /map │ time$/.test(l)) && time.some((l) => l.startsWith('graph (click')) && nodeLine(time) === 'Node: impl');
});

test('default selection: the running node; a chosen node wins; the selected box is bold with an inverse label', () => {
  const l = lane('rate-limit');
  assert.equal(nodeLine(text(detailLines(l, 'graph', FIXTURE.now, 80, 0, {height: 20}))), 'Node: tests');
  const lines = detailLines(l, 'graph', FIXTURE.now, 80, 0, {height: 20, graphNode: 'review'});
  assert.equal(nodeLine(text(lines)), 'Node: review');
  const label = lines.flat().find((s) => s.node === 'review' && s.inverse);
  assert.ok(label && /review/.test(label.text) && label.bold, 'the selected label is inverse and bold');
  assert.ok(!lines.flat().some((s) => s.node === 'tests' && s.inverse), 'one box selected');
});

test('keys: < > step the selected node (wrapping) and the Node section follows; outside the graph tab they say where they act', () => {
  assert.deepEqual(keyToIntent('>', {} as Key, 'list'), {type: 'nodeStep', delta: 1});
  assert.deepEqual(keyToIntent('<', {} as Key, 'list'), {type: 'nodeStep', delta: -1});
  const l = lane('rate-limit');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'graph'};
  const [n1] = update(at, {type: 'nodeStep', delta: 1}, ctxFor(at));
  assert.equal(chosenNode(n1, l), 'review', 'from the running tests to review');
  assert.equal(nodeLine(text(detailLines(l, 'graph', FIXTURE.now, 80, 0, {height: 20, graphNode: chosenNode(n1, l)}))), 'Node: review');
  const [n2] = update(n1, {type: 'nodeStep', delta: 1}, ctxFor(n1));
  const [n3] = update(n2, {type: 'nodeStep', delta: 1}, ctxFor(n2));
  assert.equal(chosenNode(n3, l), 'impl', 'past the last node: the first');
  const [p] = update(at, {type: 'nodeStep', delta: -1}, ctxFor(at));
  assert.equal(chosenNode(p, l), 'impl');
  assert.equal(chosenNode(n1, lane('checkout-retry')), null, 'the choice is per lane');
  const rep: PanelState = {...at, tab: 'report'};
  const [r] = update(rep, {type: 'nodeStep', delta: 1}, ctxFor(rep));
  assert.equal(r.graphNode, null);
  assert.match(r.message, /graph tab/);
});

test('click: a box selects its node; the Node section changes', () => {
  const l = lane('rate-limit');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'graph'};
  const ctx = ctxFor(at);
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines = detailLines(l, 'graph', FIXTURE.now, d.width, 0, {height: detailBodyRows(d.height), station: at.station, peers: FIXTURE.lanes});
  const row = lines.findIndex((x) => x.some((s) => s.node === 'review' && s.text.includes('review')));
  assert.ok(row >= 0, text(lines).join('\n'));
  const col = lineText(lines[row] ?? []).indexOf('review');
  const scrolled: PanelState = {...at, detailScroll: row};
  const [s] = update(scrolled, {type: 'click', line: d.top + 3, col: d.left + col}, ctxFor(scrolled));
  assert.equal(chosenNode(s, l), 'review');
  assert.equal(nodeLine(text(detailLines(l, 'graph', FIXTURE.now, d.width, 0, {height: 20, graphNode: chosenNode(s, l)}))), 'Node: review');
  // a click beside the boxes selects nothing
  const [n] = update(scrolled, {type: 'click', line: d.top + 3, col: d.left + d.width - 2}, ctxFor(scrolled));
  assert.equal(n.graphNode, null);
});

test('v: nothing in the graph tab or the list; the report tab still toggles the mermaid source; the help has no box view', () => {
  const l = lane('checkout-retry');
  const at: PanelState = {...INITIAL, cursorId: `L${laneKey(l)}`, mode: 'detail', tab: 'graph'};
  const [g] = update(at, {type: 'boxes'}, ctxFor(at));
  assert.equal(g, at, 'graph tab: the same state');
  const list: PanelState = {...at, mode: 'list'};
  assert.equal(update(list, {type: 'boxes'}, ctxFor(list))[0], list, 'list: the same state');
  const act: PanelState = {...at, tab: 'activity'};
  assert.equal(update(act, {type: 'boxes'}, ctxFor(act))[0], act, 'act tab: the same state');
  const rep: PanelState = {...at, tab: 'report'};
  assert.equal(update(rep, {type: 'boxes'}, ctxFor(rep))[0].mermaidSource, true);
  const help = KEY_HELP.map(([k, v]) => `${k} ${v}`).join('\n');
  assert.doesNotMatch(help, /boxes of the lane graph/);
  assert.match(help, /< > graph tab: previous, next node/);
});

test('narrow: boxes wider than the pane: the graph as text, said in one dim line', () => {
  const l = lane('review-pr-790');
  const lines = detailLines(l, 'graph', FIXTURE.now, 11, 0, {height: 20});
  const t = text(lines);
  const at = t.findIndex((x) => /^the boxes/.test(x));
  assert.ok(at >= 0, t.join('\n'));
  assert.ok(lines[at]?.every((s) => s.color === 'dim'), 'dim');
  assert.ok(!t.some((x) => /^graph \(click/.test(x)), 'no boxes');
  assert.ok(t.slice(at).every((x) => x.length <= 11), 'every line of the fallback and the node section fits');
  assert.ok(t.slice(at).some((x) => /review/.test(x)) && t.some((x) => x.startsWith('Node:')), t.join('\n'));
});
