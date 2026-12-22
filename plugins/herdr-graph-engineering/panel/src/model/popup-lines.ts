// The scrollable part of each popup, as lines. The fixed parts (title, the
// draft, hints) stay put; these lines scroll inside the popup.

import {KEY_HELP} from '../input/keys.js';
import {ANSWER_FILE_KEYS, fileTarget, shortPath, type FileRef} from './file-refs.js';
import {fitSegs, seg, type Line} from './lines.js';
import type {Lane} from './types.js';
import {findRequest, type RequestRef} from './requests.js';

/** The text box of [set up epics]: what to type, with an example. */
export function setupLines(width: number): Line[] {
  return [
    ...fitSegs([seg('Say in your own words what you want to reach.')], width),
    ...fitSegs([seg('Example: Sell more. First a faster checkout, then a new search.', 'grey')], width),
    ...fitSegs([seg('Empty: the orchestrator proposes from the open lanes.', 'grey')], width),
  ];
}

/** The request being answered, in full (every line), with its identity on top. */
export function answerLines(lane: Lane, ref: RequestRef, width: number): Line[] {
  const r = findRequest(lane, ref);
  const text = r?.text || r?.title || '';
  const [first = '', ...rest] = text.split('\n');
  const head = ref.kind === 'question' ? `question ${ref.id}${r?.node ? ` · ${r.node}` : ''}` : ref.kind === 'live' ? `live ask · ${ref.node} (${ref.agent})` : '';
  return [
    ...(head ? [[seg(head, 'grey')]] : []),
    ...fitSegs([seg(first, 'red')], width),
    ...rest.flatMap((line) => (line.trim() ? fitSegs([seg(line, 'grey')], width) : [[]])),
    ...answerFileLines(r?.files, width),
  ];
}

/** The files of the request being answered: one line each, a click or Alt+<n> opens it as the card's buttons do; a long path keeps its end. */
function answerFileLines(files: readonly FileRef[] | undefined, width: number): Line[] {
  if (!files?.length) return [];
  const keys = Math.min(files.length, ANSWER_FILE_KEYS);
  const out: Line[] = [[], [seg(`files · a click or Alt+1${keys > 1 ? `..${keys}` : ''} opens one; the answer stays`, 'grey')]];
  files.forEach((f, i) => {
    const key = i < ANSWER_FILE_KEYS ? `[${i + 1}] ` : '    ';
    const name = f.label ? `${f.label}  ` : '';
    const note = f.kind === 'blocked' ? ' (its folder)' : '';
    const room = Math.max(4, width - key.length - name.length - note.length);
    out.push([seg(key, 'grey'), {text: `${name}${shortPath(f.path, room)}${note}`, color: 'blue', files: [fileTarget(f)]}]);
  });
  return out;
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

/** The standup note popup's lines (c on the standup screen): the note as lane.sh printed it, each line wrapped, none cut. */
export function notePopupLines(text: string, width: number): Line[] {
  return text.split('\n').flatMap((l) => (l === '' ? [[] as Line] : fitSegs([seg(l)], width, l.startsWith('  - ') ? 4 : 2)));
}
