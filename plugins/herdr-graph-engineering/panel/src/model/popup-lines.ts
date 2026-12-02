// The scrollable part of each popup, as lines. The fixed parts (title, the
// draft, hints) stay put; these lines scroll inside the popup.

import {KEY_HELP} from '../input/keys.js';
import {fitSegs, seg, type Line} from './lines.js';
import type {Lane} from './types.js';

/** The question being answered, in full: question qid's own text (every line), else the lane's question line. */
export function answerLines(lane: Lane, qid: number | null, width: number): Line[] {
  const q = qid === null ? undefined : lane.questions.find((x) => x.id === qid);
  const text = q?.text || q?.title || lane.question;
  const [first = '', ...rest] = text.split('\n');
  const head = q ? `question ${q.id}${q.node ? ` · ${q.node}` : ''}` : '';
  return [
    ...(head ? [[seg(head, 'grey')]] : []),
    ...fitSegs([seg(first, 'red')], width),
    ...rest.flatMap((line) => (line.trim() ? fitSegs([seg(line, 'grey')], width) : [[]])),
  ];
}

export function helpLines(width: number): Line[] {
  return KEY_HELP.flatMap(([k, v]) => fitSegs([seg(k.padEnd(15), 'blue'), seg(v)], width, 15));
}

/** Every alert and the last message, in full (the footer cuts them to one line each). */
export function alertsPopupLines(alerts: readonly string[], message: string, width: number): Line[] {
  const out: Line[] = [];
  if (!alerts.length) out.push([seg('No problems.', 'grey')]);
  for (const a of alerts) out.push(...fitSegs([seg('! ', 'red', true), seg(a, 'red')], width, 2));
  if (message) out.push([], [seg('last message', 'grey')], ...fitSegs([seg(message)], width));
  return out;
}
