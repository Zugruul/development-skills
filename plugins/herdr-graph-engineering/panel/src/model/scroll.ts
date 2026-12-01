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

export function clampScroll(scroll: number, total: number, rows: number): number {
  return Math.max(0, Math.min(scroll, windowFor(total, rows).max));
}
