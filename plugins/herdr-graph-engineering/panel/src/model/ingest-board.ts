// An ingest lane's board as data (references/ingest.md "The board"; the design the user picked:
// docs/ui-options/ingest-board-detail-r2.html, option A "Editor in place"): the tasks of its last
// fetch in sections (the board's own sections, else one per status of the setting `statuses`), the
// owner filter, the folds of the detail (sections, the statuses editor, the workflow line, the owner
// menu) and the task whose epic, initiative and lanes show. model/ingest-board-cells.ts lays it out.
// Data module (panel/module-kinds.txt): a front end that draws no terminal cells reuses it.

import type {BoardTask, EpicsShow, IngestBoard, Lane} from './types.js';

/** The section of the tasks the adapter gives no status: always the last one. */
export const NO_STATUS = '(no status)';
/** The owner choice that filters nothing. */
export const EVERYONE = 'everyone';

/** One section of the table: its label, its group (not-started, active, done, closed or null) and its tasks after the owner filter. */
export interface BoardSection {
  readonly label: string;
  readonly group: string | null;
  readonly items: readonly BoardTask[];
}

/** The short form of a task id: the part after the last ':' ("clickup:86c5" is "86c5"). */
export function shortTaskId(id: string): string {
  return id.slice(id.lastIndexOf(':') + 1);
}

/** The initials of a handle: its parts split on . _ - (and spaces), their first letters in capitals, at most 2; "" for none. */
export function initials(handle: string): string {
  return handle.split(/[._\-\s]+/).filter(Boolean).map((p) => p[0] ?? '').join('').slice(0, 2).toUpperCase();
}

/** A section of a done or closed group is folded by default: one line with its count. */
export const foldsByDefault = (group: string | null): boolean => group === 'done' || group === 'closed';

// Upstream trackers spell a status as they like ("to do", "TODO", "In Progress"): a status matches
// the setting with case and spaces ignored, so the user can type it the way the panel shows it.
const norm = (s: string): string => s.replace(/\s+/g, '').toUpperCase();

/** The tasks of an owner choice: everyone's, or those with that handle among their assignees. */
export function ownerItems(items: readonly BoardTask[], owner: string): BoardTask[] {
  return owner === EVERYONE ? [...items] : items.filter((t) => t.assignees.includes(owner));
}

/** The group of the tasks of one status: the first one's, else closed when all of them are closed. */
function groupOf(items: readonly BoardTask[]): string | null {
  const g = items.find((t) => t.group)?.group ?? null;
  return g ?? (items.length && items.every((t) => t.state === 'closed') ? 'closed' : null);
}

/**
 * The sections in order. With board.sections: each takes the tasks whose status is one of its statuses.
 * Else one per status of the setting (each even when empty), or per status present when none is set,
 * as first seen; a task whose status is not listed does not show. The tasks with no status come last.
 * The owner filter applies to the tasks; the sections stay.
 */
export function boardSections(board: IngestBoard, owner: string): BoardSection[] {
  const all = board.items;
  const shown = ownerItems(all, owner);
  const none = shown.filter((t) => t.status === null);
  const noStatus: BoardSection[] = none.length ? [{label: NO_STATUS, group: groupOf(none), items: none}] : [];
  if (board.sections?.length) {
    return [...board.sections.map((s): BoardSection => {
      const keys = new Set(s.statuses.map(norm));
      return {label: s.label, group: s.group, items: shown.filter((t) => t.status !== null && keys.has(norm(t.status)))};
    }), ...noStatus];
  }
  const labels = new Map<string, string>(board.statuses.map((s) => [norm(s), s]));
  if (!board.statuses.length) for (const t of all) if (t.status !== null && !labels.has(norm(t.status))) labels.set(norm(t.status), t.status.trim());
  const sections = [...labels].map(([key, label]): BoardSection => ({
    label, group: groupOf(all.filter((t) => t.status !== null && norm(t.status) === key)),
    items: shown.filter((t) => t.status !== null && norm(t.status) === key),
  }));
  return [...sections, ...noStatus];
}

/** What the statuses line names: the sections' labels, else the setting's statuses, else "all". */
export function statusesText(board: IngestBoard): string {
  const names = board.sections?.length ? board.sections.map((s) => s.label) : board.statuses;
  return names.length ? names.join(', ') : 'all';
}

/** The rows of the statuses editor: each section or listed status shown ([x]), then each other status present, hidden ([ ]). */
export function editorRows(board: IngestBoard): {readonly label: string; readonly shown: boolean}[] {
  const shown = board.sections?.length ? board.sections.map((s) => s.label) : board.statuses;
  const covered = new Set((board.sections?.length ? board.sections.flatMap((s) => s.statuses) : board.statuses).map(norm));
  const rest = [...new Map(board.items.flatMap((t) => (t.status !== null && !covered.has(norm(t.status)) ? [[norm(t.status), t.status.trim()] as const] : []))).values()];
  return [...shown.map((label) => ({label, shown: true})), ...rest.map((label) => ({label, shown: false}))];
}

/** The owner filter's choices: me (the board's me) first, every other assignee with its count, then everyone. */
export function ownerChoices(board: IngestBoard): {readonly owner: string; readonly label: string; readonly count: number}[] {
  const handles = [...new Set(board.items.flatMap((t) => t.assignees))];
  const count = (h: string): number => ownerItems(board.items, h).length;
  const me = board.me ? [{owner: board.me, label: `me (${initials(board.me)})`, count: count(board.me)}] : [];
  const others = handles.filter((h) => h !== board.me).map((h) => ({owner: h, label: initials(h) || h, count: count(h)}));
  return [...me, ...others, {owner: EVERYONE, label: EVERYONE, count: board.items.length}];
}

/** The name of an owner choice on the header's button: me, everyone, or the initials. */
export function ownerLabel(board: IngestBoard, owner: string): string {
  if (owner === EVERYONE) return EVERYONE;
  return owner === board.me ? 'me' : initials(owner) || owner;
}

// ---- the detail's own state of a board (PanelState.board) ----

/** What the user opened, folded or chose on the boards: in memory, but the owner choice, kept per lane (source/ui-state.ts). */
export interface BoardUi {
  /** The owner choice by lane key; missing: the board's me, else everyone. */
  readonly owners: Readonly<Record<string, string>>;
  /** What differs from its default, as `<lane key>\n<what>`: s:<label> (a section), statuses, workflow, owners (the menu). */
  readonly flips: ReadonlySet<string>;
  /** The task whose epic, initiative and lanes show, as `<lane key>\n<task id>`; null: none. */
  readonly task: string | null;
}
export const NO_BOARD_UI: BoardUi = {owners: {}, flips: new Set(), task: null};

/** A click on a piece of the board: a fold, a task, an owner choice. */
export type BoardAct =
  | {readonly kind: 'flip'; readonly what: string}
  | {readonly kind: 'task'; readonly id: string}
  | {readonly kind: 'owner'; readonly owner: string}
  /** [stop] in the header: stop the ingest lane, after a confirm. */
  | {readonly kind: 'stop'};

const at = (key: string, what: string): string => `${key}\n${what}`;
/** Whether `what` of the lane's board differs from its default. */
export const flipped = (ui: BoardUi, key: string, what: string): boolean => ui.flips.has(at(key, what));
/** Whether the lane's section is folded now. */
export const sectionFolded = (ui: BoardUi, key: string, s: BoardSection): boolean => foldsByDefault(s.group) !== flipped(ui, key, `s:${s.label}`);
/** The lane's owner choice: the kept one, else the board's me, else everyone. */
export const ownerOf = (ui: BoardUi, key: string, board: IngestBoard): string => ui.owners[key] ?? board.me ?? EVERYONE;
/** Whether this task of the lane is the selected one. */
export const taskSelected = (ui: BoardUi, key: string, id: string): boolean => ui.task === at(key, id);

/** The state after a click on a piece of the lane's board. */
export function boardAct(ui: BoardUi, key: string, act: BoardAct): BoardUi {
  if (act.kind === 'task') return {...ui, task: ui.task === at(key, act.id) ? null : at(key, act.id)};
  if (act.kind === 'owner') {
    const flips = new Set(ui.flips);
    flips.delete(at(key, 'owners'));
    return {...ui, owners: {...ui.owners, [key]: act.owner}, flips};
  }
  if (act.kind === 'stop') return ui;
  const flips = new Set(ui.flips);
  if (!flips.delete(at(key, act.what))) flips.add(at(key, act.what));
  return {...ui, flips};
}

// ---- the selected task: its epic, initiative and lanes ----

/** The lane of a name on a board: the one in the same repository as the ingest lane, else any. */
export function laneNamed(name: string, lanes: readonly Lane[], near?: Pick<Lane, 'root'> | null): Lane | undefined {
  const named = lanes.filter((l) => l.lane === name);
  return named.find((l) => near && l.root === near.root) ?? named[0];
}

/** The epic of a task (the first of its lanes that has one), its name and its initiative's name, from the epics as read; "" when none. */
export function taskEpic(t: BoardTask, lanes: readonly Lane[], epics: EpicsShow | null | undefined, near?: Pick<Lane, 'root'> | null): {readonly id: string; readonly name: string; readonly initiative: string} {
  const id = t.lanes.map((n) => laneNamed(n, lanes, near)?.epic ?? '').find(Boolean) ?? '';
  const epic = id ? epics?.epics.find((e) => e.id === id) : undefined;
  const initiative = epic?.initiative ? epics?.initiatives.find((i) => i.id === epic.initiative)?.name ?? '' : '';
  return {id, name: epic?.name || id, initiative};
}
