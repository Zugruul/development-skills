// One rule for every scrollable window: when the lines do not fit, the last
// row is an indicator ("lines 4–12 of 30"), so the content gets one row less.

export interface Window {
  /** Rows that show content. */
  readonly rows: number;
  /** The largest first line. */
  readonly max: number;
  readonly scrollable: boolean;
}

export function windowFor(total: number, rows: number): Window {
  const r = Math.max(1, rows);
  if (total <= r) return {rows: r, max: 0, scrollable: false};
  const content = Math.max(1, r - 1);
  return {rows: content, max: total - content, scrollable: true};
}

/**
 * The scroll that shows stop `at` whole. Going up, from the line after the stop before it, so a heading
 * above the stop shows too, when it fits with the stop; the first stop shows the top of the screen.
 */
export function keepStop(scroll: number, at: number, first: readonly number[], last: readonly number[], total: number, rows: number): number {
  const from = first[at] ?? 0;
  const to = last[at] ?? from;
  const win = windowFor(total, rows);
  let next = scroll;
  if (from < next) {
    const prev = at > 0 ? (last[at - 1] ?? -1) + 1 : 0;
    next = to - prev < win.rows ? Math.min(prev, from) : from;
  }
  if (to >= next + win.rows) next = to - win.rows + 1;
  if (at === 0) next = 0;
  return Math.max(0, Math.min(win.max, next));
}

export function clampScroll(scroll: number, total: number, rows: number): number {
  return Math.max(0, Math.min(scroll, windowFor(total, rows).max));
}
