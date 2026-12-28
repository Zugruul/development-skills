// The standup screen's data (the top tab "standup"): view-standup.json of each lane folder, as the
// engine wrote it (src/standup.sh su_summary), checked and merged. No file read here: the source
// (source/file-source.ts) reads the files and gives their text. A front end only lays the summary
// out: day first: Still going, then one block per day, newest first, each with one group per
// repository, its items by project (no project heading); a block and a group fold (standupItems). What Enter opens and the day labels
// are decided here, so every front end does the same.

import {keepLast} from './keep.js';
import {canShareAll} from './standup.js';
import type {Lane, MergeStatus, StandupArchiveCounts, StandupDay, StandupDone, StandupGoing, StandupGroup, StandupLaneRef, StandupPr, StandupStatus, StandupSummary} from './types.js';

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const str = (v: unknown): string => (typeof v === 'string' ? v : '');
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const MERGE_STATUSES: readonly MergeStatus[] = ['ready', 'blocked', 'draft', 'merged', 'closed'];
const STATUSES: readonly StandupStatus[] = ['in_progress', 'in_review', 'blocked', 'needs_you'];

function pr(v: unknown): StandupPr | null {
  if (!isObject(v) || typeof v['n'] !== 'number' || typeof v['url'] !== 'string') return null;
  const status = MERGE_STATUSES.find((s) => s === v['merge_status']);
  return {n: v['n'], url: v['url'], ...(status ? {merge_status: status} : {}), ...(v['conflict'] === true ? {conflict: true} : {})};
}

function lanes(v: unknown): StandupLaneRef[] {
  if (!Array.isArray(v)) return [];
  return v.flatMap((l) => (isObject(l) && typeof l['lane'] === 'string' && (l['where'] === 'open' || l['where'] === 'closed' || l['where'] === 'cleared')
    ? [{lane: l['lane'], where: l['where']}] : []));
}

/** The archive counts of a summary file; undefined when it has none or they are not counts. */
function archiveCounts(v: unknown): StandupArchiveCounts | undefined {
  if (!isObject(v) || typeof v['entries'] !== 'number' || typeof v['days'] !== 'number') return undefined;
  return {entries: Math.max(0, Math.floor(v['entries'])), days: Math.max(0, Math.floor(v['days'])), through: DAY.test(str(v['through'])) ? str(v['through']) : null};
}

/** The repository and project of an item in the file: repo '' when the file has none (an older engine). */
function group(v: Record<string, unknown>): {repo: string; project: string | null} {
  return {repo: str(v['repo']), project: typeof v['project'] === 'string' && v['project'] !== '' ? v['project'] : null};
}

/** One file's text as a summary of repository `root`; null when it is not one (a bad or newer file). */
export function parseStandupSummary(text: string, root: string): StandupSummary | null {
  let data: unknown;
  try { data = JSON.parse(text); } catch { return null; }
  if (!isObject(data) || data['view_version'] !== 1 || !DAY.test(str(data['since'])) || !DAY.test(str(data['today']))) return null;
  const going: StandupGoing[] = (Array.isArray(data['still_going']) ? data['still_going'] : []).flatMap((g): StandupGoing[] => {
    if (!isObject(g) || typeof g['key'] !== 'string' || typeof g['name'] !== 'string') return [];
    const status = STATUSES.includes(g['status'] as StandupStatus) ? g['status'] as StandupStatus : 'in_progress';
    return [{key: g['key'], name: g['name'], status, started: DAY.test(str(g['started'])) ? str(g['started']) : null,
      age_days: typeof g['age_days'] === 'number' && g['age_days'] >= 0 ? Math.floor(g['age_days']) : 0, now: str(g['now']), pr: pr(g['pr']), lanes: lanes(g['lanes']), root, ...group(g)}];
  });
  const days: StandupDay[] = (Array.isArray(data['days']) ? data['days'] : []).flatMap((d): StandupDay[] => {
    if (!isObject(d) || !DAY.test(str(d['day']))) return [];
    const done: StandupDone[] = (Array.isArray(d['done']) ? d['done'] : []).flatMap((x): StandupDone[] => (
      isObject(x) && typeof x['key'] === 'string' && typeof x['name'] === 'string'
        ? [{key: x['key'], name: x['name'], pr: pr(x['pr']), lanes: lanes(x['lanes']), at: str(x['at']), root, ...group(x)}] : []));
    return done.length ? [{day: str(d['day']), done}] : [];
  });
  const archive = archiveCounts(data['archive']);
  const summary = str(data['summary']).trim();
  return {since: str(data['since']), today: str(data['today']), ...(summary ? {summary} : {}), still_going: going, days, ...(archive ? {archive} : {}), roots: [root]};
}

/**
 * The summaries of several lane folders as one: since the earliest, today the latest, Still going
 * newest start first, the days newest first with each day's changes newest first. Undefined when
 * no folder has a summary.
 */
export function mergeStandupSummaries(all: readonly (StandupSummary | null)[]): StandupSummary | undefined {
  const have = all.filter((s): s is StandupSummary => s !== null);
  if (have.length <= 1) return have[0];
  const byDay = new Map<string, StandupDone[]>();
  for (const s of have) for (const d of s.days) byDay.set(d.day, [...(byDay.get(d.day) ?? []), ...d.done]);
  return {
    since: have.map((s) => s.since).sort()[0] ?? '',
    today: have.map((s) => s.today).sort().at(-1) ?? '',
    ...mergedSummary(have),
    still_going: have.flatMap((s) => s.still_going).sort((a, b) => (b.started ?? '').localeCompare(a.started ?? '')),
    days: [...byDay].sort((a, b) => b[0].localeCompare(a[0])).map(([day, done]) => ({day, done: [...done].sort((a, b) => b.at.localeCompare(a.at))})),
    ...mergedArchive(have),
    roots: have.flatMap((s) => s.roots),
  };
}

/** The plain summaries of several repositories as one: each after its repository folder name. Nothing when none has one. */
function mergedSummary(have: readonly StandupSummary[]): {summary?: string} {
  const all = have.flatMap((s) => (s.summary ? [`${folderName(s.roots[0] ?? '')}: ${s.summary}`] : []));
  return all.length ? {summary: all.join(' ')} : {};
}

/** The archive counts of several summaries added up; through the latest. Nothing when none has an archive. */
function mergedArchive(have: readonly StandupSummary[]): {archive?: StandupArchiveCounts} {
  const all = have.flatMap((s) => (s.archive ? [s.archive] : []));
  if (!all.length) return {};
  const through = all.flatMap((a) => (a.through ? [a.through] : [])).sort().at(-1) ?? null;
  return {archive: {entries: all.reduce((n, a) => n + a.entries, 0), days: all.reduce((n, a) => n + a.days, 0), through}};
}

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** A day (YYYY-MM-DD) as "Wed Dec 9"; the day itself when it is not one. */
export function weekdayText(day: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  if (!m) return day;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  return `${WEEKDAYS[d.getUTCDay()]} ${MONTHS[d.getUTCMonth()]} ${d.getUTCDate()}`;
}

/** A day block's label: "Today · Wed Dec 9", "Yesterday · Tue Dec 8", else "Mon Dec 7". */
export function dayLabel(day: string, today: string): string {
  const diff = Math.round((Date.parse(`${today}T00:00:00Z`) - Date.parse(`${day}T00:00:00Z`)) / 86_400_000);
  if (diff === 0) return `Today · ${weekdayText(day)}`;
  if (diff === 1) return `Yesterday · ${weekdayText(day)}`;
  return weekdayText(day);
}

/** The age at the right of a Still going item: today, 1 day, N days. */
export function ageText(days: number): string {
  return days <= 0 ? 'today' : days === 1 ? '1 day' : `${days} days`;
}

/** A status as its mark: a half circle while it goes, a square while it is blocked or waits for the user. Never colour alone. */
export function statusMark(status: StandupStatus): '◐' | '■' {
  return status === 'blocked' || status === 'needs_you' ? '■' : '◐';
}

/** The last folder of a path: the repository's name for an item of an older engine's file. */
const folderName = (path: string): string => path.replace(/[\\/]+$/, '').split(/[\\/]/).pop() || path;

/** An item's repository: its repo, else the name of its root's folder. */
const repoOf = (x: StandupGoing | StandupDone): string => x.repo || folderName(x.root);

/** A plain order of strings, by code point, as jq sorts them (src/standup.sh su_gorder). */
const byCode = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

/**
 * The items of one repository ordered by project, an item with no project last; the order inside a
 * project kept (as su_porder: Array.prototype.sort is stable).
 */
function byProject<T extends StandupGoing | StandupDone>(items: readonly T[]): T[] {
  return [...items].sort((a, b) => Number(a.project === null) - Number(b.project === null) || byCode(a.project ?? '', b.project ?? ''));
}

/**
 * The groups of the screen: one per repository, by repository (as su_gorder); project is null and
 * the label is the repository. Each holds its Still going items and its days, its items by project
 * (byProject); a day with none of its changes is left out. Empty when nothing is going or done.
 */
export function standupGroups(s: StandupSummary | undefined): StandupGroup[] {
  if (!s) return [];
  const repos = [...new Set([...s.still_going, ...s.days.flatMap((d) => d.done)].map(repoOf))].sort(byCode);
  return repos.map((repo) => ({
    repo,
    project: null,
    label: repo,
    still_going: byProject(s.still_going.filter((x) => repoOf(x) === repo)),
    days: s.days.flatMap((d) => {
      const done = byProject(d.done.filter((x) => repoOf(x) === repo));
      return done.length ? [{day: d.day, done}] : [];
    }),
  }));
}

/** One day block of the screen (Still going first, then each day, newest first) and its groups. */
export interface StandupBlockGroup<T> {
  /** The fold id: the block id, a slash, then the repository. A kept fold id of an older panel
   * (block/repo (project)) matches no group and is ignored. */
  readonly id: string;
  readonly label: string;
  readonly items: readonly T[];
}
export type StandupBlock =
  | {readonly kind: 'going'; readonly id: 'going'; readonly day: null; readonly groups: readonly StandupBlockGroup<StandupGoing>[]; readonly count: number}
  | {readonly kind: 'day'; readonly id: string; readonly day: string; readonly groups: readonly StandupBlockGroup<StandupDone>[]; readonly count: number};

/** The groups of a list of items, one per repository, in the su_gorder order, its items by project, with their fold ids under `block`. */
function groupsOf<T extends StandupGoing | StandupDone>(block: string, items: readonly T[]): StandupBlockGroup<T>[] {
  const repos = [...new Set(items.map(repoOf))].sort(byCode);
  return repos.map((repo) => ({id: `${block}/${repo}`, label: repo, items: byProject(items.filter((x) => repoOf(x) === repo))}));
}

/**
 * The blocks of the screen, day first (as src/standup.sh su_summary_text): Still going (left out
 * when nothing goes), then one block per day with changes, newest first. Under each block, one group
 * per repository (su_gorder order), its items by project, else in the summary's order.
 */
export function standupBlocks(s: StandupSummary | undefined): StandupBlock[] {
  if (!s) return [];
  const out: StandupBlock[] = [];
  if (s.still_going.length) out.push({kind: 'going', id: 'going', day: null, groups: groupsOf('going', s.still_going), count: s.still_going.length});
  for (const d of s.days) if (d.done.length) out.push({kind: 'day', id: d.day, day: d.day, groups: groupsOf(d.day, d.done), count: d.done.length});
  return out;
}

/** The fold ids of every block: what collapse all collapses. */
export function standupBlockIds(s: StandupSummary | undefined): string[] {
  return standupBlocks(s).map((b) => b.id);
}

/**
 * The stops of the cursor in order: each block heading, then (when the block is open) each group
 * heading, then (when the group is open) its items. `collapsed`: the fold ids of the collapsed
 * blocks and groups (panel-ui.json standup_collapsed).
 */
export type StandupItem =
  | {readonly kind: 'block'; readonly id: string; readonly block: StandupBlock}
  | {readonly kind: 'group'; readonly id: string; readonly block: StandupBlock; readonly label: string; readonly count: number}
  | {readonly kind: 'going'; readonly item: StandupGoing; readonly group: string}
  | {readonly kind: 'done'; readonly item: StandupDone; readonly day: string; readonly group: string};
export function standupItems(s: StandupSummary | undefined, collapsed: ReadonlySet<string> = NO_FOLDS): StandupItem[] {
  const out: StandupItem[] = [];
  for (const b of standupBlocks(s)) {
    out.push({kind: 'block', id: b.id, block: b});
    if (collapsed.has(b.id)) continue;
    for (const g of b.groups) {
      out.push({kind: 'group', id: g.id, block: b, label: g.label, count: g.items.length});
      if (collapsed.has(g.id)) continue;
      if (b.kind === 'going') for (const item of b.groups.find((x) => x.id === g.id)?.items ?? []) out.push({kind: 'going', item, group: g.id});
      else for (const item of b.groups.find((x) => x.id === g.id)?.items ?? []) out.push({kind: 'done', item, day: b.day, group: g.id});
    }
  }
  return out;
}
export const NO_FOLDS: ReadonlySet<string> = new Set();

/** The fold id a stop belongs to: a heading its own, an item its group. */
export function foldIdOf(item: StandupItem): string {
  return item.kind === 'block' || item.kind === 'group' ? item.id : item.group;
}

/** How many changes finished on `day`: the count the footer gives when that day is copied. */
export function dayItemCount(s: StandupSummary | undefined, day: string): number {
  return s?.days.find((d) => d.day === day)?.done.length ?? 0;
}

/**
 * What Enter (or a click) on an item opens: the first of its lanes, in the summary's order (open,
 * then CLOSED, then cleared), that the control list shows, as its lane key; null when none is shown
 * (every lane of it was cleared).
 */
export function itemLaneKey(item: StandupGoing | StandupDone, shown: ReadonlyMap<string, Lane>): string | null {
  for (const ref of item.lanes) {
    for (const [key, l] of shown) if (l.lane === ref.lane && l.root === item.root) return key;
  }
  return null;
}

export const LANE_CLEARED = "this change's lane was cleared";
export const NEEDS_NEWER_ENGINE = 'the standup summary needs a newer engine';
/** The line shown instead when the engine is current but could not build the summary (view-standup.error). */
export const standupFailedText = (reason: string): string => `standup summary failed: ${reason}`;

/** The share id of a change ([share] beside it): its repository root and key. */
export const shareIdOf = (item: StandupGoing | StandupDone): string => `${item.root}\n${item.key}`;
/** The share id of a day heading ([share] beside its [copy]). */
export const shareDayId = (day: string): string => `day:${day}`;
export const NO_SHARE: ReadonlySet<string> = new Set();

/** The lanes of a change that the control list shows and that have updates not shared yet: what its [share] writes. */
export function itemShareLanes(item: StandupGoing | StandupDone, shown: ReadonlyMap<string, Lane>): Lane[] {
  const out: Lane[] = [];
  for (const ref of item.lanes) {
    for (const l of shown.values()) if (l.lane === ref.lane && l.root === item.root && canShareAll(l) && !out.includes(l)) out.push(l);
  }
  return out;
}

/** The share ids of the changes and days with something to share (a [share] shows beside each). */
export const standupShareable = keepLast(2, (s: StandupSummary | undefined, shown: ReadonlyMap<string, Lane>): ReadonlySet<string> => {
  if (!s) return NO_SHARE;
  const out = new Set<string>();
  for (const x of s.still_going) if (itemShareLanes(x, shown).length) out.add(shareIdOf(x));
  for (const d of s.days) for (const x of d.done) if (itemShareLanes(x, shown).length) { out.add(shareIdOf(x)); out.add(shareDayId(d.day)); }
  return out.size ? out : NO_SHARE;
});

/** The lanes a [share] (or s) at a stop writes: a change its own; a day or a repository heading every change under it. */
export function stopShareLanes(stop: StandupItem, shown: ReadonlyMap<string, Lane>): Lane[] {
  const items: readonly (StandupGoing | StandupDone)[] = stop.kind === 'going' || stop.kind === 'done' ? [stop.item]
    : stop.kind === 'block' ? stop.block.groups.flatMap((g) => g.items as readonly (StandupGoing | StandupDone)[])
      : (stop.block.groups.find((g) => g.id === stop.id)?.items ?? []) as readonly (StandupGoing | StandupDone)[];
  const out: Lane[] = [];
  for (const x of items) for (const l of itemShareLanes(x, shown)) if (!out.includes(l)) out.push(l);
  return out;
}
