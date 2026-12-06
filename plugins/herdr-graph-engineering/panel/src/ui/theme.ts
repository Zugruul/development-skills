// Colours, one place. Truecolor hex as the bash panel uses (src/style.sh);
// NO_COLOR turns every colour off and the selection shows as ◂ instead.

import type {PrTone} from '../model/derive.js';
import type {ColorName} from '../model/lines.js';
import type {NodeStatus, Section} from '../model/types.js';

export const NO_COLOR = Boolean(process.env['NO_COLOR']);

const c = (hex: string): string | undefined => (NO_COLOR ? undefined : hex);

export const theme = {
  grey: c('#8a8f98'),
  dim: c('#5c6370'),
  fg: c('#d7dae0'),
  red: c('#e06c75'),
  amber: c('#e5a84b'),
  green: c('#98c379'),
  blue: c('#61afef'),
  purple: c('#c678dd'),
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
  failed: theme.red,
  blocked: theme.red,
  skipped: theme.dim,
  waiting: theme.grey,
};

export const prColor: Readonly<Record<PrTone, string | undefined>> = {
  draft: theme.grey,
  open: theme.blue,
  approved: theme.green,
  changes: theme.amber,
  merged: theme.purple,
  closed: theme.red,
  unknown: theme.dim,
};

/** The terminal colour of a colour name (model/lines.ts). */
export function color(name: ColorName | undefined): string | undefined {
  return name ? theme[name] : undefined;
}
