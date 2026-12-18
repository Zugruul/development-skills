// The command time percentiles of a pctl stream (references/monitor.md, "The pctl record"): one
// appended record a check, {t: "pctl", ts, wins: {<window>: {<kind>: {p50, p75, p95, p99, n}}}}, the
// values in ms. The plugin-health monitor pushes it (stream op-times) for the windows 1h (the last
// hour) and all (since the monitor's start). Pure data: the parser, the kept checks and the rows.

/** The windows a record may hold, in the order the pane switches them. */
export const PCTL_WINDOWS = ['1h', 'all'] as const;
export type PctlWindow = (typeof PCTL_WINDOWS)[number];
export const PCTL_WINDOW_LABEL: Readonly<Record<PctlWindow, string>> = {'1h': 'last hour', all: 'since the start'};
/** The checks a stream keeps in memory (a 15 min check: about 5 days). */
export const PCTL_MAX = 500;
/** The target for one operation, ms: a value over it is red, over half of it amber. */
export const PCTL_TARGET_MS = 5000;
/** Under this sample count p95 and p99 are rough: dim and marked "~". */
export const PCTL_MIN_N = 20;
/** The kinds a window keeps, at most. */
export const PCTL_KINDS_MAX = 32;

export interface PctlRow {
  readonly p50: number;
  readonly p75: number;
  readonly p95: number;
  readonly p99: number;
  readonly n: number;
}
export interface PctlCheck {
  readonly ts: number;
  readonly wins: Readonly<Partial<Record<PctlWindow, Readonly<Record<string, PctlRow>>>>>;
}

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const fin = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v) && v >= 0;
const KIND_RE = /^[A-Za-z0-9:._-]{1,64}$/;

/** One pctl record's windows; null when it holds no valid row. A row with a value that is no finite number ≥ 0 is left out. */
export function parsePctl(r: Record<string, unknown>, ts: number): PctlCheck | null {
  if (!isObj(r['wins'])) return null;
  const wins: Partial<Record<PctlWindow, Record<string, PctlRow>>> = {};
  let any = false;
  for (const w of PCTL_WINDOWS) {
    const raw = r['wins'][w];
    if (!isObj(raw)) continue;
    const rows: Record<string, PctlRow> = {};
    for (const [k, v] of Object.entries(raw).slice(0, PCTL_KINDS_MAX)) {
      if (!KIND_RE.test(k) || !isObj(v)) continue;
      const {p50, p75, p95, p99, n} = v;
      if (!fin(p50) || !fin(p75) || !fin(p95) || !fin(p99) || !fin(n)) continue;
      rows[k] = {p50, p75, p95, p99, n: Math.floor(n)};
      any = true;
    }
    wins[w] = rows;
  }
  return any ? {ts, wins} : null;
}

/** The order of the known kinds: the ticks, the hooks, then the commands; the rest after them by name. */
const ORDER = ['full-tick', 'lane-tick', 'hook:', 'lane-write', 'resume', 'close', 'notify', 'brief-send', 'panel-refresh'];
const rank = (k: string): number => {
  const i = ORDER.findIndex((o) => (o.endsWith(':') ? k.startsWith(o) : k === o));
  return i < 0 ? ORDER.length : i;
};

/** The kinds of the newest check's window, in the pane's order. */
export function pctlKinds(checks: readonly PctlCheck[], win: PctlWindow): string[] {
  const last = checks[checks.length - 1]?.wins[win];
  if (!last) return [];
  return Object.keys(last).sort((a, b) => rank(a) - rank(b) || (a < b ? -1 : a > b ? 1 : 0));
}

/** The value of one kind and percentile over the checks, oldest first (null: that check has no row for it). */
export function pctlSeries(checks: readonly PctlCheck[], win: PctlWindow, kind: string, p: 'p50' | 'p95'): (number | null)[] {
  return checks.map((c) => c.wins[win]?.[kind]?.[p] ?? null);
}

/** The tone word of a value: over the target, over half of it, else normal. */
export function pctlLevel(ms: number): 'over' | 'near' | 'ok' {
  return ms > PCTL_TARGET_MS ? 'over' : ms >= PCTL_TARGET_MS / 2 ? 'near' : 'ok';
}

/** A value in ms as short text: 850ms, 3.2s, 12s, 16m. */
export function pctlText(ms: number): string {
  if (ms < 1000) return `${Math.round(ms)}ms`;
  const s = ms / 1000;
  if (s < 10) return `${s.toFixed(1)}s`;
  if (s < 600) return `${Math.round(s)}s`;
  return `${Math.round(s / 60)}m`;
}
