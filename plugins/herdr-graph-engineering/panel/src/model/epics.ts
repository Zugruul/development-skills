// The epics screen as data: the parser of `epic.sh show --json`, the groups and the items of the
// screen, the folds, the filter, the next step and the cursor. The state, the counts and the order
// come from the output: the panel has no rule of its own for them, and never sorts epics by state.
// Data module (panel/module-kinds.txt): no terminal cells. model/epics-cells.ts draws it.

import {laneKey, prLabel, prTone, type PrTone} from './derive.js';
import {cleanText} from './clean.js';
import {EPICS_CONFIG, epicState, type EpicsConfig} from './epics-config.js';
import {abbrevs} from './pr-abbrev.js';
import type {Row} from './row-model.js';
import type {Epic, EpicGroup, EpicLane, EpicOpen, EpicsRead, EpicsShow, EpicWork, Lane, PullRequest, Screen} from './types.js';

export type {EpicsRead} from './types.js';

/** The screens in the order of the top tabs. */
export const SCREENS: readonly Screen[] = ['control', 'epics', 'standup'];

/** A closed epic with no open task shows under Done for this many days. */
export const DONE_DAYS = 14;

// ---- the parser ----

type Raw = Record<string, unknown>;
const isObject = (v: unknown): v is Raw => typeof v === 'object' && v !== null && !Array.isArray(v);
const str = (v: unknown): string => (typeof v === 'string' ? v : '');
/** A text of the user on one line, safe to lay out. */
const line = (v: unknown): string => cleanText(str(v)).replace(/\s+/g, ' ').trim();
const num = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? Math.floor(v) : 0);
const list = (v: unknown): Raw[] => (Array.isArray(v) ? v.filter(isObject) : []);

const WORK_TEXT: Readonly<Record<EpicWork, string>> = {needs: 'needs you', working: 'working', landable: 'ready to land', queued: 'queued', quiet: 'quiet', close: 'closeable'};

function toGroup(v: Raw): EpicGroup {
  const work = (str(v['work']) in WORK_TEXT ? str(v['work']) : 'quiet') as EpicWork;
  const o = isObject(v['open']) ? v['open'] : {};
  const open: EpicOpen = {needs: num(o['needs']), working: num(o['working']), landable: num(o['landable']), queued: num(o['queued']), quiet: num(o['quiet'])};
  return {
    id: str(v['id']), name: line(v['name']) || str(v['id']), work, work_text: line(v['work_text']) || WORK_TEXT[work], total: num(v['total']), closed: num(v['closed']), open,
    repos: list(v['repos']).map((r) => ({root: str(r['root']), repo: str(r['repo'])})),
    lanes: list(v['lanes']).filter((l) => str(l['lane']) !== '').map((l): EpicLane => ({lane: str(l['lane']), place: str(l['place']), work: str(l['work']), section: str(l['section']), root: str(l['root']), repo: str(l['repo'])})),
  };
}

function toEpic(v: Raw): Epic {
  const state = str(v['state']);
  return {...toGroup(v), done: line(v['done']), initiative: str(v['initiative']), state: state === 'parked' || state === 'closed' ? state : 'open', closed_at: str(v['closed_at']), known: v['known'] !== false};
}

/** The output of epic.sh show --json; throws when it is not one, or is of a version that this panel does not know. */
export function parseEpics(text: string): EpicsShow {
  const v: unknown = JSON.parse(text);
  if (!isObject(v)) throw new Error('not an object');
  if (v['view_version'] !== 1) throw new Error(`version ${String(v['view_version'])} is not known to this panel: update the plugin`);
  return {
    warning: line(v['warning']), missing: (Array.isArray(v['missing']) ? v['missing'] : []).filter((x): x is string => typeof x === 'string'),
    initiatives: list(v['initiatives']).map((i) => ({id: str(i['id']), name: line(i['name']) || str(i['id'])})),
    epics: list(v['epics']).filter((e) => str(e['id']) !== '').map(toEpic),
    none: toGroup(isObject(v['none']) ? v['none'] : {}),
    pr_abbrevs: Object.fromEntries(Object.entries(isObject(v['pr_abbrevs']) ? v['pr_abbrevs'] : {}).map(([k, a]) => [k, line(a).replace(/[^A-Za-z0-9]/g, '').slice(0, 8)]).filter(([k, a]) => k !== '' && a !== '')),
  };
}

/** No file of the epics yet, so nothing gives them: the same as no epic. */
const NO_FILE: EpicsRead = {data: {warning: '', missing: [], initiatives: [], epics: [], none: toGroup({})}, error: ''};

/** No epic and no initiative, also no closed or parked one: the epics screen says what they are and has [set up epics]. A warning says that the list is lost: then nobody knows. */
export function noEpics(read: EpicsRead | undefined): boolean {
  const d = (read ?? NO_FILE).data;
  return d !== null && d.epics.length === 0 && d.initiatives.length === 0 && d.warning === '';
}

/** The screen after this one, as the ` key goes. */
export function nextScreen(screen: Screen): Screen {
  return SCREENS[(SCREENS.indexOf(screen) + 1) % SCREENS.length] ?? 'control';
}

// ---- the folds ----

/** The folds the user made: "-<group>" folded, "+<group>" open. A group without one has its default, so a fold holds when the default changes. */
export type EpicFolds = ReadonlySet<string>;

export function isFolded(folds: EpicFolds, id: string, byDefault: boolean): boolean {
  return folds.has(`-${id}`) || (byDefault && !folds.has(`+${id}`));
}

/** The folds with the group folded or open; a group at its default has no entry. */
export function setFold(folds: EpicFolds, id: string, folded: boolean, byDefault: boolean): EpicFolds {
  const next = new Set(folds);
  next.delete(`-${id}`);
  next.delete(`+${id}`);
  if (folded !== byDefault) next.add(`${folded ? '-' : '+'}${id}`);
  return next;
}

/** The folds without those of the tasks that are gone (an open task is not the default, so each one has an entry). */
export function liveFolds(folds: EpicFolds, tasks: readonly EpicTask[]): EpicFolds {
  const live = new Set(tasks.map((t) => `+${t.fold}`));
  return new Set([...folds].filter((f) => !f.startsWith('+t:') || live.has(f)));
}

// ---- the groups of the screen ----

/** The fold of a group: folded as drawn, its default, and forced when the filter holds it open. */
interface Fold {
  readonly folded: boolean;
  readonly byDefault: boolean;
  readonly forced: boolean;
}

/**
 * An open task: key is its lane key, group the id of the epic item (or "none") that holds it; lane: from the
 * snapshot, null when it has none. prs: the count of its pull requests; with none it has no marker. fold: its
 * id in the folds (the folder name of the repository, not its path: a saved id has at most 120 characters).
 */
export interface EpicTaskItem extends Fold {
  readonly kind: 'task';
  readonly id: string;
  readonly key: string;
  readonly group: string;
  readonly name: string;
  readonly ref: EpicLane;
  readonly lane: Lane | null;
  readonly prs: number;
  readonly fold: string;
  /** Its pull requests for the PRs column, oldest first. */
  readonly pulls: readonly EpicPull[];
}

/** A pull request of the PRs column: its number as the lists name it ("#42", "shed#12"), its tone and its link. */
export interface EpicPull {
  readonly conflict?: true;
  readonly text: string;
  readonly number: number;
  readonly tone: PrTone;
  readonly url: string;
}

/** A pull request of an open task's line: label and tone as on the control screen (model/derive.ts prLabel, prTone). */
export interface EpicPrItem {
  readonly kind: 'pr';
  readonly id: string;
  readonly task: EpicTaskItem;
  readonly conflict?: true;
  readonly label: string;
  readonly tone: PrTone;
  readonly url: string;
}

/** A row of the MONITORING group above the table (the rows of the control screen) that the cursor stops on. */
export interface EpicMonitorItem {
  readonly kind: 'monitor';
  readonly id: string;
  readonly row: Row;
  readonly lane: Lane;
}
export const monitorItemId = (rowId: string): string => `m:${rowId}`;

/** A row of the table. */
export type EpicTableItem =
  | ({readonly kind: 'epic'; readonly id: string; readonly epic: Epic; readonly ready: boolean; readonly pulls: readonly EpicPull[]} & Fold)
  | EpicTaskItem
  | EpicPrItem
  | ({readonly kind: 'none'; readonly id: string; readonly open: number} & Fold)
  | ({readonly kind: 'done'; readonly id: string; readonly count: number} & Fold)
  | {readonly kind: 'closed'; readonly id: string; readonly epic: Epic; readonly pulls: readonly EpicPull[]};

/** [set up epics] above the table, while there is no epic and no initiative. */
export interface EpicSetupItem {
  readonly kind: 'setup';
  readonly id: string;
}

export type EpicItem = EpicTableItem | EpicSetupItem | EpicMonitorItem;

/** A line of the screen: an item, or a text between the items (a heading, the "done when" sentence of the epic above it). */
export type EpicEntry = EpicTableItem
  | {readonly kind: 'head'; readonly text: string; readonly initiative: boolean}
  | {readonly kind: 'note'; readonly text: string};

/** A task of the screen, also in a folded group. */
export interface EpicTask {
  readonly key: string;
  readonly group: string;
  readonly lane: Lane | null;
  readonly fold: string;
}

export interface EpicsView {
  /** The lines above the list: the warning, the repositories not counted yet, why the last read failed. */
  readonly notes: readonly string[];
  /** No epic and no initiative: what they are and [set up epics] stand above the list. */
  readonly setup: boolean;
  readonly groups: readonly (readonly EpicEntry[])[];
  /** The button of setup, then the rows of the table that the cursor stops on, in order. */
  readonly items: readonly (EpicSetupItem | EpicTableItem)[];
  readonly tasks: readonly EpicTask[];
  /** What shows in place of the list while no group shows. */
  readonly empty: readonly string[];
  /** The epics that the state filter of the settings hides (model/epics-config.ts). */
  readonly hidden: number;
}

const isItem = (e: EpicEntry): e is EpicTableItem => e.kind !== 'head' && e.kind !== 'note';
/** The open and queued tasks of a group: the sum of its open counts. */
export const openCount = (g: EpicGroup): number => g.open.needs + g.open.working + g.open.landable + g.open.queued + g.open.quiet;
export const epicItemId = (epicId: string): string => `e:${epicId}`;
export const NONE_ID = 'none';
export const DONE_ID = 'done';
export const SETUP_ID = 'setup';
export const READING = 'reading the epics …';
const refKey = (l: EpicLane): string => `${l.root}#${l.lane}`;

/** "owner/name" of a pull request URL, else empty. */
const slugOf = (url: string): string => /^https?:\/\/[^/]+\/([^/]+\/[^/]+)\/pull\/\d+/.exec(url)?.[1] ?? '';
const nameOf = (slug: string): string => slug.slice(slug.indexOf('/') + 1);

/** A pull request as the lists name it. */
export interface NamedPr {
  readonly conflict?: true;
  readonly pr: PullRequest;
  readonly label: string;
  readonly tone: PrTone;
  readonly url: string;
}

/**
 * The pull requests of a lane, in its order. The repository is before the number ("shed#12")
 * only when it is not the one of the lane, or when two of them have the same number. The repository of the
 * lane is the one of its own pull request (a mentioned one has no headRefOid), else the one with the name
 * of its folder.
 */
export function lanePrs(lane: Lane): NamedPr[] {
  const prs = lane.prs;
  const slugs = prs.map((p) => slugOf(p.url));
  const own = prs.findIndex((p) => p.headRefOid);
  const home = own >= 0 ? slugs[own] : slugs.find((s) => nameOf(s) === lane.repo);
  return prs.map((p, i) => {
    const slug = slugs[i] ?? '';
    const named = slug !== '' && (slug !== home || prs.some((q, j) => q.number === p.number && slugs[j] !== slug));
    const twin = slugs.some((s) => s !== slug && nameOf(s) === nameOf(slug));
    return {pr: p, label: `${named ? (twin ? slug : nameOf(slug)) : ''}${prLabel(p)}`, tone: prTone(p), url: p.url, ...(p.conflict ? {conflict: true} : {})};
  });
}

/** The short repository name before a number: by the slug of a pull request ("" while the screen has one repository only). */
export type ShortName = (slug: string) => string;
const NO_SHORT: ShortName = () => '';

/** The slug of a pull request of a lane: from its URL, else the name of the lane's folder. */
export const prSlug = (lane: Lane, p: PullRequest): string => slugOf(p.url) || lane.repo;

/** The order of the PRs column: open, then draft, merged and closed; the newest (the highest number) first in each. */
const TONE_RANK: Readonly<Record<PrTone, number>> = {open: 0, approved: 0, changes: 0, unknown: 0, draft: 1, merged: 2, closed: 3};

/** The pull requests of the PRs column of these lanes: each one once, as "ds#12" (short), open ones first (TONE_RANK). */
export function lanePulls(lanes: readonly (Lane | null)[], short: ShortName = NO_SHORT): EpicPull[] {
  const seen = new Set<string>();
  const out: EpicPull[] = [];
  for (const l of lanes) {
    for (const p of l ? l.prs : []) {
      const text = `${short(prSlug(l as Lane, p))}#${p.number}`;
      const id = p.url || text;
      if (seen.has(id)) continue;
      seen.add(id);
      out.push({text, number: p.number, tone: prTone(p), url: p.url, ...(p.conflict ? {conflict: true} : {})});
    }
  }
  return out.sort((a, b) => TONE_RANK[a.tone] - TONE_RANK[b.tone] || b.number - a.number);
}

/** The pull request lines of a task (lanePrs), as the details name them. */
export function taskPrs(task: EpicTaskItem): EpicPrItem[] {
  return (task.lane ? lanePrs(task.lane) : []).map(({pr, label, tone, url, conflict}) => ({kind: 'pr', id: `p:${task.key}:${url || pr.number}`, task, label, tone, url, ...(conflict ? {conflict} : {})}));
}

/** The task of a row: the task itself, or the one that a pull request line is under. */
export const taskOf = (i: EpicItem | undefined): EpicTaskItem | undefined => (i?.kind === 'task' ? i : i?.kind === 'pr' ? i.task : undefined);

/** The lane that the keys act on in a row: a task (also on one of its pull requests) or a monitor. */
export function laneOf(i: EpicItem | undefined): {readonly key: string; readonly name: string; readonly lane: Lane | null} | undefined {
  return i?.kind === 'monitor' ? {key: laneKey(i.lane), name: i.lane.lane, lane: i.lane} : taskOf(i);
}

/** The lanes by key, for the epics screen and for the App: an open lane wins over a closed one with the same name. */
export function openFirst(lanes: readonly Lane[]): ReadonlyMap<string, Lane> {
  const out = new Map<string, Lane>();
  for (const l of lanes) if (l.section !== 'closed' || !out.has(laneKey(l))) out.set(laneKey(l), l);
  return out;
}

/** "closeable": every task is closed, and the user did not close or park the epic. */
const isReady = (e: Epic): boolean => e.work === 'close' && e.state === 'open';

/** The sentence that says when the epic is finished. */
export const doneWhen = (e: Epic): string => `done when: ${e.done || 'not set'}`;

/** The next step of an epic, from its state: X is its first open task with that state. The epics screen shows its PRs column in the place of this text. */
export function nextStep(e: Epic): string {
  if (e.state === 'parked') return '';
  if (isReady(e)) return 'check "done when"';
  const x = e.lanes.find((l) => l.place === 'open' && l.work === e.work)?.lane;
  if (!x) return '';
  switch (e.work) {
    case 'needs': return `answer ${x}`;
    case 'working': return `${x} runs`;
    case 'landable': return `land ${x}`;
    case 'queued': return `${x} is queued`;
    default: return '';
  }
}

/**
 * The screen: each initiative with its epics (the closed ones that still have an open task last),
 * NO INITIATIVE, PARKED, No epic, Done. A group with nothing in it does not show. The filter keeps
 * the initiatives, epics and tasks whose name has it; a task that it finds opens its epic, and the
 * folds stay as they are. read undefined: no file of the epics yet.
 */
export function epicsScreen(given: EpicsRead | undefined, lanes: ReadonlyMap<string, Lane>, folds: EpicFolds, filter: string, now: string, config: EpicsConfig = EPICS_CONFIG): EpicsView {
  const read = given ?? NO_FILE;
  const d = read.data;
  if (!d) return {notes: [], setup: false, groups: [], items: [], tasks: [], empty: read.error ? [read.error, 'r tries again'] : [READING], hidden: 0};
  let hidden = 0;
  // the short repository names of every pull request of the screen; with one repository a bare "#12"
  const screenLanes = [...d.epics.flatMap((e) => e.lanes), ...d.none.lanes].map((l) => lanes.get(refKey(l))).filter((l): l is Lane => l !== undefined);
  const short = abbrevs(screenLanes.flatMap((l) => l.prs.map((p) => prSlug(l, p))), d.pr_abbrevs);
  const shortOf: ShortName = short.of.size > 1 ? (s) => short.of.get(s) ?? '' : NO_SHORT;
  const shows = (e: Epic): boolean => !config.hidden.includes(epicState(e));
  const sorted = (es: readonly Epic[]): readonly Epic[] => (config.sort === 'name' ? [...es].sort((a, b) => a.name.localeCompare(b.name)) : es);
  const epicPulls = (e: Epic): EpicPull[] => lanePulls(e.lanes.map((l) => lanes.get(refKey(l)) ?? null), shortOf);
  const f = filter.toLowerCase();
  const hit = (name: string): boolean => f !== '' && name.toLowerCase().includes(f);
  const groups: EpicEntry[][] = [];
  const tasks: EpicTask[] = [];
  const foldOf = (id: string, byDefault: boolean, forced: boolean): Fold => ({folded: !forced && isFolded(folds, id, byDefault), byDefault, forced});

  const taskItems = (g: EpicGroup, group: string, all: boolean): EpicTaskItem[] => g.lanes.filter((l) => l.place === 'open' && (all || hit(l.lane)))
    .map((l) => {
      const lane = lanes.get(refKey(l)) ?? null;
      const fold = `t:${l.repo}#${l.lane}`;
      return {kind: 'task', id: `t:${refKey(l)}`, key: refKey(l), group, name: l.lane, ref: l, lane, prs: lane?.prs.length ?? 0, fold, pulls: lanePulls([lane], shortOf), ...foldOf(fold, true, false)};
    });
  const keep = (items: readonly EpicTaskItem[]): void => { for (const i of items) tasks.push({key: i.key, group: i.group, lane: i.lane, fold: i.fold}); };
  const drawn = (items: readonly EpicTaskItem[]): EpicTableItem[] => items.flatMap((i): EpicTableItem[] => (i.folded ? [i] : [i, ...taskPrs(i)]));

  const epicEntries = (e: Epic, parent: boolean): EpicEntry[] => {
    const id = epicItemId(e.id);
    const named = !f || parent || hit(e.name);
    const found = f !== '' && e.lanes.some((l) => l.place === 'open' && hit(l.lane));
    if (!named && !found) return [];
    if (!shows(e)) { hidden += 1; return []; }
    const ready = isReady(e);
    const item: EpicTableItem = {kind: 'epic', id, epic: e, ready, pulls: epicPulls(e), ...foldOf(id, ready, found)};
    const under = taskItems(e, id, named);
    keep(under);
    if (item.folded) return [item];
    return [item, ...(ready ? [{kind: 'note' as const, text: doneWhen(e)}] : []), ...drawn(under)];
  };
  const known = new Set(d.initiatives.map((i) => i.id));
  // the live epics of a heading: the open ones, then the closed ones that still have an open task
  const live = (es: readonly Epic[]): Epic[] => [...sorted(es.filter((e) => e.state === 'open')), ...sorted(es.filter((e) => e.state === 'closed' && openCount(e) > 0))];
  const headed = (text: string, es: readonly Epic[], initiative: boolean): void => {
    const under = es.flatMap((e) => epicEntries(e, initiative && hit(text)));
    if (under.length) groups.push([{kind: 'head', text, initiative}, ...under]);
  };
  for (const i of d.initiatives) headed(i.name, live(d.epics.filter((e) => e.initiative === i.id)), true);
  headed('No initiative', live(d.epics.filter((e) => !known.has(e.initiative))), false);
  headed('Parked', sorted(d.epics.filter((e) => e.state === 'parked')), false);

  const alone = taskItems(d.none, NONE_ID, !f);
  if (f ? alone.length : openCount(d.none)) {
    keep(alone);
    const item: EpicTableItem = {kind: 'none', id: NONE_ID, open: openCount(d.none), ...foldOf(NONE_ID, false, f !== '')};
    groups.push(item.folded ? [item] : [item, ...drawn(alone)]);
  }
  const from = Date.parse(now) - DONE_DAYS * 86_400_000;
  const initiativeOf = (e: Epic): string => d.initiatives.find((i) => i.id === e.initiative)?.name ?? '';
  const done = sorted(d.epics.filter((e) => e.state === 'closed' && openCount(e) === 0 && Date.parse(e.closed_at) >= from && (!f || hit(e.name) || hit(initiativeOf(e)))));
  if (done.length && config.hidden.includes('done')) hidden += done.length;
  else if (done.length) {
    const item: EpicTableItem = {kind: 'done', id: DONE_ID, count: done.length, ...foldOf(DONE_ID, true, f !== '')};
    groups.push(item.folded ? [item] : [item, ...done.map((e): EpicTableItem => ({kind: 'closed', id: `c:${e.id}`, epic: e, pulls: epicPulls(e)}))]);
  }

  const notes = [
    ...(read.error ? [`epics not read: ${read.error} · r tries again`] : []),
    ...(d.warning ? [d.warning] : []),
    ...(d.missing.length ? [`not counted yet: ${d.missing.map((r) => line(r.split('/').filter(Boolean).at(-1) ?? r)).join(', ')}`] : []),
    ...(short.changed.length && shortOf !== NO_SHORT ? [`PR names made unique: ${short.changed.join(', ')}`] : []),
  ];
  const setup = noEpics(read);
  const empty = f ? [`No match for "${filter}". Esc clears the filter.`] : setup ? [] : hidden ? ['The state filter hides every epic. C or [configure] changes it.']
    : [d.epics.length ? 'Every epic is closed. "show the epics" in the chat lists them.' : 'No epic to show. Make one in the chat.'];
  return {notes, setup, groups, items: [...(setup ? [{kind: 'setup' as const, id: SETUP_ID}] : []), ...groups.flat().filter(isItem)], tasks, empty: groups.length ? [] : empty, hidden};
}

// ---- the cursor ----

/** The selected row: its id, the group that holds it (its own id for a group), and its place when it was selected; task: the row of its task, for a pull request. */
export interface EpicCursor {
  readonly id: string;
  readonly group: string;
  readonly at: number;
  readonly task?: string;
}

/** The group that holds an item: the epic (or No epic) of a task and of its pull requests, Done of a closed epic, the monitor of one of its questions, else the item itself. */
export function groupOf(i: EpicItem): string {
  if (i.kind === 'monitor') return monitorItemId(`L${laneKey(i.lane)}`);
  return taskOf(i)?.group ?? (i.kind === 'closed' ? DONE_ID : i.id);
}

/** Where the cursor is: its row; when the row is gone, its task (a pull request), then the epic of that task; when that is gone too, the nearest row. The first row of the table at the start (↑ goes to the monitors above it), -1 with no row. */
export function epicCursorIndex(items: readonly EpicItem[], c: EpicCursor | null): number {
  if (!items.length) return -1;
  if (!c) return Math.max(0, items.findIndex((i) => i.kind !== 'monitor'));
  const own = items.findIndex((i) => i.id === c.id);
  if (own >= 0) return own;
  const task = c.task === undefined ? -1 : items.findIndex((i) => i.id === c.task);
  if (task >= 0) return task;
  const group = items.findIndex((i) => i.id === c.group);
  return group >= 0 ? group : Math.max(0, Math.min(items.length - 1, c.at));
}

// ---- the epics of the next move card ----

/** The place of each open lane's epic in the order of the user, and its name, by lane key (a closed lane can have the name of an open one); null with no epic at all. */
export function epicRanks(read: EpicsRead | undefined): ReadonlyMap<string, {readonly at: number; readonly name: string}> | null {
  const epics = read?.data?.epics ?? [];
  if (!epics.length) return null;
  return new Map(epics.flatMap((e, at) => e.lanes.filter((l) => l.place === 'open').map((l) => [refKey(l), {at, name: e.name}] as const)));
}
