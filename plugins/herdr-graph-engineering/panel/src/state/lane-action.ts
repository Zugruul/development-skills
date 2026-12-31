// A click on the button at the end of the selected lane row (model/lane-action.ts). Data module
// (panel/module-kinds.txt).

import {laneAction, type LaneAct} from '../model/lane-action.js';
import {ID_SEP, type Row} from '../model/row-model.js';
import type {Lane} from '../model/types.js';
import type {Effect, PanelState} from './update.js';

export type LaneRow = Extract<Row, {kind: 'lane'}>;

/** What state.noteArmed holds while the button of a lane row asks: the row and the action, so a yes never counts for the next action of a lane that moved on. */
export const laneArmKey = (row: LaneRow): string => `${row.id}${ID_SEP}${laneAction(row.lane)?.act ?? ''}`;

const effectOf = (act: LaneAct, lane: Lane): Effect =>
  act === 'toDone' ? {type: 'doneLane', lane} : act === 'toClosed' ? {type: 'closeLane', lane} : {type: act, lane};

/** The button of a lane row: [start] at once, the others after [confirm?]. */
export function laneActionPress(state: PanelState, row: LaneRow): [PanelState, Effect | null] {
  const a = laneAction(row.lane);
  if (!a) return [state, null];
  const off = {...state, noteArmed: null, message: a.off};
  if (a.off) return [off, null];
  if (state.pending.has(a.key)) return [{...off, message: 'already running'}, null];
  if (a.confirm && state.noteArmed !== laneArmKey(row)) return [{...state, noteArmed: laneArmKey(row), cursorId: row.id, message: `a click on [confirm?] ${a.confirm}; anything else cancels`}, null];
  return [off, effectOf(a.act, row.lane)];
}
