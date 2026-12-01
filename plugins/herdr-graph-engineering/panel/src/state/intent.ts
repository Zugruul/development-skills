// What the user asked for, independent of the key or click that asked.
// Keys (input/keys.ts) and the mouse (input/mouse.ts) both produce intents;
// state/update.ts turns an intent into the next state.

export type DetailTab = 'graph' | 'goals' | 'activity' | 'info';
export const DETAIL_TABS: readonly DetailTab[] = ['graph', 'goals', 'activity', 'info'];

export type Intent =
  | {readonly type: 'move'; readonly delta: number}
  | {readonly type: 'page'; readonly direction: 1 | -1}
  | {readonly type: 'edge'; readonly to: 'first' | 'last'}
  | {readonly type: 'nextNeeds'}
  | {readonly type: 'activate'}
  | {readonly type: 'back'}
  | {readonly type: 'fold'; readonly open: boolean | null}
  | {readonly type: 'tab'; readonly delta: number}
  | {readonly type: 'answer'}
  | {readonly type: 'goTo'}
  | {readonly type: 'openPr'}
  | {readonly type: 'refresh'}
  | {readonly type: 'close'}
  | {readonly type: 'help'}
  | {readonly type: 'alerts'}
  | {readonly type: 'filterStart'}
  | {readonly type: 'text'; readonly text: string}
  | {readonly type: 'erase'}
  | {readonly type: 'submit'}
  | {readonly type: 'wheel'; readonly lines: number}
  | {readonly type: 'click'; readonly line: number; readonly col: number}
  | {readonly type: 'hover'; readonly line: number; readonly col: number};
