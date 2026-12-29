// The graph tab of the details lists the open pull requests of the lane above the map, with the words,
// signs and colours of the lists. Every name is invented. UPDATE_GOLDENS=1 writes test/goldens/detail-prs/ again.
import assert from 'node:assert/strict';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {prLabel, prTone} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {epicsScreen} from '../src/model/epics.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText, type Line} from '../src/model/lines.js';
import {targetAt} from '../src/model/targets-cells.js';
import type {FlowPost, Lane} from '../src/model/types.js';
import {INK_MAP} from '../src/state/hit.js';
import {DETAIL_TABS} from '../src/state/intent.js';
import {GARDEN, lane, LANES, lanesOf, NOW, read} from './epics-fixture.js';

type Pr = Lane['prs'][number];
const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/detail-prs/', import.meta.url));
const pr = (number: number, extra: Partial<Pr> = {}, repo = 'acme/garden'): Pr =>
  ({number, url: `https://forge.invalid/${repo}/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc', ...extra});
const DRAFT = pr(712, {isDraft: true, checks: 'pending'});
const READY = pr(715, {checks: 'fail'});
const MERGED = pr(709, {state: 'MERGED', checks: 'pass'});
const CLOSED = pr(710, {state: 'CLOSED'});
const nodes = ['paint', 'review'].map((node, i): Lane['nodes'][number] => ({
  node, status: i ? 'waiting' : 'running', result: '', retries: 0, needs: i ? ['paint'] : [], when: '', retry: null, agent: '', live: '', ref: '', human: null, gate: null, progress: '',
  started_at: i ? null : '2026-03-20T11:00:00Z', ended_at: null, role: 'implementer', loops: [], runs: [], runs_total: 0,
}));
const POST: FlowPost = {pr: null, error: null, events: [], events_total: 0, checks: [], checks_total: null, ci_state: null, reviews: null, threads: null, ready: null, queue: null, bump: null, merge: null};
const fence = (prs: readonly Pr[], section: Lane['section'] = 'working', extra: Partial<Lane> = {}): Lane => lane('paint-fence', section, {
  pattern_name: 'pair', nodes, prs, why: 'paint-fence: node paint runs', next_step: {station: 'paint', kind: 'node', waits_for: 'runs'},
  flow: {states: [{state: 'working', since: '2026-03-20T11:00:00Z', until: null}], states_total: 1, post: POST}, ...extra,
});
const PAUSED = fence([DRAFT], 'paused', {paused: {by: 'orchestrator', text: 'waits for dry weather', at: '2026-03-20T09:03:00Z'}});
const linesOf = (l: Lane, width: number, opts: Parameters<typeof detailLines>[5] = {height: 40}): Line[] => detailLines(l, 'graph', NOW, width, 0, opts);
const text = (l: Lane, width = 108): string[] => linesOf(l, width).map((x) => lineText(x).trimEnd());

const CASES: Record<string, Lane> = {'two-open': fence([DRAFT, MERGED, READY]), 'merged-only': fence([MERGED]), none: fence([]), paused: PAUSED};
for (const [what, l] of Object.entries(CASES)) {
  for (const cols of [48, 110]) {
    test(`golden: the pull requests above the graph, ${what}, at ${cols} columns`, () => {
      const got = `${text(l, cols - 2).join('\n')}\n`;
      const file = `${GOLDEN_DIR}${what}-${cols}.txt`;
      if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, got); }
      assert.equal(got, readFileSync(file, 'utf8'));
    });
  }
}

test('the open ones, one a line, in the order of the lane, the same in a narrow and a wide pane', () => {
  for (const width of [46, 108]) {
    assert.deepEqual(text(fence([READY, MERGED, DRAFT, CLOSED]), width).slice(0, 4), ['PULL REQUESTS', `  ● ${prLabel(READY)}`, `  ● ${prLabel(DRAFT)}`, '']);
  }
  const unread = pr(720, {state: '' as Pr['state'], error: 'no answer'});
  assert.equal(text(fence([unread]))[1], `  ● ${prLabel(unread)}`, 'a state that is not known is not hidden');
});

test('each line is drawn with the pieces of the epics screen, only the indent differs', () => {
  const l = fence([DRAFT, pr(3, {}, 'acme/shed')]);
  const screen = epicsScreen(read(GARDEN), lanesOf(LANES.map((x) => (x.lane === l.lane ? l : x))), new Set(['+t:garden#paint-fence']), '', NOW);
  const pieces = (lines: readonly Line[]): unknown[] => lines.filter((x) => x.some((s) => s.pr)).map((x) => x.filter((s) => s.pr).map(({text: t, pr: tone, open}) => ({t, tone, open})));
  const mine = pieces(linesOf(l, 108));
  assert.equal(mine.length, 2);
  assert.deepEqual(mine, pieces(epicsLines(screen, 108, 0, NOW).lines));
  assert.deepEqual(mine[0], [{t: '● ', tone: prTone(DRAFT), open: undefined}, {t: '#712', tone: prTone(DRAFT), open: DRAFT.url}, {t: prLabel(DRAFT).slice(4), tone: prTone(DRAFT), open: undefined}]);
  assert.match(lineText(linesOf(l, 108)[2] ?? []), /● shed#3 /, 'the name of another repository');
});

test('only merged and closed ones: one grey line, each number in its colour; no pull request: nothing', () => {
  const lines = linesOf(fence([MERGED, CLOSED]), 46);
  assert.deepEqual(lines.slice(0, 3).map(lineText), ['PULL REQUESTS', '  #709 merged · #710 closed', '']);
  assert.ok(lines[1]?.every((s) => !s.text.trim() || s.open || s.color === 'grey'));
  assert.deepEqual(lines[1]?.filter((s) => s.open).map((s) => s.color), ['purple', 'red']);
  assert.ok(!text(fence([])).some((x) => x.includes('PULL REQUESTS')));
  assert.notEqual(text(fence([]))[0], '');
});

test('below the pause of a paused lane, and on the graph tab only', () => {
  const t = text(PAUSED);
  assert.match(t[0] ?? '', /^‖ PAUSED/);
  assert.equal(t.indexOf('PULL REQUESTS'), t.indexOf('') + 1);
  for (const tab of DETAIL_TABS.filter((x) => x !== 'graph')) assert.ok(!detailLines(PAUSED, tab, NOW, 108).some((x) => lineText(x) === 'PULL REQUESTS'), tab);
});

test('clicks: the number opens, the words do not; the rows below the list stay right, also when scrolled', () => {
  for (const columns of [48, 110]) {
    for (const l of [CASES['two-open'] as Lane, PAUSED]) {
      const layout = panelLayout(columns, 60, 'detail', 0, true);
      const d = layout.detail!;
      const height = d.height - 4;
      const lines = linesOf(l, d.width, {height});
      const hit = (row: RegExp, part: string, detailScroll = 0) => {
        const at = lines.findIndex((x) => row.test(lineText(x)));
        assert.ok(at >= detailScroll, `no ${row}`);
        return targetAt({mode: 'detail', tab: 'graph', detailScroll}, {layout, lane: l, now: NOW}, d.top + 3 + at - detailScroll, d.left + lineText(lines[at]!).indexOf(part))?.intent;
      };
      assert.deepEqual(hit(/#712/, '#712'), {type: 'open', url: DRAFT.url});
      assert.equal(hit(/#712/, 'draft'), undefined);
      assert.deepEqual(hit(/map │ time/, 'time'), {type: 'graphView', view: 'time'});
      assert.deepEqual(hit(/│.*review.*│/, 'review'), {type: 'nodeSelect', node: 'review'});
      assert.deepEqual(hit(/#712/, '#712', 1), {type: 'open', url: DRAFT.url});
      const tall = linesOf(l, d.width, {height, mapLayout: 'tall'});
      assert.match(lineText(tall[INK_MAP.stationLine(l, NOW, d.width, height, 0, 'tall')] ?? []), /paint/);
    }
  }
});
