// Colours, one place. Truecolor hex as the bash panel uses (src/style.sh);
// NO_COLOR turns every colour off and the selection shows as ◂ instead.

import type {ButtonTone} from '../model/button-state.js';
import type {PrTone} from '../model/derive.js';
import type {BaseColor, ColorName} from '../model/lines.js';
import type {NodeStatus, Section} from '../model/types.js';

export const NO_COLOR = Boolean(process.env['NO_COLOR']);

const c = (hex: string): string | undefined => (NO_COLOR ? undefined : hex);

// Each text colour has at least 4.5:1 on the panel, the selected row and a popup (test/contrast.test.tsx).
export const theme = {
  grey: c('#a7abb1'),
  dim: c('#9198a5'),
  fg: c('#d7dae0'),
  red: c('#e37880'),
  amber: c('#e5a84b'),
  green: c('#98c379'),
  blue: c('#61afef'),
  purple: c('#c77add'),
  cyan: c('#56b6c2'),
  link: c('#61afef'),
  /** A PR link under the mouse pointer: the link colour, near white. */
  linkHover: c('#e3f1fd'),
  selectBg: c('#2c313a'),
  popupBg: c('#21252b'),
  /** The filled [start] button. */
  startBg: c('#98c379'),
  startFg: c('#1e2127'),
} as const;

/** The one style of every button (model/button-state.ts buttonTone): blue works, grey does nothing now. */
export const buttonColor: Readonly<Record<ButtonTone, string | undefined>> = {
  start: theme.startFg, confirm: theme.startFg, on: theme.blue, off: theme.grey, ok: theme.green, bad: theme.red,
};
/** The fill of the two filled ones. */
export const buttonFill: Partial<Record<ButtonTone, string | undefined>> = {start: theme.startBg, confirm: theme.red};

export const sectionColor: Readonly<Record<Section, string | undefined>> = {
  needs: theme.red,
  monitoring: theme.cyan,
  ingestion: theme.blue,
  paused: theme.amber,
  planning: theme.blue,
  working: theme.amber,
  reviewing: theme.purple,
  landable: theme.green,
  queued: theme.cyan,
  merged: theme.purple,
  done: theme.green,
  closed: theme.grey,
};

export const statusColor: Readonly<Record<NodeStatus, string | undefined>> = {
  done: theme.green,
  starting: theme.amber,
  running: theme.amber,
  paused: theme.amber,
  failed: theme.red,
  blocked: theme.red,
  skipped: theme.dim,
  waiting: theme.grey,
};

export const prColor: Readonly<Record<PrTone, string | undefined>> = {
  ready: theme.green,
  blocked: theme.amber,
  draft: theme.blue,
  merged: theme.purple,
  closed: theme.red,
  unknown: theme.dim,
};
/** The number of a pull request, a link: one that is not known keeps the link colour. */
export const prNumColor: Readonly<Record<PrTone, string | undefined>> = {...prColor, unknown: theme.link};

/** The panel background the Look's mixes fade to (the area fill, the heatmap ramp), and the one test/contrast.test.tsx measures on. */
export const PANEL_BG = '#282c34';

const mix = (hex: string, step: number): string => {
  const a = parseInt(hex.slice(1), 16);
  const b = parseInt(PANEL_BG.slice(1), 16);
  const t = step / 9;
  const ch = (shift: number): number => Math.round(((b >> shift) & 255) * (1 - t) + ((a >> shift) & 255) * t);
  return `#${((ch(16) << 16) | (ch(8) << 8) | ch(0)).toString(16).padStart(6, '0')}`;
};

/** The terminal colour of a colour name (model/lines.ts); name@n mixes it with the panel background. */
export function color(name: ColorName | undefined): string | undefined {
  if (!name) return undefined;
  const at = name.indexOf('@');
  if (at < 0) return theme[name as BaseColor];
  const base = theme[name.slice(0, at) as BaseColor];
  return base ? mix(base, Number(name.slice(at + 1))) : undefined;
}

/**
 * The colour depth the panel draws at: 0 none (NO_COLOR, a dumb terminal), 1 basic 16, 2 at least 256,
 * 3 true colour. From the environment as chalk reads it (FORCE_COLOR, COLORTERM, TERM); passed down to
 * the cell layer as a value (model/look-cells.ts), which reads no process state of its own.
 */
export function colorLevel(env: Readonly<Record<string, string | undefined>> = process.env): 0 | 1 | 2 | 3 {
  if (env['NO_COLOR']) return 0;
  const force = env['FORCE_COLOR'];
  if (force !== undefined && force !== '') {
    if (force === 'false' || force === '0') return 0;
    const n = Number(force);
    return n >= 1 && n <= 3 ? (n as 1 | 2 | 3) : 1;
  }
  const ct = (env['COLORTERM'] ?? '').toLowerCase();
  if (ct === 'truecolor' || ct === '24bit') return 3;
  const term = (env['TERM'] ?? '').toLowerCase();
  if (term === 'dumb') return 0;
  if (/-256(color)?$/.test(term) || term.includes('256')) return 2;
  if (env['WT_SESSION'] || env['TERM_PROGRAM'] === 'iTerm.app' || env['TERM_PROGRAM'] === 'vscode') return 3;
  return 1;
}
