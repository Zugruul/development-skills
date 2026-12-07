// Times of a lane that has lived more than 24 h carry their date (stats.ts clockText, one helper
// for every time the panel draws), and the node history reads the whole history the view sends
// (audit), not only the last 10 lines (recent).

process.env.TZ = 'UTC';

import assert from 'node:assert/strict';
import {test} from 'node:test';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText, type Line} from '../src/model/lines.js';
import {clockText, laneOverDay, spansDay} from '../src/model/stats.js';
import type {Lane, MonitorFacts} from '../src/model/types.js';

const text = (lines: readonly Line[]): string => lines.map(lineText).join('\n');
const base = FIXTURE.lanes.find((l) => l.nodes.some((n) => n.node === 'impl')) as Lane;
const NOW = FIXTURE.now;
const nowMs = Date.parse(NOW);
const iso = (msBack: number): string => new Date(nowMs - msBack).toISOString().replace(/\.\d{3}Z$/, 'Z');
const H = 3_600_000;

/** A lane whose history goes back `hours`, with `n` impl lines, one every `hours / n`. */
function longLane(hours: number, n: number, extra: Partial<Lane> = {}): Lane {
  const audit = Array.from({length: n}, (_, i) => `${iso(((n - i) * hours * H) / n)} impl check ${i + 1}`);
  return {...base, state_since: iso(H), nodes: base.nodes.map((x) => ({...x, started_at: x.started_at ? iso(H) : x.started_at})), audit, recent: audit.slice(-10), ...extra};
}

const at = (l: Lane, i: number): string => (l.audit?.[i] ?? '').slice(0, 20);
const graph = (l: Lane): string => text(detailLines(l, 'graph', NOW, 120, 0, {graphNode: 'impl', peers: [l]}));

test('clockText: HH:MM under 24 h, MM-DD HH:MM over it, seconds on demand; spansDay at the 24 h line', () => {
  const t = '2026-12-04T12:48:32Z';
  assert.equal(clockText(t, false), '12:48');
  assert.equal(clockText(t, true), '12-04 12:48');
  assert.equal(clockText(Date.parse(t), true, true), '12-04 12:48:32');
  assert.equal(clockText('not a time', true), '?');
  assert.equal(spansDay(['2026-12-04T12:00:00Z', '2026-12-05T12:00:00Z']), false, 'exactly 24 h is not more');
  assert.equal(spansDay(['2026-12-04T12:00:00Z', '2026-12-05T12:01:00Z']), true);
  assert.equal(spansDay(['2026-12-04T12:00:00Z', null, 'bad']), false, 'one valid time is no span');
});

test('a lane older than 24 h: the node history shows dates, newest first, from the audit, with the older count', () => {
  const l = longLane(93, 15); // like the monitor: 3d 21h, many checks
  assert.equal(laneOverDay(l, NOW), true);
  const out = graph(l);
  const hist = out.slice(out.indexOf('history'));
  const first = clockText(at(l, 14), true);
  assert.match(first, /^\d\d-\d\d \d\d:\d\d$/);
  assert.ok(hist.includes(`${first} impl check 15`), `newest line first, dated:\n${hist}`);
  assert.ok(hist.indexOf('impl check 15') < hist.indexOf('impl check 6'), 'newest first');
  assert.ok(!hist.includes('impl check 5 '), 'only the newest 10 drawn');
  assert.ok(hist.includes('… 5 older lines: tab 3 activity'), 'the hidden lines are named');
  const act = text(detailLines(l, 'activity', NOW, 120));
  assert.ok(act.includes(`${clockText(at(l, 0), true)} impl check 1`), 'the activity tab holds every audit line, dated');
});

test('a lane under 24 h keeps plain HH:MM times', () => {
  const l = longLane(5, 3);
  assert.equal(laneOverDay(l, NOW), false);
  const out = graph(l);
  assert.ok(out.includes(`${clockText(at(l, 2), false)} impl check 3`), out);
  assert.doesNotMatch(out.slice(out.indexOf('history')), /\d\d-\d\d \d\d:\d\d impl/);
});

test('a monitor lane says its pushes and check data are in its data streams, not the history', () => {
  const monitor: MonitorFacts = {targets: 'engine', last_check: null, findings_open: 0, stopped: false, until: {text: 'stopped', ends_at: null, left_s: null}, streams: 3};
  const out = graph(longLane(93, 4, {monitor}));
  assert.ok(out.includes('pushes and check data: its data streams (3), not this history'), out);
  assert.ok(!graph(longLane(93, 4)).includes('pushes and check data'), 'only a monitor lane');
});
