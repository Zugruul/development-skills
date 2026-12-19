// The Look as the cell layer draws it (chart-styles plan): the picked style per chart kind, the colour
// depth and the spinner frame. The Look is one setting for the whole process, as NO_COLOR is for
// ui/theme.ts: the front end sets it once a render (ui/App.tsx, ui/DataApp.tsx) and before a hit test
// (state/context.ts), and the renderers read it here, so no renderer signature changes for it. Every
// cache of drawn lines keys on lookKey(), so a change of the Look draws again.
// No process state is read here (the platform lint): the colour depth comes in as a value.
// The Look popup's lines (its rows, samples and hints) are here too.

import {LOOK_KINDS, LOOK_STYLES, needs256, TODAY, type Look, type LookKind} from './look.js';
import {seg, type Line, type Seg} from './lines.js';
import {windowFor} from './scroll.js';

interface Draw {
  readonly look: Look;
  /** 0 none, 1 basic 16, 2 at least 256, 3 true colour (ui/theme.ts colorLevel). */
  readonly level: number;
  /** The spinner frame, counted on by the front end's motion timer. */
  readonly frame: number;
}

let current: Draw = {look: TODAY, level: 3, frame: 0};

/** Sets the Look the renderers draw with; the frame stays unless given. */
export function setDrawLook(look: Look, level: number, frame = current.frame): void {
  if (current.look === look && current.level === level && current.frame === frame) return;
  current = {look, level, frame};
}

export const drawLook = (): Look => current.look;
export const colorLevel = (): number => current.level;

/** A value that changes with every change of the Look, the depth or the frame: a cache key part. */
export const lookKey = (): Draw => current;

/** The motion spinner's frame time: 2 frames a second, the first fallback of the motion budget (chart-styles plan, section 4: 4 a second cost 6.9 CPU points). The front end's timer and the popup's sample read it. */
export const SPIN_MS = 500;

/** The braille spinner, 10 frames. */
export const SPINNER = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏';

/** The spinner cell of the current frame, or null when motion is off. */
export function spinnerCell(): string | null {
  if (current.look.motion !== 'spinner') return null;
  return SPINNER[current.frame % SPINNER.length] ?? null;
}

/** The style a kind draws now: its picked style, or today when it needs 256 colours and the terminal has fewer. */
export function effectiveStyle(kind: LookKind, look: Look = current.look, level: number = current.level): string {
  const s = look[kind];
  return needs256(kind, s) && level < 2 ? LOOK_STYLES[kind][0] : s;
}

/** The pie glyph of a share from 0 to 1: ○ ◔ ◑ ◕ ●. */
export function pieGlyph(share: number): string {
  const s = Math.max(0, Math.min(1, share));
  return s <= 0 ? '○' : s >= 1 ? '●' : s < 0.375 ? '◔' : s < 0.625 ? '◑' : '◕';
}

/** One eighth of a cell, 1 to 7. */
export const EIGHTHS = '▏▎▍▌▋▊▉';

/** A bar of `cells` cells (not a whole number) in steps of one eighth: full cells, then a part cell. */
export function eighthsBar(cells: number, full = '█'): string {
  const n = Math.max(0, cells);
  let whole = Math.floor(n);
  let part = Math.round((n - whole) * 8);
  if (part === 8) { whole += 1; part = 0; }
  return full.repeat(whole) + (part > 0 ? EIGHTHS[part - 1] ?? '' : '');
}

/**
 * The lane row's Look part: ` · ⠋` while a node runs (motion spinner; only on the selected lane, the
 * motion budget's second fallback), ` ◑ 4/8` (nodes done of all, eighths+pie); '' for neither.
 */
export function laneLook(lane: {readonly section?: string; readonly paused?: unknown; readonly nodes: readonly {readonly status: string}[]}, selected = true): string {
  const spin = selected ? spinnerCell() : null;
  const running = spin !== null && lane.section !== 'paused' && !lane.paused && lane.nodes.some((n) => n.status === 'running' || n.status === 'starting');
  const done = lane.nodes.filter((n) => n.status === 'done').length;
  const pie = current.look.bars === 'eighths+pie' && lane.nodes.length > 0 ? `${pieGlyph(done / lane.nodes.length)} ${done}/${lane.nodes.length}` : '';
  const parts = [running ? spin : '', pie].filter(Boolean);
  return parts.length ? ` · ${parts.join(' ')}` : '';
}

// ---- the Look popup (V): one row per kind, ‹ style › and a sample drawn in that style ----

/** A short sample of a kind drawn in a style (the popup row's preview). */
function sample(kind: LookKind, style: string): Seg[] {
  switch (kind) {
    case 'line': return style === 'today' ? [seg('╭─╮╭──', 'cyan')] : style === 'axes' ? [seg('┤╭─╮╭─ ', 'cyan'), seg('cpu 72', 'grey')]
      : style === 'area' ? [seg('▄▆█▆▄▆', 'cyan')] : [seg('┤▄▆█▆▄ ', 'cyan'), seg('cpu 72', 'grey')];
    case 'bars': return style === 'today' ? [seg('████  ', 'cyan'), seg('62%')] : style === 'eighths' ? [seg('████▊ ', 'cyan'), seg('62%')] : [seg('◑ ', 'amber'), seg('████▊ ', 'cyan'), seg('62%')];
    case 'spark': return style === 'today' ? [seg('▁▃▅▇▅▃', 'cyan')] : [seg('▁▃▅', 'cyan'), seg('▇', 'red'), seg('▅▃', 'cyan'), seg(' ↓2 ↑9 ', 'grey'), seg('≥8', 'red')];
    case 'heatmap': return style === 'today' ? [seg('░▒▓█▓▒', 'cyan')] : [seg('▀▀', 'cyan@3'), seg('▀▀', 'cyan@6'), seg('▀▀', 'cyan@9')];
    case 'diagrams': return style === 'today' ? [seg('● ━ ● ─ ○', 'green')] : [seg('╭✓╮', 'green'), seg('▶', 'dim'), seg('┏▶┓', 'amber'), seg('▶', 'dim'), seg('╌·╌', 'dim')];
    case 'motion': return style === 'off' ? [seg('●', 'amber'), seg(' still', 'grey')] : [seg(SPINNER[current.frame % SPINNER.length] ?? '⠋', 'amber'), seg(` ${1000 / SPIN_MS} a second`, 'grey')];
  }
}

/** The first hint line of the Look popup. */
export const LOOK_HINT = '↑↓ kind · ←→ style · 0 all today · Esc';
/** Its last line. */
export const LOOK_FOOT = 'saved in panel-ui.json · V opens';

/** The Look popup's lines: the hint, one row per kind (the cursor's inverse), the footer. A ‹ or › carries its click (lookStep). */
export function lookLines(look: Look, cursor: number, width: number, level: number = current.level): Line[] {
  const kindW = Math.max(...LOOK_KINDS.map((k) => k.length));
  const styleW = Math.max(...LOOK_KINDS.flatMap((k) => (LOOK_STYLES[k] as readonly string[]).map((s) => s.length)));
  const rows: Line[] = LOOK_KINDS.map((k, i) => {
    const style = look[k];
    const fallback = needs256(k, style) && level < 2;
    const at = i === cursor;
    const head: Seg[] = [
      {text: `${at ? '›' : ' '} ${k.padEnd(kindW)} `, ...(at ? {bold: true} : {})},
      {text: '‹', color: 'blue', lookStep: {kind: k, delta: -1}},
      {text: ` ${style.padEnd(styleW)} `, ...(at ? {inverse: true} : {color: style === LOOK_STYLES[k][0] ? 'grey' : 'fg'})},
      {text: '›', color: 'blue', lookStep: {kind: k, delta: 1}},
      seg('  '),
    ];
    const used = head.reduce((n, s) => n + s.text.length, 0);
    const tail: Seg[] = fallback ? [seg('needs 256 colours', 'amber')] : sample(k, style);
    const tailW = tail.reduce((n, s) => n + s.text.length, 0);
    return used + tailW <= width ? [...head, ...tail] : head;
  });
  return [[seg(LOOK_HINT, 'grey')], [], ...rows, [], [seg(LOOK_FOOT, 'dim')]];
}

/** The line of the first kind row in lookLines (the hint, then a blank line). */
export const LOOK_FIRST_ROW = 2;

/** The Look popup's first shown line in a window of `rows` (scroll.ts windowFor): the cursor's row is always shown. ui/Popup.tsx draws with it, model/targets-cells.ts popupClick tests with it. */
export function lookScroll(total: number, rows: number, cursor: number): number {
  const win = windowFor(total, rows);
  return Math.max(0, Math.min(LOOK_FIRST_ROW + cursor - win.rows + 1, win.max));
}

/** The scroll hint's keys for the Look popup: only the keys that move its window. */
export const LOOK_SCROLL_KEYS = '↑↓ kind';
