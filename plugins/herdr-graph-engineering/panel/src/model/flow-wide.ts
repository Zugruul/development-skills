// The wide map of the lane flow (panel-ux PR 6, the user's pick option B): used when the detail
// area is at least 100 columns wide and every station fits at a spacing of at least 8 columns.
// One horizontal track, left to right: a ruler of lane states above it (QUEUED … DONE, then a dim
// DEPLOYED slot), one station a graph node (parallel nodes stack: ┳ splits the track, ┛ joins it;
// more than 3 branches show as a list), then the post-PR steps. The path taken is a heavy green
// track ━, the way ahead a thin dim ─, the deployed slot dotted ┄. Review loops arc above the
// track (amber), gate loops below it (red), each with the retries recorded on its edge (×n; an
// edge never taken is dim ×0). Labels sit under the stations on two staggered rows; NOW, NEXT,
// WHY and a legend close it.

import {fit} from './derive.js';
import {seg, type ColorName, type Line, type Seg} from './lines.js';
import {loopNote, PHASES, waitingText, type FlowLoop, type FlowModel, type Phase, type Station} from './flow.js';
import {viewSwitch, STATUS_MARK} from './flow-cells.js';
import {phaseName} from './flow-tall.js';
import {SECTION_COLOR} from './tones.js';
import type {Lane, Section} from './types.js';

const LEFT = 7; // room for "QUEUED " before the first station
const MIN_SPACING = 8;
const MIN_WIDTH = 100;
const MAX_BRANCHES = 3;

interface Cell { ch: string; color?: ColorName; bold?: boolean; inverse?: boolean }

class Canvas {
  readonly cells: Cell[];
  constructor(readonly width: number) { this.cells = Array.from({length: width}, () => ({ch: ' '})); }
  put(x: number, text: string, style: Omit<Cell, 'ch'> = {}): void {
    [...text].forEach((ch, i) => { if (x + i >= 0 && x + i < this.width) this.cells[x + i] = {ch, ...style}; });
  }
  free(x: number, len: number): boolean {
    for (let i = x; i < x + len; i++) if (i < 0 || i >= this.width || this.cells[i]?.ch !== ' ') return false;
    return true;
  }
  line(): Line {
    const out: Seg[] = [];
    for (const c of this.cells) {
      const last = out[out.length - 1];
      if (last && last.color === c.color && !!last.bold === !!c.bold && !!last.inverse === !!c.inverse) out[out.length - 1] = {...last, text: last.text + c.ch};
      else out.push({text: c.ch, color: c.color, bold: c.bold, inverse: c.inverse});
    }
    while (out.length && /^\s*$/.test(out[out.length - 1]?.text ?? '')) out.pop();
    const last = out[out.length - 1];
    if (last) out[out.length - 1] = {...last, text: last.text.replace(/\s+$/, '')};
    return out;
  }
}

/** The number of columns: one a graph depth (parallel nodes share one), one a post-PR step. */
function columns(f: FlowModel): number {
  return f.stations.reduce((m, s) => Math.max(m, s.depth + 1), 0);
}

/** The narrowest width the wide map is drawn at: a narrower detail shows it cut at its width. */
export function wideMinWidth(f: FlowModel): number {
  return Math.max(MIN_WIDTH, LEFT + 2 + columns(f) * MIN_SPACING);
}

export function wideFitsFlow(f: FlowModel, width: number): boolean {
  const n = columns(f);
  return width >= MIN_WIDTH && n > 0 && Math.floor((width - LEFT - 2) / n) >= MIN_SPACING;
}

const REACHED = new Set(['done', 'now', 'changes', 'failed', 'skipped', 'closed']);

function phaseOfSection(section: Section): Phase | 'QUEUED' | null {
  switch (section) {
    case 'queued': return 'QUEUED';
    case 'planning': return 'PLANNING';
    case 'working': case 'reviewing': case 'needs': case 'paused': return 'WORKING';
    case 'landable': return 'LANDABLE';
    case 'merged': return 'MERGED';
    case 'done': return 'DONE';
    default: return null;
  }
}

export function wideLines(lane: Lane, f: FlowModel, now: string, width: number, cursor: number): Line[] {
  const n = columns(f);
  const sp = Math.max(MIN_SPACING, Math.floor((width - LEFT - 2) / Math.max(1, n)));
  const x = (col: number): number => LEFT + col * sp;
  const byCol: {s: Station; i: number}[][] = Array.from({length: n}, () => []);
  f.stations.forEach((s, i) => byCol[s.depth]?.push({s, i}));
  const out: Line[] = [];

  // the ruler of lane states
  const ruler = new Canvas(width);
  const cur = phaseOfSection(lane.section);
  const order: (Phase | 'QUEUED')[] = ['QUEUED', ...PHASES];
  const curAt = cur ? order.indexOf(cur) : -1;
  let end = 0;
  order.forEach((p, k) => {
    const first = f.stations.find((s) => s.phase === p);
    const name = p === 'QUEUED' ? 'QUEUED' : phaseName(p, f.states);
    const at = Math.max(p === 'QUEUED' ? 0 : first ? x(first.depth) : end + 1, k ? end + 1 : 0);
    const color: ColorName = p === 'DEPLOYED' ? 'dim' : k === curAt ? SECTION_COLOR[lane.section] : curAt >= 0 && k < curAt ? 'green' : 'dim';
    ruler.put(at, name, {color, bold: k === curAt});
    end = at + name.length;
  });
  out.push(ruler.line());

  const loopColor = (l: FlowLoop): ColorName => (l.stopped ? 'red' : l.taken === 0 ? 'dim' : l.kind === 'review' ? 'amber' : 'red');
  const colOf = (idx: number): number => f.stations[idx]?.depth ?? -1;
  /** Arcs on rows: each its own span, stacked where they overlap. */
  const arcs = (kind: FlowLoop['kind']): Line[] => {
    const rows: {a: number; b: number}[][] = [];
    const canv: Canvas[] = [];
    for (const l of f.loops.filter((y) => y.kind === kind && y.fromIdx >= 0 && y.toIdx >= 0)) {
      const a = Math.min(x(colOf(l.toIdx)), x(colOf(l.fromIdx)));
      const b = Math.max(x(colOf(l.toIdx)), x(colOf(l.fromIdx)));
      if (a === b) continue;
      let r = rows.findIndex((row) => row.every((q) => b < q.a || a > q.b));
      if (r < 0) { rows.push([]); canv.push(new Canvas(width)); r = rows.length - 1; }
      rows[r]?.push({a, b});
      const c = canv[r] as Canvas;
      const style = {color: loopColor(l)};
      c.put(a, kind === 'review' ? '┌' : '└', style);
      c.put(b, kind === 'review' ? '┐' : '┘', style);
      c.put(a + 1, (l.pending ? '┄' : '─').repeat(Math.max(0, b - a - 1)), style);
      const note = loopNote(l);
      const words = [`×${l.taken}`, note].filter(Boolean).join(' ');
      const text = words.length <= b - a - 3 ? words : `×${l.taken}`;
      c.put(a + 1 + Math.max(0, Math.floor((b - a - 1 - text.length) / 2)), ` ${text} `.slice(0, Math.max(0, b - a - 1)), {...style, bold: l.taken > 0});
    }
    return kind === 'review' ? canv.reverse().map((c) => c.line()) : canv.map((c) => c.line());
  };
  out.push(...arcs('review'));

  // the track and its branch rows
  const track = new Canvas(width);
  const branchRows: Canvas[] = [];
  const lists: Canvas[] = [];
  const markOf = (st: Station, i: number): Cell => {
    const m = STATUS_MARK[st.status];
    return {ch: m.mark, color: m.color, inverse: st.status === 'now' || i === cursor, bold: i === cursor};
  };
  for (let c = 0; c < n; c++) {
    const col = byCol[c] ?? [];
    const main = col[0];
    if (!main) continue;
    track.cells[x(c)] = markOf(main.s, main.i);
    const nxt = byCol[c + 1]?.[0];
    if (nxt) {
      const reached = REACHED.has(main.s.status) && REACHED.has(nxt.s.status);
      const ch = nxt.s.status === 'slot' ? '┄' : reached ? '━' : '─';
      track.put(x(c) + 1, ch.repeat(Math.max(0, x(c + 1) - x(c) - 1)), {color: reached ? 'green' : 'dim'});
    }
    if (col.length > MAX_BRANCHES) {
      const lc = new Canvas(width);
      lc.put(x(c), fit(`${col.length} branches: ${col.map((y) => y.s.name).join(', ')}`, width - x(c)), {color: 'grey'});
      lists.push(lc);
    } else {
      col.slice(1).forEach((b, k) => {
        const row = branchRows[k] ?? (branchRows[k] = new Canvas(width));
        const from = x(c - 1);
        const reached = REACHED.has(b.s.status);
        const style = {color: (reached ? 'green' : 'dim') as ColorName};
        row.put(from + 1, '┗', style);
        row.put(from + 2, (reached ? '━' : '─').repeat(Math.max(0, x(c) - from - 2)), style);
        row.cells[x(c)] = markOf(b.s, b.i);
        if (c + 1 < n) {
          row.put(x(c) + 1, (reached ? '━' : '─').repeat(Math.max(0, x(c + 1) - x(c) - 2)), style);
          row.put(x(c + 1) - 1, '┛', style);
        }
        // the split on the main track
        if (c > 0) track.put(from + 1, '┳', {color: track.cells[from + 1]?.color ?? 'dim'});
      });
    }
  }
  out.push(track.line(), ...branchRows.map((r) => r.line()), ...lists.map((r) => r.line()));
  out.push(...arcs('gate'));

  // labels under the stations on two staggered rows
  const labels = [new Canvas(width), new Canvas(width)];
  for (let c = 0; c < n; c++) {
    const col = byCol[c] ?? [];
    const main = col[0];
    if (!main) continue;
    const names = col.length > 1 && col.length <= MAX_BRANCHES ? col.map((y) => y.s.name).join('/') : main.s.name;
    const label = [names, main.s.status === 'next' ? '▸ next' : '', main.s.label].filter(Boolean).join(' ');
    const room = Math.min(2 * sp - 1, width - x(c));
    const row = labels[c % 2] as Canvas;
    const st = main.s;
    const color: ColorName | undefined = st.status === 'next' ? 'blue' : st.status === 'now' ? 'amber' : st.status === 'ahead' || st.status === 'slot' ? 'dim' : st.label.startsWith('?') ? 'dim' : undefined;
    row.put(x(c), fit(label, room), {color, bold: main.i === cursor});
  }
  out.push(...labels.map((l) => l.line()));
  if (f.old) out.push([seg('n/a: engine too old · no loop counts, no post-PR steps', 'amber')]);
  if (f.asOf) out.push([seg(`post-PR facts ${f.asOf}`, 'dim')]);

  out.push([]);
  out.push([seg('NOW ', 'amber', true), seg(fit(f.now, width - 4), 'amber')]);
  out.push([seg('NEXT ', 'blue', true), seg(fit(f.next, width - 5), 'blue')]);
  const waiting = waitingText(lane);
  if (waiting) out.push([seg(fit(waiting, width), 'amber')]);
  // a running gate: its counts and up to 5 failing names, as the node list showed them
  for (const s of f.stations) {
    const g = s.status === 'now' ? s.node?.gate : null;
    if (!g) continue;
    out.push([seg('GATE ', 'amber', true), seg(fit(`${s.name}: ${g.ok} ok · ${g.fail} fail${g.last ? ` · last: ${g.last}` : ''}`, width - 5), g.fail > 0 ? 'amber' : 'grey')]);
    for (const name of g.failedNames.slice(0, 5)) out.push([seg(fit(`     ✗ ${name}`, width), 'red')]);
    if (g.failedNames.length > 5) out.push([seg(`     … ${g.failedNames.length - 5} more`, 'dim')]);
  }
  if (f.why) out.push([seg('WHY ', 'grey', true), seg(fit(f.why, width - 4))]);
  out.push([seg('legend ', 'grey'), seg('━', 'green'), seg(' path taken  '), seg('─', 'dim'), seg(' ahead  '), seg('┄', 'dim'), seg(' later  '), seg('●', 'amber'), seg(' now  '), seg('○', 'blue'),
    seg(' next  '), seg('┌×n┐', 'amber'), seg(' review loop, retries recorded  '), seg('└×n┘', 'red'), seg(' gate loop  '), seg('×0', 'dim'), seg(' never taken')]);
  // the map │ time switch on the first line, at its right edge
  const first = out[0] ?? [];
  const used = first.reduce((k, s) => k + s.text.length, 0);
  const sw: Seg[] = viewSwitch('map');
  if (used + 11 <= width) out[0] = [...first, seg(' '.repeat(width - used - 10)), ...sw];
  else out.unshift([seg(' '.repeat(Math.max(0, width - 10))), ...sw]);
  return out;
}
