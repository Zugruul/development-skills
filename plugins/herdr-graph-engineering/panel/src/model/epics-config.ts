// The settings of the epics screen ([configure], C): which states show, which columns show, and the
// order of the epics under a heading. They are the panel's own choice, kept in panel-ui.json
// (source/ui-state.ts, key epics_config), never in a lane file.
// Data module (panel/module-kinds.txt): no terminal cells. model/epics-cells.ts draws the popup.

import type {Epic} from './types.js';

/** The state of an epic row, as the STATE column names it: the state of its work, or what the user decided; done: an epic of the Done group. */
export type EpicState = 'needs' | 'working' | 'landable' | 'queued' | 'quiet' | 'close' | 'parked' | 'closed' | 'done';
export const EPIC_STATES: readonly EpicState[] = ['needs', 'working', 'landable', 'queued', 'quiet', 'close', 'parked', 'closed', 'done'];
export const EPIC_STATE_TEXT: Readonly<Record<EpicState, string>> = {
  needs: 'needs you', working: 'working', landable: 'ready to land', queued: 'queued', quiet: 'quiet', close: 'closeable', parked: 'parked', closed: 'closed', done: 'done',
};

/** The columns after the name; each one can be off. */
export type EpicColumn = 'state' | 'done' | 'prs';
export const EPIC_COLUMNS: readonly EpicColumn[] = ['state', 'done', 'prs'];
export const EPIC_COLUMN_TEXT: Readonly<Record<EpicColumn, string>> = {state: 'STATE', done: 'DONE', prs: 'PRs'};

/** given: the order of the epics file (the order of the user); name: by name. */
export type EpicSort = 'given' | 'name';
export const EPIC_SORTS: readonly EpicSort[] = ['given', 'name'];
export const EPIC_SORT_TEXT: Readonly<Record<EpicSort, string>> = {given: 'as planned', name: 'by name'};

export interface EpicsConfig {
  /** The states whose epics do not show; none: every epic shows. */
  readonly hidden: readonly EpicState[];
  /** The columns that do not show. */
  readonly off: readonly EpicColumn[];
  readonly sort: EpicSort;
}

export const EPICS_CONFIG: EpicsConfig = {hidden: [], off: [], sort: 'given'};

/** The state of an epic: parked or closed when the user decided it, else the state of its work. */
export const epicState = (e: Epic): EpicState => (e.state === 'open' ? e.work : e.state);

/** The settings of a value read from a file: unknown states and columns are dropped, an unknown sort is the default. */
export function epicsConfigOf(v: unknown): EpicsConfig {
  if (typeof v !== 'object' || v === null || Array.isArray(v)) return EPICS_CONFIG;
  const o = v as Record<string, unknown>;
  const pick = <T extends string>(x: unknown, all: readonly T[]): T[] => (Array.isArray(x) ? all.filter((a) => x.includes(a)) : []);
  const sort = EPIC_SORTS.find((s) => s === o['sort']) ?? 'given';
  return {hidden: pick(o['hidden'], EPIC_STATES), off: pick(o['off'], EPIC_COLUMNS), sort};
}

/** The filter as the header of the screen says it: "-closeable -parked" while fewer states hide than show, else "only working"; '' with no state hidden. */
export function filterText(c: EpicsConfig): string {
  if (!c.hidden.length) return '';
  const shown = EPIC_STATES.filter((s) => !c.hidden.includes(s));
  if (!shown.length) return 'every state hidden';
  return c.hidden.length <= shown.length ? c.hidden.map((s) => `-${EPIC_STATE_TEXT[s]}`).join(' ') : `only ${shown.map((s) => EPIC_STATE_TEXT[s]).join(', ')}`;
}

/** A row of the settings popup, in the order the cursor goes. */
export type EpicsConfigRow =
  | {readonly kind: 'state'; readonly state: EpicState}
  | {readonly kind: 'column'; readonly column: EpicColumn}
  | {readonly kind: 'sort'}
  | {readonly kind: 'all'}
  | {readonly kind: 'fold'; readonly open: boolean};

export const EPICS_CONFIG_ROWS: readonly EpicsConfigRow[] = [
  ...EPIC_STATES.map((state): EpicsConfigRow => ({kind: 'state', state})),
  ...EPIC_COLUMNS.map((column): EpicsConfigRow => ({kind: 'column', column})),
  {kind: 'sort'},
  {kind: 'all'},
  {kind: 'fold', open: false},
  {kind: 'fold', open: true},
];

const toggled = <T>(list: readonly T[], x: T, all: readonly T[]): T[] => all.filter((a) => (a === x ? !list.includes(a) : list.includes(a)));

/** The settings after a toggle of a state or a column, the next sort, or every state shown; a fold row changes no setting. */
export function toggleConfig(c: EpicsConfig, row: EpicsConfigRow): EpicsConfig {
  switch (row.kind) {
    case 'state': return {...c, hidden: toggled(c.hidden, row.state, EPIC_STATES)};
    case 'column': return {...c, off: toggled(c.off, row.column, EPIC_COLUMNS)};
    case 'sort': return {...c, sort: EPIC_SORTS[(EPIC_SORTS.indexOf(c.sort) + 1) % EPIC_SORTS.length] ?? 'given'};
    case 'all': return {...c, hidden: []};
    case 'fold': return c;
  }
}

/** Only this state shows ("only working"). */
export const onlyState = (c: EpicsConfig, state: EpicState): EpicsConfig => ({...c, hidden: EPIC_STATES.filter((s) => s !== state)});
