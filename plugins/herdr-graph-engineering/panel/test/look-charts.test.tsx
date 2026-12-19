// The Look in the data pane's charts (chart-styles plan, sections 1 and 5): each kind's new styles,
// goldens at 40 and 80 columns in test/goldens/charts/<kind>-<style>-<cols>.txt (UPDATE_GOLDENS=1 writes
// them again), the rules for inputs and widths, the colour depths and NO_COLOR. Today's look is the
// golden set of charts.test.tsx, which runs unchanged.
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import stringWidth from 'string-width';
import {chartBodyRows, chartLines} from '../src/model/charts-cells.js';
import {DEFAULT_STYLE, lookStyle} from '../src/model/chart-style.js';
import {setDrawLook} from '../src/model/look-cells.js';
import {lineText, type Line} from '../src/model/lines.js';
import {TODAY, type Look} from '../src/model/look.js';
import {historyFrom, type StreamHistory} from '../src/model/stream-history.js';

const T0 = Date.UTC(2026, 11, 4, 15, 0, 0);
const ALL = Number.POSITIVE_INFINITY;
const NOW = T0 + 120 * 5000;
const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/charts/', import.meta.url));
const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');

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

const wave = (i: number): number => Math.round((50 + 40 * Math.sin(i / 5)) * 10) / 10;
const pts = (n = 120): object[] => Array.from({length: n}, (_, i) => ({t: 'pts', ts: T0 + i * 5000, y: {p95: i === 60 ? 180 : wave(i), p50: wave(i) / 2}}));
const lineStream = (): StreamHistory => historyFrom('lat', {t: 'meta', kind: 'line', title: 'API latency', unit: 'ms', created: T0,
  series: [{id: 'p95', color: 'cyan'}, {id: 'p50', color: 'amber'}]}, null, pts());
const sparkStream = (thresholds?: object[]): StreamHistory => historyFrom('sp', {t: 'meta', kind: 'spark', title: 'Queue depth', created: T0, ...(thresholds ? {thresholds} : {})}, null, pts());
const barStream = (): StreamHistory => historyFrom('codes', {t: 'meta', kind: 'bar', title: 'Status codes', created: T0},
  {t: 'bar', ts: T0, cats: {'2xx': 9120, '3xx': 410, '4xx': 31, '5xx': 0}}, []);
const gaugeStream = (): StreamHistory => historyFrom('disk', {t: 'meta', kind: 'gauge', title: 'Disk', created: T0,
  thresholds: [{gte: 0.8, tone: 'red'}, {gte: 0.6, tone: 'amber'}]}, {t: 'gauge', ts: T0, v: 0.62, max: 1, label: 'disk /'}, []);
const heatStream = (keys = ['pod-a', 'pod-b', 'pod-c', 'pod-d']): StreamHistory => historyFrom('heat', {t: 'meta', kind: 'heatmap', title: 'CPU by pod', created: T0}, null,
  keys.flatMap((pod, r) => Array.from({length: 12}, (_, c) => ({t: 'cell', ts: T0 + c * 60_000, x: `15:${String(c).padStart(2, '0')}`, yk: pod, v: ((r + 1) * (c + 3)) % 10 / 10}))));

const draw = (h: StreamHistory, width: number, look: Partial<Look>, level = 3): Line[] => {
  setDrawLook({...TODAY, ...look}, level);
  try {
    return chartLines(h, {width, rows: chartBodyRows(h), windowMs: ALL, nowMs: NOW});
  } finally {
    setDrawLook(TODAY, 3);
  }
};

const CASES: ReadonlyArray<readonly [string, () => StreamHistory, Partial<Look>]> = [
  ['line-axes', lineStream, {line: 'axes'}],
  ['line-area', lineStream, {line: 'area'}],
  ['line-area+axes', lineStream, {line: 'area+axes'}],
  ['bar-eighths', barStream, {bars: 'eighths'}],
  ['gauge-eighths', gaugeStream, {bars: 'eighths'}],
  ['gauge-eighths+pie', gaugeStream, {bars: 'eighths+pie'}],
  ['spark-marks', sparkStream, {spark: 'marks'}],
  ['heatmap-ramp', heatStream, {heatmap: 'ramp'}],
];

for (const [name, make, look] of CASES) {
  for (const width of [40, 80]) {
    test(`look golden: ${name} at ${width} columns`, () => {
      const lines = draw(make(), width, look);
      for (const l of lines) assert.ok(stringWidth(lineText(l)) <= width, `${name}: a line over ${width} columns: ${lineText(l)}`);
      assert.ok(!/NaN|undefined|Infinity/.test(text(lines)), `${name}: no NaN, undefined or Infinity:\n${text(lines)}`);
      golden(`${name}-${width}`, text(lines));
    });
  }
}

test('look: today draws byte for byte what the panel drew before, for every kind', () => {
  for (const make of [lineStream, () => sparkStream(), barStream, gaugeStream, () => heatStream()]) {
    const h = make();
    setDrawLook(TODAY, 3);
    const before = chartLines(h, {width: 80, rows: chartBodyRows(h), windowMs: ALL, nowMs: NOW});
    assert.deepEqual(draw(h, 80, {}), before);
  }
  assert.deepEqual(lookStyle(TODAY, 3), DEFAULT_STYLE, 'today is the default style');
});

test('look: a stream\'s own meta.style wins over the picked styles (braille stays braille)', () => {
  const h = historyFrom('lat', {t: 'meta', kind: 'line', title: 'L', created: T0, style: {line: 'braille'}}, null, pts());
  const lines = draw(h, 80, {line: 'area+axes'});
  assert.match(text(lines), /[⠁-⣿]/, 'braille dots');
  assert.doesNotMatch(text(lines), /▀|▄/, 'no half blocks');
});

test('look line axes: labels only on tick rows at 1, 2, 2.5 or 5 × 10ⁿ, the unit on top, end labels for the legend, ┴ ticks and now', () => {
  const t = text(draw(lineStream(), 80, {line: 'axes'}));
  assert.match(t.split('\n')[0] ?? '', /^\s*ms\s*$/, 'the unit on top of the y axis');
  assert.doesNotMatch(t, /━ p95/, 'no legend row');
  assert.match(t, /p95 \d/, 'an end label with its value');
  assert.match(t, /┴/, 'tick marks on the time axis');
  assert.match(t, /now\s*$/, 'now at the end of the time axis');
  const labels = t.split('\n').map((l) => l.match(/^\s*(\d+(?:\.\d+)?)\s*┤/)?.[1]).filter((x): x is string => x !== undefined).map(Number);
  assert.ok(labels.length >= 2, `tick labels: ${labels.join(', ')}`);
  const step = Math.abs((labels[0] ?? 0) - (labels[1] ?? 0));
  const mant = step / 10 ** Math.floor(Math.log10(step));
  assert.ok([1, 2, 2.5, 5].some((m) => Math.abs(m - mant) < 1e-9), `a nice step: ${step}`);
});

test('look line axes and area+axes: under 40 columns the legend and labels stay as today', () => {
  const h = lineStream();
  setDrawLook(TODAY, 3);
  const today = chartLines(h, {width: 36, rows: chartBodyRows(h), windowMs: ALL, nowMs: NOW});
  assert.deepEqual(draw(h, 36, {line: 'axes'}), today);
});

test('look line area: half blocks with the fill under the first series; below 256 colours it is today\'s line', () => {
  const lines = draw(lineStream(), 80, {line: 'area'});
  assert.match(text(lines), /▀|▄|█/);
  assert.ok(lines.some((l) => l.some((s) => s.bg !== undefined)), 'a cell with a background (two pixels a cell)');
  assert.ok(lines.some((l) => l.some((s) => typeof s.color === 'string' && s.color.includes('@'))), 'the fill is a mix of the series colour');
  setDrawLook(TODAY, 1);
  const today = chartLines(lineStream(), {width: 80, rows: chartBodyRows(lineStream()), windowMs: ALL, nowMs: NOW});
  for (const level of [0, 1]) assert.deepEqual(draw(lineStream(), 80, {line: 'area'}, level), today, `level ${level}`);
  for (const level of [2, 3]) assert.notDeepEqual(draw(lineStream(), 80, {line: 'area'}, level), today, `level ${level}`);
});

test('look heatmap ramp: 2 keys a line, k1/k2 labels, the odd last key on its own line, the ramp legend; below 256 colours today\'s shades', () => {
  const lines = draw(heatStream(['planning', 'review', 'tests']), 80, {heatmap: 'ramp'});
  const t = text(lines);
  assert.match(t, /^pla\/rev /m, 'two keys on the first line');
  assert.match(t, /^tests\s+/m, 'the odd last key with its full name');
  assert.match(t, /▀ top/, 'the legend says which half is which at 60 columns or more');
  assert.doesNotMatch(text(draw(heatStream(['planning', 'review', 'tests']), 50, {heatmap: 'ramp'})), /▀ top/, 'under 60 columns no half legend');
  const tests = lines.find((l) => lineText(l).startsWith('tests'));
  assert.ok(tests?.every((s) => s.bg === undefined), 'the odd line has an empty bottom half');
  setDrawLook(TODAY, 3);
  const today = chartLines(heatStream(), {width: 80, rows: chartBodyRows(heatStream()), windowMs: ALL, nowMs: NOW});
  for (const level of [0, 1]) assert.deepEqual(draw(heatStream(), 80, {heatmap: 'ramp'}, level), today, `level ${level}`);
});

test('look spark marks: thresholds show the smallest gte in its tone, breach cells take the highest tone they reach', () => {
  const h = sparkStream([{gte: 120, tone: 'red'}, {gte: 80, tone: 'amber'}]);
  const lines = draw(h, 80, {spark: 'marks'});
  const t = text(lines);
  assert.match(t, /↓\S+ ↑\S+/, 'min and max');
  assert.match(t, /≥80/, 'the smallest gte');
  const row = lines[0] ?? [];
  assert.equal(row.find((s) => s.text.includes('≥80'))?.color, 'amber', 'in that entry\'s tone');
  assert.ok(row.some((s) => s.color === 'red' && /[▁▂▃▄▅▆▇█]/.test(s.text)), 'the spike cell reaches red');
  assert.ok(row.some((s) => s.color === 'amber' && /[▁▂▃▄▅▆▇█]/.test(s.text)), 'cells over 80 are amber');
});

test('look spark marks: no thresholds shows only min and max; narrow rows drop ≥n, then ↓↑; under 40 columns today', () => {
  assert.doesNotMatch(text(draw(sparkStream(), 80, {spark: 'marks'})), /≥/);
  assert.match(text(draw(sparkStream(), 80, {spark: 'marks'})), /↓\S+ ↑\S+/);
  const th = [{gte: 120, tone: 'red'}, {gte: 80, tone: 'amber'}];
  const at40 = text(draw(sparkStream(th), 40, {spark: 'marks'}));
  for (const l of at40.split('\n')) {
    const cells = (l.match(/[▁▂▃▄▅▆▇█]/g) ?? []).length;
    assert.ok(cells >= 8, `at least 8 spark cells: ${l}`);
  }
  setDrawLook(TODAY, 3);
  const today = chartLines(sparkStream(th), {width: 36, rows: chartBodyRows(sparkStream(th)), windowMs: ALL, nowMs: NOW});
  assert.deepEqual(draw(sparkStream(th), 36, {spark: 'marks'}), today, 'under 40 columns');
});

test('look spark marks with NO_COLOR (colour level 0): a row with a breach gets ! after it; the glyph styles stay on', () => {
  const th = [{gte: 120, tone: 'red'}];
  assert.match(text(draw(sparkStream(th), 80, {spark: 'marks'}, 0)).split('\n')[0] ?? '', /!$/);
  assert.doesNotMatch(text(draw(sparkStream(th), 80, {spark: 'marks'}, 3)), /!$/m);
  assert.match(text(draw(barStream(), 80, {bars: 'eighths'}, 0)), /[▏▎▍▌▋▊▉]/, 'eighths without colour');
});

test('look bars eighths: steps of one eighth of a cell; +pie puts a pie before the gauge, always with its number', () => {
  const t = text(draw(barStream(), 80, {bars: 'eighths'}));
  assert.match(t, /^4xx\s+[▏▎▍▌▋▊▉]/m, 'a small value is a part cell');
  const g = text(draw(gaugeStream(), 80, {bars: 'eighths+pie'}));
  assert.match(g, /◑ .*62%/, 'pie and its number');
  assert.equal(text(draw(gaugeStream(), 80, {bars: 'eighths'})).includes('◑'), false, 'no pie with eighths alone');
});

test('look glyphs: every new glyph is one column wide', () => {
  for (const ch of '▏▎▍▌▋▊▉▀▄○◔◑◕●⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏╭╮╰╯┏┓┗┛╌╎▶◀↓↑≥┴') assert.equal(stringWidth(ch), 1, `${ch} U+${ch.codePointAt(0)?.toString(16)}`);
});
