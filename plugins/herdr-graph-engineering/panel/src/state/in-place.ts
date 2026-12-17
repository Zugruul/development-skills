// The details of a lane opened on the epics or the standup screen: the same detail view as on the
// control screen, beside or below the list of that screen, which stays. The fields of the detail (the
// tab, its scroll, …) are shared with the control screen, so they are kept while the details are open
// and come back when they close: the control screen never changes. While they are open a key of the
// detail runs on the control screen's state of that one lane (asDetail), so it acts as it does there.
// Data module (panel/module-kinds.txt).

import {laneKey} from '../model/derive.js';
import type {Row} from '../model/row-model.js';
import {drawnState} from '../model/epics.js';
import type {EpicsRead, Lane} from '../model/types.js';
import type {DetailTab, Intent} from './intent.js';
import type {PanelState} from './update.js';

type DetailPart = Pick<PanelState, 'tab' | 'detailScroll' | 'station' | 'fileCursor' | 'graphNode' | 'zoom'>;

/** key: the lane whose details are open; back: the detail's fields of the control screen. */
export interface InPlace {
  readonly key: string;
  readonly back: DetailPart;
}

const partOf = ({tab, detailScroll, station, fileCursor, graphNode, zoom}: PanelState): DetailPart => ({tab, detailScroll, station, fileCursor, graphNode, zoom});
const TOP = {detailScroll: 0, station: 0, fileCursor: 0} as const;

/** The details of a lane open on this screen, at a tab. */
export function openInPlace(state: PanelState, lane: Lane, tab: DetailTab): PanelState {
  return {...state, ...TOP, zoom: state.inPlace ? state.zoom : false, tab, message: '', inPlace: {key: laneKey(lane), back: state.inPlace?.back ?? partOf(state)}};
}

/** Open details follow the list to another lane, at the same tab (as on the control screen). */
export function followInPlace(state: PanelState, key: string): PanelState {
  return !state.inPlace || state.inPlace.key === key ? state : {...state, ...TOP, inPlace: {...state.inPlace, key}};
}

/** The details closed, the detail's fields of the control screen back. */
export function closeInPlace(state: PanelState): PanelState {
  return state.inPlace ? {...state, ...state.inPlace.back, inPlace: null} : state;
}

/** The state as it is drawn (model/epics.ts drawnState): the control screen in place of the epics screen has its own detail. */
export function shownState(state: PanelState, read: EpicsRead | undefined): PanelState {
  const drawn = drawnState(state, read);
  return drawn === state ? state : closeInPlace(drawn);
}

/** `next` with the details as `state` has them: a click on a marker or on a number changes no details. */
export function sameInPlace(next: PanelState, state: PanelState): PanelState {
  return {...next, ...partOf(state), inPlace: state.inPlace};
}

/** The lane whose details are open on the epics or the standup screen; null when none are, or when the lane is gone. */
export function inPlaceLane(state: PanelState, lanes: ReadonlyMap<string, Lane>): Lane | null {
  return state.inPlace && state.screen !== 'control' ? lanes.get(state.inPlace.key) ?? null : null;
}

/** The control screen with the details of that lane open, and its one row. */
export function asDetail(state: PanelState, lane: Lane): {readonly state: PanelState; readonly row: Row} {
  const key = laneKey(lane);
  const row: Row = {kind: 'lane', id: `L${key}`, key, lane, folded: true};
  return {state: {...state, screen: 'control', mode: 'detail', cursorId: row.id, inPlace: null}, row};
}

/** Whether open details take an intent; else it is for the list, the card or the whole panel. wide: the map of the graph tab takes ← →. */
export function detailTakes(state: PanelState, intent: Intent, wide: boolean): boolean {
  switch (intent.type) {
    case 'fold': return intent.open !== null && (state.tab === 'observe' || (state.tab === 'graph' && state.graphView === 'map' && wide));
    case 'screen': case 'nextKind': case 'foldGroup': case 'filterStart': case 'card': case 'cardStep': case 'cardDismiss': case 'disarm':
    case 'help': case 'alerts': case 'stats': case 'look': case 'strip': case 'refresh': case 'addressAll': case 'closedButton':
    case 'epicsItem': case 'epicsFold': case 'epicsPr':
    case 'standupItem': case 'standupFold': case 'standupFoldAll': case 'standupShareItem': case 'standupCopyDay': case 'standupNote': case 'standupArchive': return false;
    default: return true;
  }
}
