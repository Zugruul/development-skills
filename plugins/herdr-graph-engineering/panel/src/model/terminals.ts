// The terminals of the TERMINALS section (scripts/terminal.sh writes terminals.json): how the file is read,
// which ones the section shows, and what each state allows.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {cleanText} from './clean.js';
import {ID_SEP} from './row-model.js';
import type {OrchestratorNeed, Terminal, TerminalState} from './types.js';

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
/** A text of the file as one line that is safe to draw. */
const line = (v: unknown): string => (typeof v === 'string' ? cleanText(v).replace(/\s+/g, ' ').trim() : '');

/** The states in the order of the header's counts. */
export const TERMINAL_STATES: readonly TerminalState[] = ['waiting', 'running', 'failed', 'lost', 'declined', 'done'];
const isState = (v: unknown): v is TerminalState => TERMINAL_STATES.some((s) => s === v);

/** The terminals of terminals.json; throws when the file is not version 1. An entry that cannot be used is left out. */
export function parseTerminals(text: string): Terminal[] {
  const data: unknown = JSON.parse(text);
  if (!isObject(data) || data['v'] !== 1 || !Array.isArray(data['terminals'])) throw new Error('not version 1');
  return data['terminals'].flatMap((t): Terminal[] => {
    if (!isObject(t)) return [];
    const {id, state, exit, pane, setup} = t;
    // a step of a guided set-up: the set-up shows it, in its own pane
    if (typeof setup === 'string' && setup) return [];
    if (typeof id !== 'number' || !Number.isSafeInteger(id) || id < 1 || !isState(state)) return [];
    return [{id, state, title: line(t['title']) || `terminal ${id}`, lane: line(t['lane']), exit: typeof exit === 'number' ? exit : null,
      pane: typeof pane === 'string' && /^[A-Za-z0-9][A-Za-z0-9:_-]*$/.test(pane) ? pane : '', ...(t['side'] === true ? {side: true} : {})}];
  });
}

/** The terminals of the section: a waiting one is a NEEDS YOU item, and has a row here only when that item is gone (dismissed). */
export function listedTerminals(terminals: readonly Terminal[], needs: readonly OrchestratorNeed[]): Terminal[] {
  const asked = new Set(needs.flatMap((n) => (n.terminal === undefined ? [] : [n.terminal])));
  return terminals.filter((t) => t.state !== 'waiting' || !asked.has(t.id));
}

/** Its state in words: "failed 32". */
export const terminalStateText = (t: Terminal): string => (t.state === 'failed' && t.exit !== null ? `failed ${t.exit}` : t.state);

/** Whether the same command can wait for Enter again: never one that the user declined. */
export const canRestage = (t: Terminal): boolean => !t.side && (t.state === 'failed' || t.state === 'lost');

export const terminalRowId = (t: Pick<Terminal, 'id'>): string => `T${ID_SEP}${t.id}`;

/** Whether the filter finds a terminal: by its title or its lane. */
export function terminalMatches(t: Terminal, filter: string): boolean {
  const f = filter.toLowerCase();
  return [t.title, t.lane].some((x) => x.toLowerCase().includes(f));
}
