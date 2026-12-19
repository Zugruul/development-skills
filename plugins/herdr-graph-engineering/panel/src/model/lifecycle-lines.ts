/**
 * The lifecycle block of a lane's details (a cell module): every stage of the lane's lifecycle, with
 * when and by whom it was reached, and the user's next step as a button. The data is in lifecycle.ts.
 */
import type {Lane, LifecycleStage} from './types.js';
import {fitSegs, seg, type Line, type Seg} from './lines.js';
import {since, stamp} from './lifecycle.js';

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

