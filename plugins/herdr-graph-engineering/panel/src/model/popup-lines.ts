// The scrollable part of each popup, as lines. The fixed parts (title, the
// draft, hints) stay put; these lines scroll inside the popup.

import {KEY_HELP} from '../input/keys.js';
import {fitSegs, seg, type Line} from './lines.js';
import type {Lane} from './types.js';

export function answerLines(lane: Lane, width: number): Line[] {
  return fitSegs([seg(lane.question, 'red')], width);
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
