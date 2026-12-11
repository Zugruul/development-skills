// The Look (chart-styles plan, option A): a drawing style per chart kind (line, bars, spark, heatmap,
// diagrams, motion), each starting at today, picked in the Look popup (V) and kept in panel-ui.json
// under the key look. This file: the style record (model/look.ts) and its saved state (source/ui-state.ts).
process.env.TZ = 'UTC';
import assert from 'node:assert/strict';
import {mkdtempSync, readdirSync, readFileSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {isToday, LOOK_KINDS, LOOK_STYLES, needs256, parseLook, stepLook, TODAY, type Look} from '../src/model/look.js';
import {readLook, uiStatePath, writeGraphView, writeLook, writeMapLayout, writeScreen, writeStandupFolds} from '../src/source/ui-state.js';

const PICKED: Look = {line: 'area+axes', bars: 'eighths+pie', spark: 'marks', heatmap: 'today', diagrams: 'boxes', motion: 'spinner'};

test('look: six kinds, each with today (motion: off) first', () => {
  assert.deepEqual([...LOOK_KINDS], ['line', 'bars', 'spark', 'heatmap', 'diagrams', 'motion']);
  assert.deepEqual([...LOOK_STYLES.line], ['today', 'axes', 'area', 'area+axes']);
  assert.deepEqual([...LOOK_STYLES.bars], ['today', 'eighths', 'eighths+pie']);
  assert.deepEqual([...LOOK_STYLES.spark], ['today', 'marks']);
  assert.deepEqual([...LOOK_STYLES.heatmap], ['today', 'ramp']);
  assert.deepEqual([...LOOK_STYLES.diagrams], ['today', 'boxes']);
  assert.deepEqual([...LOOK_STYLES.motion], ['off', 'spinner']);
  assert.deepEqual(TODAY, {line: 'today', bars: 'today', spark: 'today', heatmap: 'today', diagrams: 'today', motion: 'off'});
  assert.ok(isToday(TODAY));
  assert.ok(!isToday(PICKED));
});

test('look: parseLook keeps known styles; a missing kind, an unknown style or a broken value is today for that kind', () => {
  assert.deepEqual(parseLook(PICKED), PICKED);
  assert.deepEqual(parseLook({line: 'area'}), {...TODAY, line: 'area'});
  assert.deepEqual(parseLook({line: 'pie', bars: 3, spark: 'marks', extra: 'x'}), {...TODAY, spark: 'marks'});
  for (const bad of [undefined, null, 'area', 7, ['area'], {}]) assert.deepEqual(parseLook(bad), TODAY, `${JSON.stringify(bad)}`);
});

test('look: stepLook steps one kind through its styles and wraps at both ends', () => {
  assert.equal(stepLook(TODAY, 'line', 1).line, 'axes');
  assert.equal(stepLook(TODAY, 'line', -1).line, 'area+axes');
  assert.equal(stepLook({...TODAY, motion: 'spinner'}, 'motion', 1).motion, 'off');
  assert.deepEqual(stepLook(TODAY, 'spark', 1), {...TODAY, spark: 'marks'}, 'the other kinds stay');
});

test('look: area, area+axes and ramp need 256 colours; the rest draw at any colour depth', () => {
  assert.ok(needs256('line', 'area'));
  assert.ok(needs256('line', 'area+axes'));
  assert.ok(needs256('heatmap', 'ramp'));
  for (const [k, s] of [['line', 'axes'], ['bars', 'eighths+pie'], ['spark', 'marks'], ['diagrams', 'boxes'], ['motion', 'spinner']] as const) assert.ok(!needs256(k, s), `${k} ${s}`);
});

test('look saved: writeLook then a fresh readLook gives the same styles; missing, broken or unknown is today', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-look-'));
  const path = uiStatePath({XDG_STATE_HOME: dir});
  assert.deepEqual(readLook(path), TODAY, 'no file: today');
  writeLook(path, PICKED);
  assert.deepEqual(readLook(path), PICKED);
  assert.deepEqual(JSON.parse(readFileSync(path, 'utf8'))['look'], PICKED, 'saved under the key look, per kind');
  assert.deepEqual(readdirSync(join(dir, 'herdr-graph')), ['panel-ui.json'], 'no temporary file left');
  writeFileSync(path, '{"look": {"line": "sparkles", "spark": "marks"}}');
  assert.deepEqual(readLook(path), {...TODAY, spark: 'marks'}, 'an unknown style is today for that kind');
  writeFileSync(path, '{broken');
  assert.deepEqual(readLook(path), TODAY, 'broken file');
  writeFileSync(path, '{"look": "boxes"}');
  assert.deepEqual(readLook(path), TODAY, 'not an object');
});

test('look saved: every other writer (t, map layout, screen, standup folds) keeps look, and writeLook keeps them', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-look-'));
  const path = uiStatePath({XDG_STATE_HOME: dir});
  writeLook(path, PICKED);
  writeGraphView(path, 'time');
  assert.deepEqual(readLook(path), PICKED, 'after t');
  writeMapLayout(path, 'wide');
  assert.deepEqual(readLook(path), PICKED, 'after the map layout');
  writeScreen(path, 'standup');
  assert.deepEqual(readLook(path), PICKED, 'after the screen');
  writeStandupFolds(path, ['day:2026-12-10']);
  assert.deepEqual(readLook(path), PICKED, 'after the standup folds');
  writeLook(path, {...PICKED, motion: 'off'});
  const saved = JSON.parse(readFileSync(path, 'utf8'));
  assert.deepEqual(saved, {graph_view: 'time', map_layout: 'wide', screen: 'standup', standup_collapsed: ['day:2026-12-10'], look: {...PICKED, motion: 'off'}});
});
