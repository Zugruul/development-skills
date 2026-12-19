// The Look: a drawing style per chart kind (chart-styles plan, option A). Each kind starts at its first
// style, today (motion: off), so a panel with no saved look draws what it drew before. The user picks a
// style per kind in the Look popup (V); panel-ui.json keeps it under the key look (source/ui-state.ts).
// This is a data module (panel/module-kinds.txt): only the kind names, the style names and the steps.
// The cells each style draws are in the cell modules (model/look-cells.ts, model/chart-style.ts and the
// renderers they feed).

export const LOOK_KINDS = ['line', 'bars', 'spark', 'heatmap', 'diagrams', 'motion'] as const;
export type LookKind = (typeof LOOK_KINDS)[number];

/** The styles of each kind, today first. */
export const LOOK_STYLES = {
  line: ['today', 'axes', 'area', 'area+axes'],
  bars: ['today', 'eighths', 'eighths+pie'],
  spark: ['today', 'marks'],
  heatmap: ['today', 'ramp'],
  diagrams: ['today', 'boxes'],
  motion: ['off', 'spinner'],
} as const satisfies Readonly<Record<LookKind, readonly string[]>>;

export type Look = {readonly [K in LookKind]: (typeof LOOK_STYLES)[K][number]};

/** Today's look: the first style of every kind. */
export const TODAY: Look = {line: 'today', bars: 'today', spark: 'today', heatmap: 'today', diagrams: 'today', motion: 'off'};

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The look of a saved value: each kind's known style, else today for that kind. */
export function parseLook(v: unknown): Look {
  if (!isObj(v)) return TODAY;
  const out: Record<string, string> = {...TODAY};
  for (const k of LOOK_KINDS) {
    const s = v[k];
    if (typeof s === 'string' && (LOOK_STYLES[k] as readonly string[]).includes(s)) out[k] = s;
  }
  return out as unknown as Look;
}

/** The look with one kind stepped `delta` styles on, wrapping at both ends. */
export function stepLook(look: Look, kind: LookKind, delta: number): Look {
  const styles = LOOK_STYLES[kind] as readonly string[];
  const i = styles.indexOf(look[kind]);
  const n = styles.length;
  return {...look, [kind]: styles[(((i + delta) % n) + n) % n]} as Look;
}

/** Whether every kind draws today's look. */
export function isToday(look: Look): boolean {
  return LOOK_KINDS.every((k) => look[k] === TODAY[k]);
}

/** Whether a style mixes colours (the area fill, the heatmap ramp): with fewer than 256 colours it draws today. */
export function needs256(kind: LookKind, style: string): boolean {
  return (kind === 'line' && (style === 'area' || style === 'area+axes')) || (kind === 'heatmap' && style === 'ramp');
}
