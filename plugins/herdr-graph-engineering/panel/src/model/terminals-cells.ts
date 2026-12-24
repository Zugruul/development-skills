// The TERMINALS section as lines of cells. The view draws these lines and state/hit.ts tests a click against
// the same ones.

import {fit} from './derive.js';
import {seg, type ColorName, type Line} from './lines.js';
import type {Row} from './row-model.js';
import {ends} from './servers-cells.js';
import {canRestage, TERMINAL_STATES, terminalStateText} from './terminals.js';
import type {TerminalState} from './types.js';

export type TerminalRow = Extract<Row, {kind: 'terminal'}>;

export const TERMINAL_CLOSE = '[close]';
export const TERMINAL_CONFIRM = '[confirm close?]';
export const TERMINAL_RESTAGE = '[restage]';
const MARK: Readonly<Record<TerminalState, string>> = {waiting: '○', running: '●', done: '✓', failed: '×', declined: '–', lost: '?'};
const COLOR: Readonly<Record<TerminalState, ColorName>> = {waiting: 'amber', running: 'green', done: 'green', failed: 'red', declined: 'grey', lost: 'amber'};

/** "TERMINALS (3)      1 running · 1 failed · 1 done". */
export function terminalsHeadLine(row: Extract<Row, {kind: 'terminalshead'}>, w: number): Line {
  const title = `TERMINALS (${row.count})`;
  const parts = TERMINAL_STATES.filter((s) => row.states[s] > 0).map((s) => `${row.states[s]} ${s}`).join(' · ');
  const room = w - title.length - 1;
  return parts && room >= 4 ? ends([seg(title, 'cyan', true)], [seg(fit(parts, room), 'grey')], w) : [seg(title, 'cyan', true)];
}

export interface TerminalButton {
  readonly text: string;
  readonly act: 'close' | 'restage';
  readonly from: number;
  readonly to: number;
}

/** "› × Mount the disk      failed 32 [restage] [close]": the line up to its buttons, and the buttons at the right end. */
export function terminalLine(row: TerminalRow, selected: boolean, w: number, armed: boolean): {readonly line: Line; readonly buttons: readonly TerminalButton[]} {
  const t = row.terminal;
  const labels: {readonly text: string; readonly act: TerminalButton['act']}[] = [...(canRestage(t) && !armed ? [{text: TERMINAL_RESTAGE, act: 'restage' as const}] : []),
    {text: armed ? TERMINAL_CONFIRM : TERMINAL_CLOSE, act: 'close'}];
  let from = Math.max(0, w - labels.reduce((n, l) => n + l.text.length + 1, -1));
  const room = Math.max(1, from - 1);
  const buttons = labels.map((l): TerminalButton => {
    const b = {...l, from, to: from + l.text.length};
    from = b.to + 1;
    return b;
  });
  const state = terminalStateText(t);
  // the title is cut first; the state leaves only when the title would have no room
  const right: Line = room >= state.length + 12 ? [seg(state, COLOR[t.state])] : [];
  const name = fit(t.title, Math.max(1, room - 4 - (right.length ? state.length + 1 : 0)));
  const left: Line = [seg(selected ? '› ' : '  '), seg(MARK[t.state], COLOR[t.state]), seg(' '), seg(name, selected ? 'fg' : 'grey')];
  return {line: ends(left, right, room), buttons};
}
