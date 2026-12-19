// The open buttons of an item's files (model/file-refs.ts) in terminal cells: the lines under a NEEDS
// YOU title and under a question in the detail, and the list the O key opens.

import {placeButtons, type PlacedButton} from './approval-cells.js';
import {fit} from './derive.js';
import {fileButtons, type FileRef} from './file-refs.js';
import {fitSegs, seg, type Line} from './lines.js';
import type {Button} from './targets.js';

/** One line: an answer option's text at `left` (or none), then buttons with their columns. */
export interface FileLine {
  readonly lead?: string;
  readonly buttons: readonly PlacedButton[];
}

/** An option's text keeps at least this many columns beside its button; with less room the button goes below it. */
const LEAD_MIN = 10;

/** The buttons laid out from column `left`: each option with its button, then the rest, wrapped as [open plan] wraps. */
export function fileLines(files: readonly FileRef[] | undefined, options: readonly string[] | undefined, width: number, left: number): FileLine[] {
  if (!files?.length) return [];
  const {options: byOption, others} = fileButtons(files, options ?? []);
  const room = Math.max(1, width - left);
  const out: FileLine[] = [];
  const leads = byOption.filter((o) => o.lead);
  const widest = Math.max(0, ...leads.map((o) => o.button?.text.length ?? 0));
  const longest = Math.max(0, ...leads.map((o) => o.lead.length));
  // one column for every button, so the options read as a table
  const leadRoom = Math.min(longest, room - widest - 2);
  const beside = leadRoom >= Math.min(longest, LEAD_MIN);
  for (const o of leads) {
    if (!beside || !o.button) out.push({lead: fit(o.lead, room), buttons: []});
    if (o.button) {
      const [line = []] = placeButtons([o.button], width, beside ? left + leadRoom + 2 : left);
      out.push(beside ? {lead: fit(o.lead, leadRoom), buttons: line} : {buttons: line});
    }
  }
  const rest = [...byOption.flatMap((o) => (!o.lead && o.button ? [o.button] : [])), ...others];
  for (const buttons of placeButtons(rest, width, left)) out.push({buttons});
  return out;
}

/** The detail's lines of an item's files: its buttons, then every path in full, so none is hidden behind [open all]. */
export function fileSegs(files: readonly FileRef[] | undefined, options: readonly string[] | undefined, width: number): Line[] {
  if (!files?.length) return [];
  const left = 2;
  const out: Line[] = fileLines(files, options, width, left).map((l) => {
    const line = [seg(`${' '.repeat(left)}${l.lead ?? ''}`)];
    let x = left + (l.lead ?? '').length;
    for (const b of l.buttons) {
      line.push(seg(' '.repeat(Math.max(0, b.from - x))), {text: b.text, color: 'blue', ...(b.intent.type === 'openFiles' ? {files: b.intent.paths} : {})});
      x = b.to;
    }
    return line.filter((s) => s.text);
  });
  for (const f of files) {
    const note = f.kind === 'blocked' ? ' (it never opens; its folder does)' : '';
    out.push(...fitSegs([seg(`  ${f.label ? `${f.label}  ` : ''}${f.path}${note}`, 'grey')], width, 4));
  }
  return out;
}

/** The files popup: one line a button, with what it opens; the cursor's line is inverse. */
export function filePopupLines(buttons: readonly Button[], cursor: number, width: number): Line[] {
  return buttons.map((b, i): Line => {
    const paths = b.intent.type === 'openFiles' ? b.intent.paths : [];
    const text = fit(`${i === cursor ? '›' : ' '} ${b.text}  ${paths.length === 1 ? paths[0] ?? '' : `${paths.length} files`}`, width);
    return [i === cursor ? {text, inverse: true} : seg(text, 'blue')];
  });
}
