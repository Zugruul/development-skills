// The keys and the clicks of a server of the SERVERS section: Enter or Tab opens its detail; in the detail
// the arrows step its links and its items, Space ticks, o opens, y copies; x deletes the server in two steps.
// In the list, o opens the first link; Space and y keep their present use. Data module (panel/module-kinds.txt).

import type {Row} from '../model/row-model.js';
import {keepStop} from '../model/scroll.js';
import {gateLink, itemMark, serverName, serverStops, webUrl} from '../model/servers.js';
import type {Intent} from './intent.js';
import {scrolled, type Context, type Effect, type PanelState} from './update.js';

export type ServerRow = Extract<Row, {kind: 'server'}>;
type Next = [PanelState, Effect | null];

const KEYS = 'a server: Space ticks an item · o opens a link · y copies it · x deletes the server';
/** The keys of a lane's detail: they do nothing in the detail of a server. */
const OF_A_LANE: ReadonlySet<Intent['type']> = new Set(['tabTo', 'reportFile', 'heading', 'outline', 'timeView', 'graphView', 'mapLayout', 'boxes', 'nodeStep', 'nodeSelect', 'nodeFile', 'why', 'rounds',
  'answer', 'goTo', 'start', 'itemFiles', 'stopMonitor', 'dataPane', 'foldGroup', 'zoom'] as const);

/** x or [delete]: the first press asks, the second deletes (as a note). */
export function serverDelete(state: PanelState, row: ServerRow): Next {
  if (state.noteArmed !== row.id) return [{...state, noteArmed: row.id, cursorId: row.id, message: `delete server "${serverName(row.server)}"? x or a click on [confirm deletion?] deletes it; anything else cancels`}, null];
  return [{...state, noteArmed: null, message: ''}, {type: 'serverDelete', server: row.server}];
}

/** The place of the cursor in the detail: the list can be shorter now. */
export const serverCursor = (state: PanelState, row: ServerRow): number => Math.max(0, Math.min(state.serverAt, serverStops(row.server).length - 1));

/** The cursor on a stop, the detail scrolled so that it shows. */
function stopAt(state: PanelState, row: ServerRow, at: number, ctx: Context): PanelState {
  const n = serverStops(row.server).length;
  const to = Math.max(0, Math.min(at, n - 1));
  const drawn = ctx.serverLines;
  return {...state, serverAt: to, message: '', detailScroll: n && drawn ? keepStop(state.detailScroll, to, drawn.first, drawn.last, ctx.detail.total, ctx.detail.rows) : state.detailScroll};
}

function tick(state: PanelState, row: ServerRow, at: number): Next {
  const stop = serverStops(row.server)[at];
  if (stop?.kind !== 'item') return [{...state, message: row.server.items.length ? 'Space ticks an item: select an item under TO TEST' : 'nothing to test yet'}, null];
  const {item} = stop;
  const mark = itemMark(row.server, item);
  if (mark === 'cannot') return [{...state, message: `it cannot be tested here: ${item.cannot || 'no reason given'}`}, null];
  return [{...state, message: ''}, {type: 'serverTick', server: row.server, item: item.id, text: item.text, on: mark !== 'done'}];
}

/** The link at the cursor; on an item, the link that gives the state. */
function linkAct(state: PanelState, row: ServerRow, at: number, act: 'open' | 'copy'): Next {
  const stop = serverStops(row.server)[at];
  const link = stop?.kind === 'link' ? stop.link : gateLink(row.server);
  if (!link || webUrl(link.url) === null) return [{...state, message: 'no link here'}, null];
  return [{...state, message: ''}, act === 'open' ? {type: 'openUrl', url: link.url, web: true} : {type: 'copyText', text: link.url, what: link.label}];
}

/** An intent while the cursor of the control screen is on a server; null: the intent keeps its present use. */
export function serverUpdate(state: PanelState, intent: Intent, row: ServerRow, ctx: Context): Next | null {
  if (intent.type === 'server') {
    const at = Math.max(0, Math.min(intent.at, serverStops(row.server).length - 1));
    if (intent.act === 'delete') return serverDelete(state, row);
    const on = {...state, mode: 'detail' as const, serverAt: at, message: ''};
    if (intent.act === 'select') return [on, null];
    return intent.act === 'tick' ? tick(on, row, at) : linkAct(on, row, at, intent.act);
  }
  if (intent.type === 'close') return serverDelete(state, row);
  if (state.mode !== 'detail') {
    if (intent.type === 'openPr') return linkAct(state, row, 0, 'open');
    return intent.type === 'activate' || intent.type === 'tab' ? [{...state, mode: 'detail', message: ''}, null] : null;
  }
  const at = serverCursor(state, row);
  switch (intent.type) {
    case 'move': return [stopAt(state, row, at + intent.delta, ctx), null];
    case 'edge': return [stopAt(state, row, intent.to === 'first' ? 0 : Number.MAX_SAFE_INTEGER, ctx), null];
    case 'page': case 'wheel': return [{...state, detailScroll: scrolled(state.detailScroll, intent, ctx.detail) ?? state.detailScroll}, null];
    // Space toggles; ← → do nothing here
    case 'fold': return intent.open === null ? tick(state, row, at) : [state, null];
    case 'activate': return serverStops(row.server)[at]?.kind === 'link' ? linkAct(state, row, at, 'open') : tick(state, row, at);
    case 'openPr': return linkAct(state, row, at, 'open');
    case 'submit': return linkAct(state, row, at, 'copy');
    case 'back': case 'tab': return [{...state, mode: 'list', zoom: false, message: ''}, null];
    default: return OF_A_LANE.has(intent.type) ? [{...state, message: KEYS}, null] : null;
  }
}
