// The chart kinds of the data pane (plan section 3, slice S3): line on asciichart (one or more series),
// the braille style, spark, bar, gauge, heatmap, scatter; every look from model/chart-style.ts;
// downsampling with min and max per bucket; the 1-minute summary for a window that raw points do not
// cover; NaN and empty series. Goldens per kind and width, with the default style and one changed style,
// in test/goldens/charts/ (UPDATE_GOLDENS=1 writes them again after a look change).
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {downsample, linePick, windowData, type Col} from '../src/model/charts.js';
import {chartBodyRows, chartLines} from '../src/model/charts-cells.js';
import {DEFAULT_STYLE, formatY, styleOf} from '../src/model/chart-style.js';
import {gridLines, streamBody, zoomLines, type DataViewState} from '../src/model/data-view.js';
import {lineText, type Line} from '../src/model/lines.js';
import {historyFrom, RAW_MAX, type StreamHistory} from '../src/model/stream-history.js';
import {mockStreamLanes, MockStreams} from '../src/source/mock-streams.js';
import type {LaneData} from '../src/source/repo-streams.js';
import {DataApp} from '../src/ui/DataApp.js';

const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
const ALL = Number.POSITIVE_INFINITY;
const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/charts/', import.meta.url));
const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function golden(name: string, actual: string): void {
  const file = `${GOLDEN_DIR}${name}.txt`;
  if (process.env['UPDATE_GOLDENS']) {
    mkdirSync(GOLDEN_DIR, {recursive: true});
    writeFileSync(file, `${actual}\n`);
    return;
  }
  assert.ok(existsSync(file), `golden ${name} is missing: run the test with UPDATE_GOLDENS=1 and check the file`);
  assert.equal(actual, readFileSync(file, 'utf8').replace(/\n$/, ''), `golden ${name}`);
}

// 120 points 5 s apart (10 min): a wave, with a spike at i = 60
const wave = (i: number): number => Math.round((50 + 40 * Math.sin(i / 5)) * 10) / 10;
const pts = (n = 120, extra: (i: number) => object = () => ({})): object[] =>
  Array.from({length: n}, (_, i) => ({t: 'pts', ts: T0 + i * 5000, y: {p95: i === 60 ? 180 : wave(i), p50: wave(i) / 2}, ...extra(i)}));
const NOW = T0 + 120 * 5000;

const lineStream = (style?: object): StreamHistory => historyFrom('lat', {t: 'meta', kind: 'line', title: 'API latency', unit: 'ms', created: T0,
  series: [{id: 'p95', color: 'cyan'}, {id: 'p50', color: 'amber'}], ...(style ? {style} : {})}, null, pts());
const scatterStream = (style?: object): StreamHistory => historyFrom('sc', {t: 'meta', kind: 'scatter', title: 'Request times', unit: 's', created: T0, ...(style ? {style} : {})}, null,
  Array.from({length: 80}, (_, i) => ({t: 'pt', ts: T0 + i * 7000, y: (i * 37) % 23 / 10})));
const sparkStream = (style?: object): StreamHistory => historyFrom('sp', {t: 'meta', kind: 'spark', title: 'Queue depth', created: T0, ...(style ? {style} : {})}, null, pts());
const barStream = (style?: object): StreamHistory => historyFrom('codes', {t: 'meta', kind: 'bar', title: 'Status codes', created: T0, ...(style ? {style} : {})},
  {t: 'bar', ts: T0, cats: {'2xx': 9120, '3xx': 410, '4xx': 31, '5xx': 0}}, []);
const gaugeStream = (style?: object): StreamHistory => historyFrom('disk', {t: 'meta', kind: 'gauge', title: 'Disk', created: T0,
  thresholds: [{gte: 0.8, tone: 'red'}, {gte: 0.6, tone: 'amber'}], ...(style ? {style} : {})}, {t: 'gauge', ts: T0, v: 0.62, max: 1, label: 'disk /'}, []);
const heatStream = (style?: object): StreamHistory => historyFrom('heat', {t: 'meta', kind: 'heatmap', title: 'CPU by pod', created: T0, ...(style ? {style} : {})}, null,
  ['pod-a', 'pod-b', 'pod-c'].flatMap((pod, r) => Array.from({length: 12}, (_, c) => ({t: 'cell', ts: T0 + c * 60_000, x: `15:${String(c).padStart(2, '0')}`, yk: pod, v: ((r + 1) * (c + 3)) % 10 / 10}))));

const CHANGED = {height: 4, format: 'si', colors: ['green', 'red'], spark: '_-=#', bar: '#.', gauge: '=-', heatmap: '.:*@', decimals: 0};
const KINDS: ReadonlyArray<readonly [string, (style?: object) => StreamHistory]> = [
  ['line', lineStream], ['braille', (s) => lineStream({line: 'braille', ...s})], ['scatter', scatterStream],
  ['spark', sparkStream], ['bar', barStream], ['gauge', gaugeStream], ['heatmap', heatStream],
];

for (const [kind, make] of KINDS) {
  for (const width of [40, 80]) {
    test(`golden: ${kind} at ${width} columns, the default style and one changed style`, () => {
      for (const [name, style] of [['default', undefined], ['changed', CHANGED]] as const) {
        const h = make(style);
        const lines = chartLines(h, {width, rows: chartBodyRows(h), windowMs: ALL, nowMs: NOW});
        for (const l of lines) assert.ok(lineText(l).length <= width, `${kind} ${name}: a line over ${width} columns: ${lineText(l)}`);
        assert.ok(!/NaN|undefined|Infinity/.test(text(lines)), `${kind} ${name}: no NaN, undefined or Infinity:\n${text(lines)}`);
        golden(`${kind}-${width}-${name}`, text(lines));
      }
    });
  }
}

test('every chart kind fits a narrow card (12 and 20 columns) and few rows without throwing', () => {
  for (const [kind, make] of KINDS) {
    for (const width of [12, 20]) {
      for (const rows of [2, 4]) {
        const lines = chartLines(make(), {width, rows, windowMs: ALL, nowMs: NOW});
        assert.ok(lines.length >= 1 && lines.length <= rows, `${kind} at ${width}×${rows}: ${lines.length} lines`);
        for (const l of lines) assert.ok(lineText(l).length <= width, `${kind} at ${width}: ${lineText(l)}`);
      }
    }
  }
});

test('line: asciichart draws more than one series, each in its colour, with a legend', () => {
  const lines = chartLines(lineStream(), {width: 80, rows: chartBodyRows(lineStream()), windowMs: ALL, nowMs: NOW});
  const glyph = /[─│╭╮╯╰┼]/;
  const colours = new Set(lines.flatMap((l) => l.filter((s) => glyph.test(s.text) && s.color).map((s) => s.color)));
  assert.ok(colours.has('cyan') && colours.has('amber'), `p95 cyan and p50 amber (meta.series colours): ${[...colours].join(', ')}`);
  assert.ok(lines.some((l) => /p95/.test(lineText(l)) && /p50/.test(lineText(l))), `a legend names both series:\n${text(lines)}`);
  assert.ok(lines.some((l) => /180/.test(lineText(l))), `the y labels reach the spike (180):\n${text(lines)}`);
  assert.ok(lines.some((l) => /15:00/.test(lineText(l)) && /15:09/.test(lineText(l))), `the time axis below names the first and the last time:\n${text(lines)}`);
});

test('line: the y labels follow the style: 1 decimal by default, SI with format si, the unit with unit_pos label', () => {
  assert.equal(formatY(412.5, DEFAULT_STYLE), '412.5');
  assert.equal(formatY(12_345, styleOf({style: {format: 'si'}})), '12.3k');
  assert.equal(formatY(2_500_000, styleOf({style: {format: 'si'}})), '2.5M');
  assert.equal(formatY(7, styleOf({style: {decimals: 0}})), '7');
  const lines = chartLines(lineStream({unit_pos: 'label'}), {width: 80, rows: 10, windowMs: ALL, nowMs: NOW});
  assert.ok(lines.some((l) => /ms ┤/.test(lineText(l)) || /ms┤/.test(lineText(l))), `the unit beside the y labels:\n${text(lines)}`);
});

test('the braille style: dots of U+2800-U+28FF, no asciichart glyph, a spike stays visible', () => {
  const h = lineStream({line: 'braille'});
  const lines = chartLines(h, {width: 60, rows: 10, windowMs: ALL, nowMs: NOW});
  const all = text(lines);
  assert.match(all, /[⠁-⣿]/, 'braille dots');
  assert.doesNotMatch(all, /[╭╮╯╰]/, 'no asciichart corner');
  assert.match(all, /180/, 'the top label is the spike');
  // the top plot row holds a dot: the spike reaches it
  const top = lines.find((l) => /180/.test(lineText(l)));
  assert.match(lineText(top ?? []), /[⠁-⣿]/, `the spike's dot in the top row: ${lineText(top ?? [])}`);
});

test('scatter: braille dots, no connecting line', () => {
  const lines = chartLines(scatterStream(), {width: 60, rows: 8, windowMs: ALL, nowMs: NOW});
  assert.match(text(lines), /[⠁-⣿]/);
  assert.doesNotMatch(text(lines), /[╭╮╯╰─]{3}/);
});

test('downsampling keeps the min and the max of each bucket, so a spike and a dip stay visible', () => {
  const cols: Col[] = Array.from({length: 1000}, (_, i) => {
    const y = i === 500 ? 999 : i === 700 ? -999 : i % 10;
    return {ts: T0 + i * 1000, min: y, max: y, last: y};
  });
  const out = downsample(cols, 40, T0, T0 + 999_000);
  assert.equal(out.length, 40);
  assert.equal(Math.max(...out.map((c) => c.max)), 999);
  assert.equal(Math.min(...out.map((c) => c.min)), -999);
  for (const c of out) assert.ok(c.min <= c.last && c.last <= c.max, `min ≤ last ≤ max: ${JSON.stringify(c)}`);
  const picked = linePick(out);
  assert.ok(picked.includes(999) && picked.includes(-999), 'the line keeps the spike and the dip');
});

test('downsampling: an empty bucket is a gap (NaN), never a made-up value; fewer points than columns stay as they are', () => {
  const cols: Col[] = [{ts: T0, min: 1, max: 1, last: 1}, {ts: T0 + 10_000, min: 2, max: 2, last: 2}, {ts: T0 + 60_000, min: 3, max: 3, last: 3}];
  const out = downsample(cols, 30, T0, T0 + 60_000);
  assert.ok(out.some((c) => Number.isNaN(c.last)), 'a gap');
  assert.deepEqual(out.filter((c) => !Number.isNaN(c.last)).map((c) => c.last), [1, 2, 3]);
  assert.deepEqual(downsample(cols, 2, T0, T0 + 60_000).map((c) => c.max), [2, 3]);
});

test('a gap in a line series is drawn as a gap, without NaN text and without a throw', () => {
  const recs = [...Array.from({length: 20}, (_, i) => ({t: 'pt', ts: T0 + i * 1000, y: i})), ...Array.from({length: 20}, (_, i) => ({t: 'pt', ts: T0 + 600_000 + i * 1000, y: 20 - i}))];
  const h = historyFrom('gap', {t: 'meta', kind: 'line', title: 'Gap'}, null, recs);
  for (const line of ['asciichart', 'braille']) {
    const lines = chartLines(historyFrom('gap', {t: 'meta', kind: 'line', title: 'Gap', style: {line}}, null, recs), {width: 60, rows: 8, windowMs: ALL, nowMs: T0 + 620_000});
    assert.ok(!/NaN|undefined/.test(text(lines)), `${line}:\n${text(lines)}`);
  }
  assert.ok(h.points.get('value')?.length === 40);
});

test('an empty series: "no points", for every chart kind', () => {
  for (const kind of ['line', 'spark', 'scatter', 'heatmap']) {
    const h = historyFrom('e', {t: 'meta', kind, title: 'Empty'}, null, []);
    assert.match(text(chartLines(h, {width: 40, rows: 6, windowMs: ALL, nowMs: NOW})), /no points/, kind);
  }
  for (const kind of ['bar', 'gauge']) {
    const h = historyFrom('e', {t: 'meta', kind, title: 'Empty'}, null, []);
    assert.match(text(chartLines(h, {width: 40, rows: 6, windowMs: ALL, nowMs: NOW})), /no value yet/, kind);
  }
});

test('a flat series (every value the same) draws one level, no division by zero', () => {
  const h = historyFrom('flat', {t: 'meta', kind: 'line', title: 'Flat'}, null, Array.from({length: 30}, (_, i) => ({t: 'pt', ts: T0 + i * 1000, y: 5})));
  for (const line of ['asciichart', 'braille']) {
    const lines = chartLines({...h, meta: {...h.meta, style: {line}}}, {width: 50, rows: 8, windowMs: ALL, nowMs: T0 + 30_000});
    assert.ok(!/NaN|Infinity/.test(text(lines)), `${line}:\n${text(lines)}`);
    assert.match(text(lines), /5\.0/);
  }
});

test('summary buckets: a window older than the raw points draws from the 1-minute summary, and its spike stays', () => {
  // 3,000 points a second apart (50 min): raw keeps the last 2,000; the spike at i = 100 is only in the summary
  const recs = Array.from({length: 3000}, (_, i) => ({t: 'pt', ts: T0 + i * 1000, y: i === 100 ? 500 : 10 + (i % 7)}));
  const h = historyFrom('long', {t: 'meta', kind: 'line', title: 'Long'}, null, recs);
  assert.equal(h.points.get('value')?.length, RAW_MAX);
  const now = T0 + 3000 * 1000;
  const all = windowData(h, ALL, now);
  assert.equal(all.from, 'summary');
  assert.equal(Math.max(...[...all.series.values()].flat().map((c) => c.max)), 500, 'the summary keeps the spike');
  const five = windowData(h, 5 * 60_000, now);
  assert.equal(five.from, 'raw');
  assert.ok([...five.series.values()].flat().every((c) => c.ts >= now - 5 * 60_000), 'only the window');
  assert.match(text(chartLines(h, {width: 60, rows: 10, windowMs: ALL, nowMs: now})), /500/);
});

test('spark: one row a series, scaled from min to max, with its last value; the style picks the characters', () => {
  const lines = chartLines(sparkStream(), {width: 60, rows: 4, windowMs: ALL, nowMs: NOW});
  assert.equal(lines.length, 2);
  assert.match(lineText(lines[0] ?? []), /^p95 +[▁▂▃▄▅▆▇█]+ +/);
  assert.match(lineText(lines[0] ?? []), /█/, 'the spike is the full block');
  const changed = chartLines(sparkStream({spark: '_-=#'}), {width: 60, rows: 4, windowMs: ALL, nowMs: NOW});
  assert.match(lineText(changed[0] ?? []), /^p95 +[_\-=#]+ +/);
});

test('bar: horizontal bars by category, the longest for the largest, the value after it', () => {
  const lines = chartLines(barStream(), {width: 50, rows: 6, windowMs: ALL, nowMs: NOW});
  const row = (k: string): string => lineText(lines.find((l) => lineText(l).startsWith(k)) ?? []);
  assert.match(row('2xx'), /█+ 9,?120$/);
  assert.ok((row('2xx').match(/█/g) ?? []).length > (row('3xx').match(/█/g) ?? []).length);
  assert.match(row('4xx'), /▏ 31$/, 'a value below one cell still shows the tail character');
  assert.match(row('5xx'), / 0$/);
});

test('gauge: one meter line, its tone from meta.thresholds', () => {
  const lines = chartLines(gaugeStream(), {width: 50, rows: 2, windowMs: ALL, nowMs: NOW});
  assert.equal(lines.length, 1);
  assert.match(lineText(lines[0] ?? []), /disk \/ █+░+ 62%/);
  assert.ok((lines[0] ?? []).some((s) => s.text.includes('█') && s.color === 'amber'), '0.62 ≥ 0.6: amber');
  const red = historyFrom('d', {t: 'meta', kind: 'gauge', thresholds: [{gte: 0.8, tone: 'red'}]}, {t: 'gauge', ts: T0, v: 0.9, max: 1}, []);
  assert.ok((chartLines(red, {width: 50, rows: 2, windowMs: ALL, nowMs: NOW})[0] ?? []).some((s) => s.text.includes('█') && s.color === 'red'));
});

test('heatmap: a row per key, a column per x in arrival order, shades from min to max, the x labels below', () => {
  const h = heatStream();
  assert.equal(h.points.get('pod-a')?.[0]?.x, '15:00', 'a cell keeps its x');
  const lines = chartLines(h, {width: 60, rows: 6, windowMs: ALL, nowMs: NOW});
  const rows = lines.filter((l) => /^pod-/.test(lineText(l)));
  assert.equal(rows.length, 3);
  for (const r of rows) assert.match(lineText(r), /^pod-[abc] [ ░▒▓█]{12}$/);
  assert.ok(lines.some((l) => /15:00/.test(lineText(l))), `x labels:\n${text(lines)}`);
});

test('meta.style keeps only known keys, finite numbers, known names and text of at most 16 characters', () => {
  const s = styleOf({style: {height: 6, format: 'si', bogus: 1, colors: ['red', 'nope', 'green'], line: 'fancy', spark: 'x'.repeat(40), padding: Number.NaN, decimals: 2, box: true, title_pos: 'bottom', unit_pos: 'label'}});
  assert.equal(s.height, 6);
  assert.equal(s.format, 'si');
  assert.equal('bogus' in s, false);
  assert.deepEqual(s.colors, ['red', 'green']);
  assert.equal(s.line, DEFAULT_STYLE.line, 'an unknown line style is ignored');
  assert.equal(s.spark, DEFAULT_STYLE.spark, 'text over 16 characters is ignored');
  assert.equal(s.padding, DEFAULT_STYLE.padding, 'NaN is no number');
  assert.equal(s.decimals, 2);
  assert.equal(s.box, true);
  assert.equal(s.title_pos, 'bottom');
  assert.equal(s.unit_pos, 'label');
  assert.equal(styleOf({style: {height: 500}}).height, 30, 'the height is capped');
  assert.equal(styleOf({style: 'tall'}).height, DEFAULT_STYLE.height, 'a style that is no object is ignored');
  assert.equal(styleOf(null).height, 8, 'the first look: height 8');
});

test('box: the chart in a frame; title_pos bottom: the card title under the chart', () => {
  const lines = chartLines(lineStream({box: true}), {width: 60, rows: 12, windowMs: ALL, nowMs: NOW});
  assert.match(lineText(lines[0] ?? []), /^┌─+┐$/);
  assert.match(lineText(lines[lines.length - 1] ?? []), /^└─+┘$/);
  const v: DataViewState = {tab: 'all', focus: 0, zoom: false, windowMs: ALL, filter: '', minLevel: 'debug', follow: true, rowScroll: 0};
  const lane: LaneData = {lane: 'mon', closed: false, gone: false, streams: [lineStream({title_pos: 'bottom'})], dropped: 0, updated: T0};
  const grid = gridLines([lane], v, NOW, 80, 40).lines.map(lineText);
  const title = grid.findIndex((l) => /API latency/.test(l));
  const axis = grid.findIndex((l) => /15:00/.test(l));
  assert.ok(axis >= 0 && title > axis, `the title after the chart:\n${grid.join('\n')}`);
});

test('the data pane draws charts: a line card with the unit in its title, taller than a text card; zoom grows the chart', () => {
  const v: DataViewState = {tab: 'mon', focus: 0, zoom: false, windowMs: ALL, filter: '', minLevel: 'debug', follow: true, rowScroll: 0};
  const h = lineStream();
  const lane: LaneData = {lane: 'mon', closed: false, gone: false, streams: [h], dropped: 0, updated: T0};
  const grid = gridLines([lane], v, NOW, 100, 40).lines.map(lineText);
  assert.ok(grid.some((l) => /API latency \(ms\)/.test(l)), `the unit in the title:\n${grid.join('\n')}`);
  assert.ok(grid.filter((l) => /┤|┼/.test(l)).length >= DEFAULT_STYLE.height, `a plot of height ${DEFAULT_STYLE.height}:\n${grid.join('\n')}`);
  const zoom = zoomLines({lane, stream: h}, {...v, zoom: true}, NOW, 100, 40).map(lineText);
  assert.ok(zoom.filter((l) => /┤|┼/.test(l)).length > 20, `zoom fills the pane:\n${zoom.join('\n')}`);
  assert.ok(streamBody(h, v, NOW, 60).length > 1, 'the body of a chart stream is the chart');
});

test('the window key changes what a chart draws: 5m holds only the last 5 minutes', () => {
  const v: DataViewState = {tab: 'mon', focus: 0, zoom: false, windowMs: 5 * 60_000, filter: '', minLevel: 'debug', follow: true, rowScroll: 0};
  const lines = streamBody(lineStream(), v, NOW, 80).map(lineText);
  assert.ok(lines.some((l) => /15:05/.test(l)) && !lines.some((l) => /15:00/.test(l)), `the axis starts at 15:05:\n${lines.join('\n')}`);
});

test('live redraw: a new record changes the chart on screen', async () => {
  const h = lineStream();
  const lane: LaneData = {lane: 'mon', closed: false, gone: false, streams: [h], dropped: 0, updated: T0};
  let snap = {lanes: [lane]};
  const subs = new Set<() => void>();
  const feed = {current: () => snap, subscribe: (cb: () => void) => { subs.add(cb); return () => subs.delete(cb); }, start() {}, stop() {}, setOrder() {}};
  const r = render(<DataApp repo="/r" feedFor={() => feed} select={null} initialLane="mon" size={{columns: 100, rows: 40}} onClose={() => {}} />);
  await sleep(50);
  assert.ok(!strip(r.lastFrame()).includes('950'));
  const h2 = historyFrom('lat', h.meta, null, [...pts(), {t: 'pts', ts: NOW + 1000, y: {p95: 950, p50: 1}}]);
  snap = {lanes: [{...lane, streams: [h2]}]};
  for (const s of subs) s();
  await sleep(80);
  assert.match(strip(r.lastFrame()), /950/, 'the new top label');
  r.unmount();
});

test('--mock-streams: a fixture with every chart kind, the braille style included', () => {
  const lanes = mockStreamLanes(NOW);
  const kinds = new Set(lanes.flatMap((l) => l.streams.map((s) => s.kind)));
  for (const k of ['line', 'spark', 'bar', 'gauge', 'heatmap', 'scatter']) assert.ok(kinds.has(k as never), `the fixture has ${k}`);
  assert.ok(lanes.some((l) => l.streams.some((s) => (s.meta?.['style'] as {line?: string} | undefined)?.line === 'braille')), 'a braille line');
  const feed = new MockStreams(NOW);
  assert.equal(feed.current().lanes.length, lanes.length);
});

// ---- review round 1 ----

const AXIS = /[┤┼│]/;
const plotRows = (lines: readonly Line[]): string[] => lines.map(lineText).filter((l) => AXIS.test(l));

test('review 1: every y label of an axis has one width and one format, so the plot rows stay aligned (asciichart and braille)', () => {
  const recs = Array.from({length: 60}, (_, i) => ({t: 'pt', ts: T0 + i * 5000, y: -12000 + i * 400}));
  for (const line of ['asciichart', 'braille']) {
    const h = historyFrom('wide', {t: 'meta', kind: 'line', title: 'Wide', style: {line}}, null, recs);
    const rows = plotRows(chartLines(h, {width: 60, rows: 12, windowMs: ALL, nowMs: T0 + 300_000}));
    assert.ok(rows.length >= 5, `${line}: plot rows:\n${rows.join('\n')}`);
    const cols = new Set(rows.map((r) => r.search(AXIS)));
    assert.equal(cols.size, 1, `${line}: the axis in one column:\n${rows.join('\n')}`);
    const labels = rows.map((r) => r.slice(0, r.search(AXIS)).trim()).filter(Boolean);
    const si = labels.filter((l) => /[kMGT]$/.test(l));
    assert.ok(si.length === 0 || si.length === labels.length, `${line}: all SI or all fixed: ${labels.join(' ')}`);
  }
});

// 30 points 5 s apart, each up to 0.9 s early or late: no point is missing
const jitter = (s: string): object[] => Array.from({length: 30}, (_, i) => ({t: 'pt', ts: T0 + i * 5000 + (((i * 7919) % 19) - 9) * 100, s, y: wave(i * 3)}));
/** The plot columns (after the axis) from the first drawn to the last drawn that hold no character in any row. */
function emptyColumns(rows: readonly string[]): number[] {
  const at = rows[0]?.search(AXIS) ?? 0;
  const cells = rows.map((r) => [...r.slice(at + 1)]);
  const w = Math.max(...cells.map((c) => c.length));
  const used = Array.from({length: w}, (_, c) => cells.some((r) => (r[c] ?? ' ') !== ' '));
  const first = used.indexOf(true);
  const last = used.lastIndexOf(true);
  return used.map((u, c) => (!u && c > first && c < last ? c : -1)).filter((c) => c >= 0);
}

test('review 2: jittered points draw one joined line: no false gap in asciichart, braille or spark', () => {
  for (const line of ['asciichart', 'braille']) {
    const h = historyFrom('j', {t: 'meta', kind: 'line', title: 'Jitter', style: {line}}, null, jitter('v'));
    const rows = plotRows(chartLines(h, {width: 60, rows: 10, windowMs: ALL, nowMs: T0 + 150_000}));
    assert.deepEqual(emptyColumns(rows), [], `${line}: no empty column inside the line:\n${rows.join('\n')}`);
  }
  const sp = historyFrom('j', {t: 'meta', kind: 'spark', title: 'Jitter'}, null, jitter('v'));
  const row = lineText(chartLines(sp, {width: 60, rows: 2, windowMs: ALL, nowMs: T0 + 150_000})[0] ?? []);
  assert.match(row, /^v [▁▂▃▄▅▆▇█]+ \S+$/, `spark: no blank inside: ${row}`);
});

test('review 2: a real gap (no points for 10 minutes) stays a gap', () => {
  const recs = [...Array.from({length: 20}, (_, i) => ({t: 'pt', ts: T0 + i * 1000, y: i})), ...Array.from({length: 20}, (_, i) => ({t: 'pt', ts: T0 + 600_000 + i * 1000, y: 20 - i}))];
  for (const line of ['asciichart', 'braille']) {
    const h = historyFrom('gap', {t: 'meta', kind: 'line', title: 'Gap', style: {line}}, null, recs);
    const rows = plotRows(chartLines(h, {width: 60, rows: 8, windowMs: ALL, nowMs: T0 + 620_000}));
    assert.ok(emptyColumns(rows).length > 5, `${line}: the gap is empty columns:\n${rows.join('\n')}`);
  }
});

test('review 3: a short window has no two equal labels on its time axis', () => {
  const h = historyFrom('short', {t: 'meta', kind: 'line', title: 'Short'}, null, Array.from({length: 60}, (_, i) => ({t: 'pt', ts: T0 + i * 1000, y: i % 7})));
  const lines = chartLines(h, {width: 80, rows: 12, windowMs: ALL, nowMs: T0 + 60_000}).map(lineText);
  const axis = lines[lines.length - 1] ?? '';
  const labels = axis.trim().split(/\s+/);
  assert.ok(labels.length >= 2, `labels: ${axis}`);
  assert.equal(new Set(labels).size, labels.length, `no repeated label: ${axis}`);
});

test('review 4: a heatmap cost does not grow with its column labels: 16 keys × 2,000 cells with 2,000 labels cost under 15× those with 20 labels (median of 7, interleaved)', () => {
  // about 3× from the larger rows and the sort of 2,000 labels; the old code scanned every label for each
  // point (O(points × labels)): about 50×
  const make = (labels: number): StreamHistory => historyFrom('big', {t: 'meta', kind: 'heatmap', title: 'Big'}, null,
    Array.from({length: 16}, (_, k) => Array.from({length: 2000}, (_, i) => ({t: 'cell', ts: T0 + i * 1000, x: `x${i % labels}`, yk: `key-${k}`, v: (i * (k + 1)) % 10}))).flat());
  const many = make(2000);
  const few = make(20);
  const time = (h: StreamHistory): number => { const t = performance.now(); chartLines(h, {width: 70, rows: 18, windowMs: ALL, nowMs: T0 + 2_000_000}); return performance.now() - t; };
  const a: number[] = [];
  const b: number[] = [];
  for (let i = 0; i < 7; i++) { a.push(time(many)); b.push(time(few)); }
  a.sort((x, y) => x - y);
  b.sort((x, y) => x - y);
  const ratio = (a[3] ?? 0) / Math.max(0.05, b[3] ?? 0);
  assert.ok(ratio < 15, `2,000 labels ${a[3]?.toFixed(2)} ms, 20 labels ${b[3]?.toFixed(2)} ms: ratio ${ratio.toFixed(1)}`);
});
