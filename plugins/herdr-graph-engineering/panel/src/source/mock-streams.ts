// The --mock-streams preview (plan section 3, "Chart look: easy to adjust"): node dist/panel.mjs --data
// --mock-streams draws every chart kind from this fixture, with no repository, so a change of
// model/chart-style.ts can be seen in a pane before it merges.

import {historyFrom, type StreamHistory} from '../model/stream-history.js';
import type {DataFeed, DataSnapshot, LaneData} from './repo-streams.js';

const wave = (i: number, period: number, amp: number, base: number): number => Math.round((base + amp * Math.sin(i / period)) * 10) / 10;

/** One monitor with every chart kind (line in both styles, spark, bar, gauge, heatmap, scatter) and a log. */
export function mockStreamLanes(nowMs: number): LaneData[] {
  const n = 180;
  const t = (i: number, step = 5000): number => nowMs - (n - i) * step;
  const created = nowMs - 3_600_000;
  const s: StreamHistory[] = [
    historyFrom('latency', {t: 'meta', kind: 'line', title: 'API latency', unit: 'ms', created,
      series: [{id: 'p95', color: 'cyan'}, {id: 'p50', color: 'amber'}], thresholds: [{gte: 400, tone: 'amber'}]}, null,
    Array.from({length: n}, (_, i) => ({t: 'pts', ts: t(i), y: {p95: i === 120 ? 640 : wave(i, 9, 120, 300), p50: wave(i, 13, 40, 110)}}))),
    historyFrom('rps', {t: 'meta', kind: 'line', title: 'Requests', unit: 'req/s', created: created + 1, style: {line: 'braille'}}, null,
      Array.from({length: n}, (_, i) => ({t: 'pt', ts: t(i), s: 'rps', y: wave(i, 7, 800, 2400) + (i % 11) * 30}))),
    historyFrom('queue', {t: 'meta', kind: 'spark', title: 'Queue depth', created: created + 2}, null,
      Array.from({length: n}, (_, i) => ({t: 'pts', ts: t(i), y: {jobs: Math.max(0, wave(i, 5, 30, 25)), retries: Math.max(0, wave(i, 17, 4, 3))}}))),
    historyFrom('codes', {t: 'meta', kind: 'bar', title: 'Status codes', created: created + 3},
      {t: 'bar', ts: nowMs, cats: {'2xx': 9120, '3xx': 410, '4xx': 31, '5xx': 4}}, []),
    historyFrom('disk', {t: 'meta', kind: 'gauge', title: 'Disk', created: created + 4, thresholds: [{gte: 0.9, tone: 'red'}, {gte: 0.7, tone: 'amber'}]},
      {t: 'gauge', ts: nowMs, v: 0.74, max: 1, label: 'disk /'}, []),
    historyFrom('cpu', {t: 'meta', kind: 'heatmap', title: 'CPU by pod', created: created + 5}, null,
      ['api-1', 'api-2', 'api-3', 'worker'].flatMap((pod, r) => Array.from({length: 30}, (_, c) => ({t: 'cell', ts: t(c, 60_000), x: new Date(t(c, 60_000)).toTimeString().slice(0, 5), yk: pod, v: ((r + 2) * (c + 5)) % 13 / 13})))),
    historyFrom('times', {t: 'meta', kind: 'scatter', title: 'Job times', unit: 's', created: created + 6}, null,
      Array.from({length: 120}, (_, i) => ({t: 'pt', ts: t(i, 7000), s: 'job', y: ((i * 37) % 23) / 10 + (i % 17 === 0 ? 4 : 0)}))),
    historyFrom('op-times', {t: 'meta', kind: 'pctl', title: 'Command times', unit: 'ms', created: created + 8}, null,
      Array.from({length: 40}, (_, i) => {
        const row = (base: number, n: number): Record<string, number> => ({p50: base, p75: Math.round(base * 1.4), p95: Math.round(base * 2.2 + i * 40), p99: Math.round(base * 3 + i * 60), n});
        const w = (k: number): Record<string, Record<string, number>> => ({'full-tick': row(2100 + 30 * Math.sin(i / 3) * 10, 40 * k), 'lane-tick': row(900, 25 * k), 'hook:standup': row(300, 6 * k), 'lane-write': row(1200, 80 * k), resume: row(3200, 3 * k), 'brief-send': row(1800, 12 * k)});
        return {t: 'pctl', ts: t(i, 60_000), wins: {'1h': w(1), all: w(4)}};
      })),
    historyFrom('events', {t: 'meta', kind: 'log', title: 'Events', created: created + 7}, null,
      Array.from({length: 12}, (_, i) => ({t: 'log', ts: t(n - 12 + i), level: i % 5 === 4 ? 'warn' : 'info', src: 'api', msg: `request batch ${i + 1} served`}))),
  ];
  return [{lane: 'mock-monitor', closed: false, gone: false, streams: s, dropped: 0, updated: nowMs}];
}

/** A feed that serves the fixture and never changes. */
export class MockStreams implements DataFeed {
  private readonly snap: DataSnapshot;
  constructor(nowMs = Date.now()) { this.snap = {lanes: mockStreamLanes(nowMs)}; }
  current(): DataSnapshot { return this.snap; }
  subscribe(): () => void { return () => {}; }
  start(): void {}
  stop(): void {}
  setOrder(): void {}
}
