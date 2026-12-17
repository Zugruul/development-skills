// The message of [set up epics] on the epics screen with no epic and no initiative: the user's words
// and what the orchestrator does with them ("Epics setup request" in the epic skill). Pure.
// Data module (panel/module-kinds.txt).

import {clean} from './start-message.js';

/** words: what the user typed; empty: the orchestrator proposes on its own. open: the count of the open lanes. */
export function epicsSetupMessage(words: string, at: string, open: number): string {
  const text = clean(words).replace(/^>>>$/gm, '> > >').trim();
  return [
    'Epics setup request v1',
    `at: ${at}`,
    `open lanes in the panel: ${open}`,
    'The user pressed [set up epics] in the graph panel: there is no epic and no initiative yet.',
    ...(text ? ["the user's words:", '<<<', text, '>>>'] : ["the user's words: none, so propose from the open lanes"]),
    'Propose initiatives and epics, with a "done when" sentence for each epic, and put the open lanes in them.',
    'Ask the user once before you make anything.',
    'Follow "Epics setup request" in the epic skill.',
  ].join('\n');
}
