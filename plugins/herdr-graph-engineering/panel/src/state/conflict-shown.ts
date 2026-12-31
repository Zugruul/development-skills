// Whether a conflict mark (the red * after the number of a pull request, model/pr-mark.ts) is on the
// screen now: only then the footer shows its legend. It asks the same line builders the views draw from,
// for the lines in their windows, and does no work while no pull request conflicts.

import {detailLines} from '../model/detail-lines.js';
import {laneSignature} from '../model/derive.js';
import {detailBodyRows} from '../model/layout.js';
import {hasMark, type Markable} from '../model/pr-mark.js';
import {laneHeadLine} from '../model/rows.js';
import {windowFor} from '../model/scroll.js';
import {standupShareable} from '../model/standup-summary.js';
import {standupScreen} from '../model/standup-summary-cells.js';
import {actionBarLine, actionButtons, laneHeadButton} from '../model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../model/types.js';
import type {FullContext} from './context.js';
import {laneArmKey} from './lane-action.js';
import {chosenNode, cursorIndex, listScroll, type PanelState} from './update.js';

const laneConflicts = (l: Lane): boolean => l.prs.some((p) => p.conflict) || l.flow?.post.pr?.conflict === true;

/** The lines that a window of `rows` rows shows from line `scroll` (ui/LinesView.tsx). */
function shown<T>(lines: readonly T[], scroll: number, rows: number): readonly T[] {
  const win = windowFor(lines.length, rows);
  const first = Math.max(0, Math.min(scroll, win.max));
  return lines.slice(first, first + win.rows);
}

/** The lane rows and pull request rows in the window of the list. */
function listHasMark(state: PanelState, ctx: FullContext): boolean {
  const {listRows, listWidth} = ctx.layout;
  const top = listScroll(state, ctx);
  const selected = ctx.rows[cursorIndex(state, ctx.rows)]?.id;
  return ctx.rows.slice(top, top + listRows).some((r) => {
    if (r.kind === 'pr') return r.conflict === true;
    if (r.kind !== 'lane' || r.lane.monitor || r.lane.ingest || !laneConflicts(r.lane)) return false;
    const changed = state.seen ? state.seen.get(r.key) !== laneSignature(r.lane) : false;
    const start = laneHeadButton(r.lane, listWidth, {selected: r.id === selected, armed: state.noteArmed === laneArmKey(r)}, state.pending, state.outcomes)?.text;
    return hasMark([laneHeadLine(r.lane, {folded: r.folded, width: listWidth, changed, start})]);
  });
}

/** The details, or their preview beside the list: the lines in their window, and the action bar. */
function detailHasMark(ctx: FullContext, snap: ViewSnapshot): boolean {
  const d = ctx.layout.detail;
  const lane = ctx.detailLane;
  if (!d || !lane || ctx.server || !laneConflicts(lane)) return false;
  const s = ctx.detailState;
  if (hasMark([actionBarLine(actionButtons(lane, d.left === 0, s.pending, s.outcomes, d.width), d.width)])) return true;
  // no other tab names a pull request
  if (s.tab !== 'graph' && s.tab !== 'info') return false;
  const open = s.mode === 'detail';
  const rows = detailBodyRows(d.height);
  const lines = detailLines(lane, s.tab, snap.now, d.width, s.fileCursor, {graphView: s.graphView, mapLayout: s.mapLayout, peers: snap.lanes, pending: s.pending, outcomes: s.outcomes, height: rows,
    station: open ? s.station : -1, graphNode: chosenNode(s, lane), board: s.board, ...(ctx.real ? {real: ctx.real} : {}), files: ctx.nodeFiles ?? []});
  return hasMark(shown(lines, open ? s.detailScroll : 0, rows));
}

/** The list of the screen: the lanes of control, the table of the epics, the changes of the standup. */
function screenHasMark(state: PanelState, ctx: FullContext, snap: ViewSnapshot): boolean {
  const {layout} = ctx;
  if (ctx.placed && layout.listRows <= 0) return false;
  const height = ctx.placed ? layout.listRows : ctx.listHeight;
  if (state.screen === 'epics') return hasMark(shown<readonly Markable[]>(ctx.epicsDrawn ?? [], ctx.epics?.top ?? state.epicsScroll, height));
  if (state.screen !== 'standup') return listHasMark(state, ctx);
  if (!snap.standup?.still_going.some((i) => i.pr?.conflict)) return false;
  const width = ctx.placed ? layout.listWidth : (ctx.columns ?? 80) - 2;
  const {lines} = standupScreen(snap.standup, width, state.standupCursor, state.standupCollapsed, snap.standupError ?? '', standupShareable(snap.standup, ctx.lanes));
  return hasMark(shown(lines, ctx.standup?.top ?? state.standupScroll, height - 1));
}

/** A * is on the screen: on the card, on the list of the screen, in the details or in the open popup. */
export function conflictShown(state: PanelState, ctx: FullContext, snap: ViewSnapshot): boolean {
  if (!snap.lanes.some(laneConflicts) && !snap.standup?.still_going.some((i) => i.pr?.conflict)) return false;
  const popup = state.popup && 'lines' in ctx.popup && 'scroll' in state.popup ? hasMark(shown(ctx.popup.lines ?? [], state.popup.scroll, ctx.popup.rows)) : false;
  return popup || hasMark(ctx.card.lines) || screenHasMark(state, ctx, snap) || detailHasMark(ctx, snap);
}
