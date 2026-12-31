// Whether a button of the panel does something now, and why not; and the one style of every button.
// The views draw with it and state/update.ts says the same reason on a press, so no button is grey and
// works, and none is bright and does nothing. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {answerable, PANE_ONLY, openRequests, type RequestRef} from './requests.js';
import {closableIngest} from './ingest.js';
import {closableMonitor} from './monitor.js';
import type {Lane} from './types.js';

/** The agent f focuses, as the bash panel picks it: the blocked one, else a running one, else any live one. */
export function focusTarget(lane: Lane): string | undefined {
  const live = lane.nodes.filter((n) => n.agent && n.live);
  return (live.find((n) => n.live === 'blocked') ?? live.find((n) => n.status === 'running') ?? live[0])?.agent;
}

/** Why f finds no agent: it names the one Herdr does not show by its name (the blocked or running node's, else the last). */
function focusWhy(lane: Lane): string {
  const named = lane.nodes.filter((n) => n.agent);
  const agent = (named.find((n) => n.status === 'blocked') ?? named.find((n) => n.status === 'running') ?? named[named.length - 1])?.agent;
  if (!agent) return `no live agent in ${lane.lane} to focus`;
  return `no agent named ${agent} is live in Herdr; if it still runs, it lost its name: herdr agent list shows its pane id, then run herdr agent rename <pane id> ${agent}`;
}

/** A button and what decides whether it does something. A lane of null: an item of an orchestrator, which always has one. */
export type ButtonQuery =
  | {readonly act: 'focus' | 'close' | 'toDone'; readonly lane: Lane | null}
  /** ref: the request the button is of; missing: any of the lane. */
  | {readonly act: 'answer'; readonly lane: Lane | null; readonly ref?: RequestRef}
  | {readonly act: 'start'; readonly lane: Lane | null; readonly handed?: boolean}
  | {readonly act: 'step'; readonly count: number}
  | {readonly act: 'send'; readonly draft: string}
  | {readonly act: 'address'; readonly count: number}
  /** [set up epics]: its request runs, it was sent, and how many live orchestrators can take it. */
  | {readonly act: 'setup'; readonly running: boolean; readonly sent: boolean; readonly targets: number};

/** The reason when no orchestrator can take a message of the panel that is of no lane. */
export const NO_ORCHESTRATOR = 'no live orchestrator; start one, or ask in its chat';

const noOwner = (lane: Lane, how: string): string => (lane.owner ? '' : `no orchestrator owns ${lane.lane}; ${how} in its chat`);

/** Why the button does nothing now, in the words the footer says on a press; '' when it works. */
export function buttonOff(q: ButtonQuery): string {
  switch (q.act) {
    case 'step': return q.count > 1 ? '' : 'this is the only item on the card';
    case 'send': return q.draft.trim() ? '' : 'type an answer first';
    case 'address': return q.count ? '' : 'no NEEDS YOU item for an orchestrator to address';
    case 'setup':
      if (q.running) return 'the request is on its way';
      if (q.sent) return 'request sent: the orchestrator proposes epics and asks you in its chat';
      return q.targets ? '' : NO_ORCHESTRATOR;
    case 'start':
      if (!q.lane) return '';
      return q.handed ? `${q.lane.owner} has it already: nothing sent again` : noOwner(q.lane, 'start it');
    case 'focus':
      if (!q.lane) return 'no lane agent for this one';
      return focusTarget(q.lane) ? '' : focusWhy(q.lane);
    case 'answer': {
      if (!q.lane) return 'nothing to answer here';
      if (q.ref?.kind === 'block') return PANE_ONLY;
      const kinds = q.ref ? [q.ref.kind] : answerable(q.lane).map((r) => r.ref.kind);
      if (!kinds.length && openRequests(q.lane).length) return PANE_ONLY;
      if (!kinds.length) return `${q.lane.lane} asks nothing`;
      // a decision of the ui-design hub is answered on its page, not through the orchestrator
      return kinds.includes('ui') ? '' : noOwner(q.lane, 'answer');
    }
    case 'toDone': return q.lane ? noOwner(q.lane, 'mark it done') : 'that item is gone';
    case 'close': {
      const l = q.lane;
      if (!l) return 'that item is gone';
      if (l.section === 'closed' || closableMonitor(l) || closableIngest(l)) return '';
      return l.finished ? noOwner(l, 'close it') : `${l.lane} is still finishing; close it later`;
    }
  }
}

/** The look of a button: filled green (start) or red (confirm), else on, off, or the mark of its last press (ok, bad). */
export type ButtonTone = 'start' | 'confirm' | 'on' | 'off' | 'ok' | 'bad';

/** The tone of a button as labelled: off for one that does nothing now, also while its press still runs ("[focus …]"). */
export function buttonTone(text: string, off = false, fill = false): ButtonTone {
  if (text.startsWith('[confirm')) return 'confirm';
  if (off || text.endsWith(' …]')) return 'off';
  if (fill) return 'start';
  return /✗\]?$/.test(text) ? 'bad' : /✓\]?$/.test(text) ? 'ok' : 'on';
}
