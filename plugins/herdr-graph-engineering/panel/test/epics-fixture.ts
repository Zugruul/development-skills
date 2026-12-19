// Invented epics for the tests of the epics screen: a small garden. No real name is in it.
import {FIXTURE} from '../src/model/fixture.js';
import {openFirst, parseEpics, type EpicsRead} from '../src/model/epics.js';
import type {Lane, Question, ViewSnapshot} from '../src/model/types.js';

export const NOW = '2026-03-20T12:00:00Z';
export const ROOT = '/r/garden';
export const SHED = '/r/shed';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
/** One lane of the garden. */
export const lane = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, root: ROOT, repo: 'garden', section, branch: `feat/${name}`, owner: 'head', questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-03-20T10:30:00Z', closed: null, ...extra,
});
export const question = (id: number, extra: Partial<Question> = {}): Question => ({id, node: 'pick', kind: 'decision', asked_at: '2026-03-20T11:00:00Z', title: `Question ${id}`, text: `Question ${id} text`, ...extra});
const node = (name: string): Lane['nodes'][number] => ({...(base.nodes[0] as Lane['nodes'][number]), node: name, status: 'running', agent: `claude-${name}`, live: 'working'});

const WORK_TEXT: Record<string, string> = {needs: 'needs you', working: 'working', landable: 'ready to land', queued: 'queued', quiet: 'quiet', close: 'closeable'};
const WORK_OF: Record<string, string> = {needs: 'needs', landable: 'landable', queued: 'queued', planning: 'working', working: 'working', reviewing: 'working'};

/** One lane entry of an epic, as epic.sh show --json gives it. */
export const ref = (name: string, section: string, extra: Record<string, unknown> = {}): Record<string, unknown> => ({
  lane: name, place: section === 'closed' ? 'closed' : 'open', work: section === 'closed' ? 'closed' : WORK_OF[section] ?? 'quiet', section,
  created: '2026-03-01T00:00:00Z', closed: section === 'closed' ? '2026-03-10T00:00:00Z' : '', root: ROOT, repo: 'garden', ...extra,
});

/** One group of the output, its counts made from its lanes as epic.sh makes them. */
export function group(id: string, name: string, lanes: readonly Record<string, unknown>[], extra: Record<string, unknown> = {}): Record<string, unknown> {
  const open = {needs: 0, working: 0, landable: 0, queued: 0, quiet: 0} as Record<string, number>;
  for (const l of lanes) if (l['place'] === 'open') open[l['work'] as string] = (open[l['work'] as string] ?? 0) + 1;
  const first = ['needs', 'working', 'landable', 'queued', 'quiet'].find((k) => (open[k] ?? 0) > 0);
  const work = first ?? (lanes.length && extra['state'] !== 'closed' ? 'close' : 'quiet');
  const repos = [...new Map(lanes.map((l) => [l['root'], {root: l['root'], repo: l['repo']}])).values()];
  return {id, name, work, work_text: WORK_TEXT[work], total: lanes.length, closed: lanes.filter((l) => l['place'] !== 'open').length, open, since: '', last_closed: '', repos, lanes, ...extra};
}
export const epic = (id: string, name: string, lanes: readonly Record<string, unknown>[], extra: Record<string, unknown> = {}): Record<string, unknown> =>
  group(id, name, lanes, {done: '', initiative: '', state: 'open', link: '', closed_at: '', known: true, merged: [], cost: null, ...extra});
export const initiative = (id: string, name: string, extra: Record<string, unknown> = {}): Record<string, unknown> =>
  ({id, name, state: 'open', closed_at: '', work: 'quiet', work_text: 'quiet', total: 0, closed: 0, open: {needs: 0, working: 0, landable: 0, queued: 0, quiet: 0}, epics: [], ...extra});
export const closedRefs = (n: number, name: string): Record<string, unknown>[] => Array.from({length: n}, (_, i) => ref(`${name}-${i + 1}`, 'closed'));

export interface Show {
  readonly initiatives?: readonly Record<string, unknown>[];
  readonly epics?: readonly Record<string, unknown>[];
  readonly none?: readonly Record<string, unknown>[];
  readonly warning?: string;
  readonly missing?: readonly string[];
  /** pr_abbrevs: the short repository names that the user set. */
  readonly abbrevs?: Readonly<Record<string, string>>;
}
/** The text that epic.sh show --json prints. */
export const showText = (s: Show): string => JSON.stringify({view_version: 1, warning: s.warning ?? '', missing: s.missing ?? [], initiatives: s.initiatives ?? [], epics: s.epics ?? [],
  none: group('', 'No epic', s.none ?? [], {state: 'closed'}), ...(s.abbrevs ? {pr_abbrevs: s.abbrevs} : {})});
export const read = (s: Show): EpicsRead => ({data: parseEpics(showText(s)), error: ''});

/** The garden: two initiatives, one epic that needs the user, one closeable, one parked, two closed. */
export const GARDEN: Show = {
  initiatives: [initiative('green', 'A green garden'), initiative('tools', 'Tools that last')],
  epics: [
    epic('beds', 'Raised beds', [ref('fill-beds', 'reviewing'), ...closedRefs(4, 'bed')], {initiative: 'green', done: 'Every bed has soil.'}),
    epic('fence', 'New fence', [ref('paint-fence', 'needs'), ref('post-holes', 'working', {root: SHED, repo: 'shed'}), ...closedRefs(2, 'fence')], {initiative: 'green', done: 'The fence stands.'}),
    epic('shears', 'Sharp shears', closedRefs(3, 'shears'), {initiative: 'tools', done: 'Each blade cuts paper.'}),
    epic('pond', 'A pond', [ref('dig-pond', 'queued')], {}),
    epic('maze', 'Hedge maze', [ref('draw-maze', 'paused')], {state: 'parked'}),
    epic('path', 'Stone path', closedRefs(2, 'path'), {state: 'closed', closed_at: '2026-03-17T09:00:00Z', done: 'The path is dry.'}),
    epic('old', 'Old gate', closedRefs(1, 'gate'), {state: 'closed', closed_at: '2026-02-01T09:00:00Z'}),
  ],
  none: [ref('sweep-yard', 'working')],
};
export const LANES: readonly Lane[] = [
  lane('paint-fence', 'needs', {questions: [question(3)], nodes: [node('paint')]}),
  lane('sweep-yard', 'working', {nodes: [node('impl')]}),
  lane('post-holes', 'working', {root: SHED, repo: 'shed', nodes: [node('dig')]}),
  lane('fill-beds', 'reviewing', {nodes: [node('review-code')]}),
  lane('dig-pond', 'queued'),
  lane('draw-maze', 'paused'),
];
/** The lanes by key, as the App makes the map. */
export const lanesOf = openFirst;
export const SNAP: ViewSnapshot = {...FIXTURE, lanes: LANES, needs: [], notes: [], now: NOW, writtenAt: NOW, epics: read(GARDEN)};
export const snapOf = (s: Show, lanes: readonly Lane[] = LANES, extra: Partial<ViewSnapshot> = {}): ViewSnapshot => ({...SNAP, lanes, epics: read(s), ...extra});

/** A monitor of the garden, in the MONITORING group. */
export const monitor = (name: string, findings = 0, extra: Partial<Lane> = {}): Lane => lane(name, 'monitoring', {
  state: 'monitoring', pattern_name: 'monitor', nodes: [node('monitor')], recent: ['2026-03-20T11:50:00Z the soil is dry'],
  monitor: {targets: 'soil, rain', last_check: '2026-03-20T11:50:00Z', findings_open: findings, stopped: false, until: {text: 'the rain ends', ends_at: null, left_s: null}} as unknown as NonNullable<Lane['monitor']>, ...extra,
});
export const MONITORS: readonly Lane[] = [monitor('watch-soil', 2), monitor('watch-rain')];
