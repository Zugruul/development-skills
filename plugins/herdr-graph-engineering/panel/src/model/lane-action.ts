// The button at the end of the selected lane row, by the lane's section: [move to DONE] (MERGED), [start]
// (QUEUED), [move to CLOSED] (DONE), [dispose of worktree] (CLOSED). Which one, its label, its effect's key
// and why it does nothing now. model/targets-cells.ts laneHeadButton places it; state/lane-action.ts runs it.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {buttonOff} from './button-state.js';
import {laneKey} from './derive.js';
import type {Lane} from './types.js';

export type LaneAct = 'toDone' | 'startLane' | 'toClosed' | 'disposeWorktree';

export interface LaneAction {
  readonly act: LaneAct;
  readonly label: string;
  /** The key of its effect (state/update.ts effectTarget): the button shows … ✓ ✗. */
  readonly key: string;
  /** What a click on [confirm?] does; '': the first click acts. */
  readonly confirm: string;
  /** Why it does nothing now; '' when it works. */
  readonly off: string;
}

/** The action of a lane's row; null in a section that has none. */
export function laneAction(lane: Lane): LaneAction | null {
  const key = laneKey(lane);
  switch (lane.section) {
    case 'merged': return {act: 'toDone', label: 'move to DONE', key: `done:${key}`, confirm: `moves ${lane.lane} to DONE`, off: buttonOff({act: 'toDone', lane})};
    case 'queued': return {act: 'startLane', label: 'start', key: `start:lane:${key}`, confirm: '', off: ''};
    case 'done': return {act: 'toClosed', label: 'move to CLOSED', key: `close:${key}`, confirm: `moves ${lane.lane} to CLOSED`, off: buttonOff({act: 'close', lane})};
    case 'closed': return {act: 'disposeWorktree', label: 'dispose of worktree', key: `dispose:${key}`, confirm: `removes the worktree of ${lane.lane}, only when no work in it would be lost`, off: ''};
    default: return null;
  }
}
