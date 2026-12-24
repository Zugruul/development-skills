// The keys and the clicks of a terminal of the TERMINALS section: Enter or f shows its tab, x closes it (twice
// while its command runs), s stages the same command again. The panel never types into a terminal: only the
// user's Enter there starts a command. Data module (panel/module-kinds.txt).

import type {Row} from '../model/row-model.js';
import {canRestage} from '../model/terminals.js';
import type {Intent} from './intent.js';
import {focusPaneOf, type Effect, type PanelState} from './update.js';

export type TerminalRow = Extract<Row, {kind: 'terminal'}>;
type Next = [PanelState, Effect | null];

/** x or [close]: at once, but a running command is asked about first. */
export function terminalClose(state: PanelState, row: TerminalRow): Next {
  const {id, title, state: at} = row.terminal;
  const running = at === 'running';
  if (running && state.noteArmed !== row.id) return [{...state, noteArmed: row.id, cursorId: row.id, message: `"${title}" runs: x or a click on [confirm close?] stops it and closes its tab; anything else cancels`}, null];
  return [{...state, noteArmed: null, message: ''}, {type: 'terminalClose', id, title, running}];
}

/** s or [restage]: the same command waits for Enter again. */
export function terminalRestage(state: PanelState, row: TerminalRow): Next {
  const {id, title, state: at} = row.terminal;
  if (!canRestage(row.terminal)) return [{...state, message: at === 'waiting' ? 'it waits for your Enter in its own tab: f shows it' : `only a failed or a lost command is staged again; this one is ${at}`}, null];
  return [{...state, message: ''}, {type: 'terminalRestage', id, title}];
}

/** An intent while the cursor of the control screen is on a terminal; null: the intent keeps its present use. */
export function terminalUpdate(state: PanelState, intent: Intent, row: TerminalRow): Next | null {
  switch (intent.type) {
    case 'close': return terminalClose(state, row);
    case 'start': return terminalRestage(state, row);
    case 'activate': case 'goTo': return row.terminal.pane ? [{...state, message: ''}, focusPaneOf(row.terminal.pane)] : [{...state, message: 'no tab for this one'}, null];
    default: return null;
  }
}
