/**
 * A lane's lifecycle (view.json lifecycle, references/lifecycle.md): the user's own stages from the
 * start to production. The lane row shows "stage n/N"; the lane's details show every stage, with when
 * and by whom it was reached (a stage may take days), and the user's next step as a button.
 */
import type {Lane, LaneLifecycle, LifecycleStage} from './types.js';
import {fitSegs, seg, type Line, type Seg} from './lines.js';

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const s = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);

/** view.json lifecycle -> LaneLifecycle; null when absent or not an object. */
export function toLifecycle(raw: unknown): LaneLifecycle | null {
  if (!isObj(raw) || typeof raw['name'] !== 'string') return null;
  const stages: LifecycleStage[] = Array.isArray(raw['stages'])
    ? raw['stages'].filter(isObj).map((st) => ({
        id: String(st['id'] ?? ''),
        on: String(st['on'] ?? ''),
        by: st['by'] === 'me' ? 'me' : 'plugin',
        status: s(st['status']),
        manual: st['manual'] === true,
        lane: st['lane'] === 'done' || st['lane'] === 'closed' ? st['lane'] : null,
        done: st['done'] === true,
        at: s(st['at']),
        who: s(st['who']),
      }))
    : [];
  const next = isObj(raw['next'])
    ? {id: String(raw['next']['id'] ?? ''), on: String(raw['next']['on'] ?? ''), by: raw['next']['by'] === 'me' ? ('me' as const) : ('plugin' as const), status: s(raw['next']['status'])}
    : null;
  const problem = isObj(raw['problem']) ? {stage: String(raw['problem']['stage'] ?? ''), at: s(raw['problem']['at'])} : null;
  return {
    name: raw['name'],
    file: s(raw['file']),
    items: Array.isArray(raw['items']) ? raw['items'].filter((i): i is string => typeof i === 'string') : [],
    stage: s(raw['stage']),
    status: s(raw['status']),
    lane: raw['lane'] === 'done' || raw['lane'] === 'closed' ? raw['lane'] : null,
    since: s(raw['since']),
    stages,
    next,
    problem,
    deploy_window: s(raw['deploy_window']),
  };
}

/** "10:05" today, else "Dec 16 10:05": a stage may take days. */
export function stamp(at: string | null, now: string): string {
  if (!at) return '';
  const d = new Date(at);
  if (Number.isNaN(d.getTime())) return '';
  const n = new Date(now || Date.now());
  const hm = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  if (d.toDateString() === n.toDateString()) return hm;
  return `${d.toLocaleString('en-US', {month: 'short'})} ${d.getDate()} ${hm}`;
}

/** "3d 4h", "5h", "12m": how long since. */
export function since(at: string | null, now: string): string {
  if (!at) return '';
  const ms = new Date(now || Date.now()).getTime() - new Date(at).getTime();
  if (!Number.isFinite(ms) || ms < 0) return '';
  const m = Math.floor(ms / 60000), h = Math.floor(m / 60), d = Math.floor(h / 24);
  if (d > 0) return `${d}d${h % 24 ? ` ${h % 24}h` : ''}`;
  if (h > 0) return `${h}h`;
  return `${m}m`;
}

/** The row line: "◆ stage 6/9 · in stage · waiting 2d", or null without a lifecycle. */
export function lifecycleRowText(lane: Lane, now: string): string | null {
  const lc = lane.lifecycle;
  if (!lc) return null;
  const i = lc.stages.findIndex((st) => st.id === lc.stage);
  const wait = lc.next?.by === 'me' && lc.since ? ` · waiting ${since(lc.since, now)}` : '';
  const prob = lc.problem ? ` · PROBLEM at ${lc.problem.stage}` : '';
  return `◆ stage ${i + 1}/${lc.stages.length}${lc.status ? ` · ${lc.status}` : lc.stage ? ` · ${lc.stage}` : ''}${prob}${wait}`;
}

const who = (st: LifecycleStage): string => (st.who === 'me' ? 'you' : st.who === 'plugin' ? (st.on === 'check' ? 'check passed' : 'auto') : st.who ?? '');

/** The lifecycle block of the lane's details: a header, then one line per stage, the next with its buttons. */
export function lifecycleLines(lane: Lane, width: number, now: string): Line[] {
  const lc = lane.lifecycle;
  if (!lc || !lc.stages.length) return [];
  const fileName = lc.file ? lc.file.split('/').pop() ?? lc.file : lc.name;
  const head: Seg[] = [seg('LIFECYCLE ', 'grey', true), {...seg(fileName, 'cyan'), ...(lc.file ? {open: lc.file} : {})}];
  if (lc.items.length) head.push(seg(` · task ${lc.items.join(', ')}`, 'grey'));
  if (lc.deploy_window) head.push(seg(` · deploy window ${lc.deploy_window}`, 'grey'));
  const out: Line[] = [...fitSegs(head, width, 2)];
  const idW = Math.min(14, Math.max(...lc.stages.map((st) => st.id.length)) + 2);
  const stW = Math.min(24, Math.max(...lc.stages.map((st) => (st.status ?? '-').length)) + 2);
  lc.stages.forEach((st) => {
    const current = st.id === lc.stage;
    const next = lc.next?.id === st.id;
    const mark = current ? '●' : st.done ? '✓' : '○';
    const line: Seg[] = [seg(`  ${mark} `, current ? 'cyan' : st.done ? 'green' : 'grey', current), seg(st.id.padEnd(idW), current ? undefined : 'grey', current), seg((st.status ?? '-').padEnd(stW), current ? undefined : 'grey')];
    if (st.done && st.at) line.push(seg(`${stamp(st.at, now)} ${who(st)}`, 'grey'));
    if (current && lc.since && !lc.next) line.push(seg(' · the end', 'grey'));
    if (current && lc.problem) line.push(seg(` PROBLEM ${stamp(lc.problem.at, now)}`, 'red', true));
    if (next) {
      if (st.by === 'me') {
        line.push(seg('you: ', 'amber'), {...seg(`[${st.on}]`, 'amber', true), mark: st.on}, seg(' '), {...seg('[problem]', 'red'), mark: 'problem'});
        if (lc.since) line.push(seg(` waiting ${since(lc.since, now)}`, 'grey'));
      } else {
        line.push(seg(st.manual ? `${st.on} (yours; the plugin follows)` : `next: ${st.on === 'check' ? 'its check' : st.on}`, 'grey'));
      }
    } else if (!st.done) {
      line.push(seg(st.by === 'me' ? `you${st.lane === 'closed' ? ' → lane closes' : ''}` : st.manual ? 'yours' : 'auto', 'grey'));
    }
    if (st.lane === 'done' && !st.done) line.push(seg(' · lane done, kept open', 'grey'));
    out.push(...fitSegs(line, width, idW + 4));
  });
  return [...out, []];
}

/** The confirm text of a mark: what it does. */
export function markText(lane: Lane, event: string): string {
  const lc = lane.lifecycle;
  if (event === 'problem') {
    return `Marks a problem at stage ${lc?.stage ?? '?'}: sets its problem status on ${lc?.items.join(', ') || 'the task'} and asks the orchestrator to send the work back.`;
  }
  const n = lc?.next;
  return `Moves ${lane.lane} to stage ${n?.id ?? '?'}${n?.status ? `: sets "${n.status}" on ${lc?.items.join(', ') || 'its task'}` : ''} (lifecycle.sh mark --event ${event}).`;
}
