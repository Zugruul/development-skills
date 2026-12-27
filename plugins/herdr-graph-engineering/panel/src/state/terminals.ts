// The keys and the clicks of a terminal of the TERMINALS section: Enter or f shows its pane, x closes it (twice
// while its command runs), s stages the same command again. The panel never types into a terminal: only the
// user starts a command, there. Data module (panel/module-kinds.txt).

import type {Row} from '../model/row-model.js';
import {canRestage} from '../model/terminals.js';
import type {Intent} from './intent.js';
import type {Effect, PanelState} from './update.js';

export type TerminalRow = Extract<Row, {kind: 'terminal'}>;
type Next = [PanelState, Effect | null];

/** x or [close]: at once, but a running command is asked about first. */
export function terminalClose(state: PanelState, row: TerminalRow): Next {
  const {id, title, state: at} = row.terminal;
  const running = at === 'running';
  if (running && state.noteArmed !== row.id) return [{...state, noteArmed: row.id, cursorId: row.id, message: `"${title}" runs: x or a click on [confirm close?] stops it and closes its pane; anything else cancels`}, null];
  return [{...state, noteArmed: null, message: ''}, {type: 'terminalClose', id, title, running}];
}

/** s or [restage]: the same command waits for Enter again. */
export function terminalRestage(state: PanelState, row: TerminalRow): Next {
  const {id, title, state: at} = row.terminal;
  if (!canRestage(row.terminal)) return [{...state, message: at === 'waiting' ? 'it waits for you in its own pane: f shows it' : `only a failed or a lost command is staged again; this one is ${at}`}, null];
  return [{...state, message: ''}, {type: 'terminalRestage', id, title}];
}

/** An intent while the cursor of the control screen is on a terminal; null: the intent keeps its present use. */
export function terminalUpdate(state: PanelState, intent: Intent, row: TerminalRow): Next | null {
  switch (intent.type) {
    case 'close': return terminalClose(state, row);
    case 'start': return terminalRestage(state, row);
    case 'activate': case 'goTo': return row.terminal.pane || row.terminal.state === 'waiting' ? [{...state, message: ''}, {type: 'terminalShow', id: row.terminal.id, title: row.terminal.title}] : [{...state, message: 'its pane is closed'}, null];
    default: return null;
  }
}
