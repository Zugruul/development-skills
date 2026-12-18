// The command time percentiles of the data pane (a pctl stream, references/monitor.md "The pctl
// record"): the record parser, the table (bars on one shared scale with the 5 s line, red and "!" over
// 5 s, amber and "^" from 2.5 s, dim and "~" for p95 and p99 under n 20) and the sparkline of p50 and p95
// with the 5 s line, at a wide and a narrow width; the keys J K h of the data pane (named in its help).
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {cardHeight, streamBody, type DataViewState} from '../src/model/data-view.js';
import {lineText, type Line} from '../src/model/lines.js';
import {parsePctl, pctlKinds, pctlText, PCTL_MAX} from '../src/model/pctl.js';
import {pctlLines} from '../src/model/pctl-cells.js';
import {applyLine, historyFrom} from '../src/model/stream-history.js';
import type {DataFeed, DataSnapshot} from '../src/source/repo-streams.js';
import {DataApp} from '../src/ui/DataApp.js';
import {settle as sleep} from './budget.js';

const T0 = Date.UTC(2026, 11, 18, 7, 0, 0);
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const text = (lines: readonly Line[]): string[] => lines.map(lineText);
const row = (p50: number, p95: number, n: number): Record<string, number> => ({p50, p75: Math.round((p50 + p95) / 2), p95, p99: p95 + 800, n});
const recs = Array.from({length: 30}, (_, i) => ({t: 'pctl', ts: T0 + i * 300_000, wins: {
  '1h': {resume: row(5400, 7100, 25), 'full-tick': row(2000 + i * 50, 3800 + i * 80, 60), 'lane-tick': row(800, 1500, 40), 'hook:standup': row(300, 6200, 7)},
  all: {'full-tick': row(1900, 3600, 900)}}}));
const hist = () => historyFrom('op-times', {t: 'meta', kind: 'pctl', title: 'Command times', unit: 'ms'}, null, recs);
const VIEW: DataViewState = {tab: 'all', focus: 0, zoom: false, windowMs: 3_600_000, filter: '', minLevel: 'debug', follow: true, rowScroll: 0};
const segOf = (l: Line, re: RegExp): {text: string; color?: string} | undefined => l.find((s) => re.test(s.text));

test('the parser keeps the two windows and only valid rows; the stream keeps the last checks', () => {
  const c = parsePctl({wins: {'1h': {a: {p50: 1, p75: 2, p95: 3, p99: 4, n: 5.7}, 'b c': {p50: 1, p75: 1, p95: 1, p99: 1, n: 1}, d: {p50: -1, p75: 1, p95: 1, p99: 1, n: 1}, e: {p50: 1, p95: 1, p99: 1, n: 1}}, '5m': {a: {p50: 1, p75: 1, p95: 1, p99: 1, n: 1}}}}, 7);
  assert.deepEqual(c, {ts: 7, wins: {'1h': {a: {p50: 1, p75: 2, p95: 3, p99: 4, n: 5}}}});
  assert.equal(parsePctl({wins: {'1h': {}}}, 1), null, 'a check with no row is no check');
  assert.equal(parsePctl({wins: 3}, 1), null);
  const h = historyFrom('op', null, null, []);
  applyLine(h, JSON.stringify({t: 'pctl', ts: T0, wins: {'1h': {x: {p50: 1, p75: 1, p95: 1, p99: 1, n: 1}}}}));
  applyLine(h, '{"t":"pctl","wins":{"1h":{}}}');
  assert.equal(h.kind, 'pctl', 'the first pctl record sets the kind');
  assert.equal(h.pctl.length, 1);
  for (let i = 0; i < PCTL_MAX + 5; i++) applyLine(h, JSON.stringify({t: 'pctl', ts: T0 + i, wins: {all: {x: {p50: i, p75: i, p95: i, p99: i, n: 1}}}}));
  assert.equal(h.pctl.length, PCTL_MAX, `it keeps the last ${PCTL_MAX} checks`);
  assert.deepEqual(pctlKinds(hist().pctl, '1h'), ['full-tick', 'lane-tick', 'hook:standup', 'resume'], 'the ticks, the hooks, then the commands');
  assert.deepEqual([850, 3240, 12_400, 960_000].map(pctlText), ['850ms', '3.2s', '12s', '16m']);
});

for (const width of [100, 56]) {
  test(`the table and the sparkline at ${width} columns`, () => {
    const lines = streamBody(hist(), VIEW, T0 + 9_000_000, width, 40);
    const t = text(lines);
    for (const l of t) assert.ok([...l].length <= width, `fits ${width}: ${l}`);
    assert.match(t[0] ?? '', /^window last hour · 30 checks$/);
    assert.match(t[1] ?? '', /kind +p50 +p75 +p95 +p99 +n$/);
    const tick = lines.find((l) => lineText(l).includes('full-tick') && lineText(l).startsWith('>')) as Line;
    assert.ok(tick, 'the first row is selected (">")');
    // full-tick at the last check: p50 3450, p95 6120 (over 5 s), n 60
    assert.match(lineText(tick), /3\.5s\^/, 'from 2.5 s to 5 s: "^"');
    assert.equal(segOf(tick, /3\.5s/)?.color, 'amber');
    assert.match(lineText(tick), /6\.1s!/, 'over 5 s: "!"');
    assert.equal(segOf(tick, /6\.1s/)?.color, 'red');
    const hook = lines.find((l) => lineText(l).includes('hook')) as Line;
    assert.match(lineText(hook), / 300ms .*~6\.2s!.*~7\.0s! +7$/, 'n under 20: p95 and p99 marked "~", their level mark kept');
    assert.equal(segOf(hook, /~6\.2s/)?.color, 'dim');
    assert.equal(segOf(hook, /300ms/)?.color, undefined, 'p50 under 2.5 s: normal');
    const lane = t.find((l) => l.includes('lane-tick')) ?? '';
    assert.doesNotMatch(lane, /[~!^]/, 'no mark under 2.5 s with n 40');
    if (width === 100) {
      assert.match(lineText(tick), /█+┃/, 'a bar per value, the 5 s line on its scale');
      assert.match(t.join('\n'), /scale 0-8\.0s · ┃ 5s target · ! over 5s · \^ over 2\.5s · ~ n under 20/);
    } else {
      assert.doesNotMatch(lineText(tick), /┃/, 'narrow: no bars, the values stay');
      assert.match(t.join('\n'), /! >5s \^ >2\.5s ~ n<20/);
    }
    // the sparkline of the selected row: p50 █ and p95 ▒ over the checks, and the 5 s line
    const at = t.findIndex((l) => l === 'full-tick over the checks');
    assert.ok(at > 0, 'the sparkline names the selected row');
    const spark = t.slice(at + 1, at + 5);
    assert.match(spark[0] ?? '', /^ 7\.0s │/);
    assert.match(spark.join('\n'), /5s ┤─+▒+/, 'the 5 s line, with p95 over it at the end');
    assert.match(spark[3] ?? '', /^ {4}0 │█{30}$/, 'p50 fills the bottom row, one column a check');
    assert.match(t[at + 5] ?? '', /█ p50 3\.5s\^ {2}▒ p95 6\.1s! {2}─ 5s/);
  });
}

test('the selected row and the window', () => {
  const h = hist();
  const t = text(pctlLines(h, {row: 3, win: '1h'}, 80));
  assert.equal(t[0], 'window last hour · 30 checks');
  assert.ok(t.some((l) => l.startsWith('> resume')), 'row 3 is selected');
  assert.ok(t.includes('resume over the checks'));
  const all = text(pctlLines(h, {row: 9, win: 'all'}, 80));
  assert.match(all[0] ?? '', /window since the start/);
  assert.ok(all.some((l) => l.startsWith('> full-tick')), 'a row past the end is the last row');
  assert.ok(all.some((l) => / 900$/.test(l)));
  assert.ok(cardHeight(h) >= 1 + 2 + 4 + 1 + 1 + 4 + 1, 'the card is as tall as its table and sparkline');
});

class Feed implements DataFeed {
  constructor(private snap: DataSnapshot) {}
  current(): DataSnapshot { return this.snap; }
  subscribe(): () => void { return () => {}; }
  start(): void {}
  stop(): void {}
  setOrder(): void {}
}

test('the data pane: J and K move the row, h switches the window', async () => {
  const feed = new Feed({lanes: [{lane: 'mon', closed: false, gone: false, streams: [hist()], dropped: 0, updated: T0}]});
  const r = render(<DataApp repo="/r/a/.git" feedFor={() => feed} select={null} initialLane="mon" size={{columns: 100, rows: 50}} onClose={() => {}} />);
  await sleep(50);
  assert.match(strip(r.lastFrame()), /> full-tick/);
  r.stdin.write('J');
  await sleep(50);
  assert.match(strip(r.lastFrame()), /> lane-tick/);
  assert.match(strip(r.lastFrame()), /lane-tick over the checks/);
  r.stdin.write('K');
  r.stdin.write('K');
  await sleep(50);
  assert.match(strip(r.lastFrame()), /> resume/, 'K from the first row goes to the last');
  r.stdin.write('h');
  await sleep(50);
  assert.match(strip(r.lastFrame()), /window since the start/);
  r.stdin.write('?');
  await sleep(50);
  assert.match(strip(r.lastFrame()), /J K h +command times \(pctl\)/, 'the help names the keys');
  r.unmount();
});
