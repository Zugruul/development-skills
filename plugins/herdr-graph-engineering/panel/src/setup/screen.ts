// The lines of the guided set-up for a size: the index of all steps, the active step beside it (or below it in a
// narrow pane), and the keys at the bottom. When the pane is low, the index gets shorter first, then the
// instructions scroll with the choice. The field and the keys always stay.

import {chars, fits, type Item, type Setup, type State} from './setup.js';
import {cut, pad, width, wrap} from './text.js';

export type Color = 'cyan' | 'green' | 'red' | 'yellow';
export interface Seg { readonly t: string; readonly color?: Color; readonly bold?: boolean; readonly dim?: boolean; readonly inverse?: boolean }
export type Line = readonly Seg[];
export const textOf = (l: Line): string => l.map((s) => s.t).join('');

export const WIDE = 84;
const INDEX_COLS = 36;
export const SIGNS: Record<State, {sign: string; word: string; color?: Color}> = {
  open: {sign: ' ', word: 'open'},
  saved: {sign: '•', word: 'saved', color: 'yellow'},
  done: {sign: '✓', word: 'done', color: 'green'},
  correct: {sign: '!', word: 'correct it', color: 'red'},
};
const KEYS = ['↑ ↓ choose', 'Enter do it', '← → other step (go back, redo)', 'paste at any time', 'Ctrl+U empty the field', 'Ctrl+C stop, all is saved'];
const BLANK: Line = [];

/** One line of the step. at: the choice it belongs to. gap: an empty line that a low pane leaves out. */
interface Row { readonly line: Line; readonly at?: string; readonly gap?: true; readonly field?: true; readonly status?: true }

const clip = (l: Line, cols: number): Line => {
  if (width(textOf(l)) <= cols) return l;
  let left = cols;
  const out: Seg[] = [];
  for (const s of l) {
    if (left <= 0) break;
    const t = cut(s.t, left);
    out.push({...s, t});
    left -= width(t);
  }
  return out;
};
const paragraph = (text: string, cols: number, style: Omit<Seg, 't'> = {}): Row[] => wrap(text, cols).map((t) => ({line: [{t, ...style}]}));

function button(it: Item, focus: string, cols: number, indent = 0): Row {
  const on = it.id === focus;
  const color = it.tone === 'good' ? 'green' : it.tone === 'bad' ? 'red' : 'cyan';
  return {at: it.id, line: [{t: ' '.repeat(indent)}, {t: cut(` ${on ? '▶' : ' '} ${it.label} `, cols - indent), ...(on ? {color, bold: true, inverse: true} : {})}]};
}

function indexRow(s: Setup, i: number, cols: number): Line {
  const last = i === s.def.steps.length;
  const state = last ? null : SIGNS[s.stateOf(i)];
  const word = state?.word ?? '';
  const on = i === s.at;
  const name = cut(last ? 'Finish' : `${i + 1} ${s.def.steps[i]?.name ?? ''}`, Math.max(3, cols - 5 - word.length));
  return [
    {t: on ? '▶ ' : '  ', color: 'cyan', bold: true},
    {t: `${state?.sign ?? ' '} `, bold: true, ...(state?.color ? {color: state.color} : {})},
    {t: pad(name, cols - 5 - word.length), bold: on},
    {t: ` ${word}`, ...(state?.color ? {color: state.color} : {dim: true})},
  ];
}

/** The index in at most `room` lines: one step a line, then two beside each other, then all in running text. */
function narrowIndex(s: Setup, cols: number, room: number): Line[] {
  const all = s.def.steps.length + 1;
  if (all <= room) return Array.from({length: all}, (_, i) => indexRow(s, i, Math.min(cols, 44)));
  const half = Math.ceil(all / 2);
  if (half <= room && cols >= 50) {
    const w = Math.floor((cols - 2) / 2);
    return Array.from({length: half}, (_, i) => [...indexRow(s, i, w), {t: '  '}, ...(i + half < all ? indexRow(s, i + half, w) : [])]);
  }
  const out: Seg[][] = [[]];
  let used = 0;
  for (let i = 0; i < all - 1; i++) {
    const g = SIGNS[s.stateOf(i)];
    const t = `${i === s.at ? '▶' : ''}${g.sign.trim()}${i + 1} ${g.word}`;
    if (used && used + 3 + width(t) > cols) { out.push([]); used = 0; }
    if (used) out.at(-1)?.push({t: ' · ', dim: true});
    out.at(-1)?.push({t, bold: i === s.at, ...(g.color ? {color: g.color} : {})});
    used += (used ? 3 : 0) + width(t);
  }
  return out;
}

function fieldRows(s: Setup, focus: string, cols: number): Row[] {
  const f = s.step?.field;
  if (!f) return [];
  const on = focus === 'field';
  const v = s.value;
  const n = [...v].length;
  const size = s.savedSize(s.at);
  const head = `${on ? '▶ ' : '  '}${f.label}: `;
  const shown = v ? (f.secret || !fits(f, v) ? '•'.repeat(Math.min(n, 32)) : v.replace(/\n/g, ' ')) : size ? '(saved; a new paste replaces it)' : '(paste it here)';
  const say: Seg = v
    ? s.refused ? {t: `Not accepted: ${chars(n)}. A new paste replaces it.`, color: 'red'} : {t: `✓ ${chars(n)} pasted. Not saved yet: press Enter.`, color: 'green'}
    : {t: size ? `Saved: ${chars(size)}. Enter keeps the value.` : 'Nothing pasted yet.', dim: true};
  return [
    {field: true, at: 'field', line: [{t: head, bold: on, ...(on ? {color: 'cyan' as const} : {})}, {t: cut(shown, Math.max(1, cols - width(head) - 1))}, ...(on ? [{t: ' ', inverse: true}] : [])]},
    {field: true, line: [{t: '    '}, {...say, t: cut(say.t, cols - 4)}]},
  ];
}

function statusRows(s: Setup, cols: number): Row[] {
  const p = s.point(s.at);
  const rows = s.note.text ? paragraph(s.note.text, cols, s.note.tone === 'good' ? {color: 'green'} : s.note.tone === 'bad' ? {color: 'red'} : {})
    : s.busy === s.at && s.step ? paragraph(`${s.step.check?.busy ?? ''} …`, cols, {color: 'yellow'})
      : p ? paragraph(`${p.ok ? '✓' : '!'} ${p.say}`, cols, {color: p.ok ? 'green' : 'red'}) : [];
  return rows.map((r) => ({...r, status: true as const}));
}

const GAP: Row = {line: BLANK, gap: true};
/** The active step (or the last pages) as rows, all of them. */
function stepRows(s: Setup, cols: number): Row[] {
  const focus = s.focused()?.id ?? '';
  const items = s.items();
  const status = statusRows(s, cols);
  const st = s.step;
  if (s.page === 'end') {
    const env = s.envDone;
    return [
      {line: [{t: 'The set-up is done.', bold: true, color: 'green'}]}, GAP,
      ...paragraph('The values are in this file. Only you can read it:', cols), ...paragraph(`  ${s.valuesFile}`, cols, {bold: true}),
      ...(env?.answer === 'yes' ? [GAP, ...paragraph('They are also at the end of this file, so that you can open it and see them:', cols), ...paragraph(`  ${env.path}`, cols, {bold: true}), ...(env.say ? paragraph(env.say, cols, {color: 'yellow'}) : [])] : []), ...status,
      GAP, ...paragraph('The chat goes on from here. It gets the state of each step, and no value.', cols), GAP,
      ...items.map((it) => button(it, focus, cols)),
    ];
  }
  if (s.page === 'env') {
    const names = s.envNames();
    return [
      {line: [{t: 'One question before the end', bold: true, color: 'cyan'}]},
      ...(s.envFault ? paragraph(`! ${s.envFault}`, cols, {color: 'red'}) : paragraph('The values go at the end of the file. This screen does not read the file and changes nothing that is in it. A name that is there already is then there two times, and most programs take the last one.', cols, {dim: true})), GAP,
      ...paragraph(`The names: ${names.join(', ')}`, cols), GAP,
      // the question and the path directly above the choices: a low pane leaves out the first lines, never these
      ...paragraph(`Do you also want the ${names.length === 1 ? 'value' : `${names.length} values`} in this file of the project?`, cols), ...paragraph(`  ${s.def.env_file ?? ''}`, cols, {bold: true}), GAP,
      ...items.map((it) => button(it, focus, cols)),
    ];
  }
  if (!st) {
    const open = s.open().length > 0;
    return [
      {line: [{t: 'Finish', bold: true, color: 'cyan'}]}, GAP,
      ...paragraph(open ? 'These steps are still open:' : 'All steps are done.', cols), ...status,
      ...items.map((it) => button(it, focus, cols)),
    ];
  }
  const by = new Map(items.map((it) => [it.id, it]));
  const rows: Row[] = [{line: [{t: cut(`Step ${s.at + 1} of ${s.def.steps.length}: ${st.name}`, cols), bold: true, color: 'cyan'}]}];
  if (st.why) rows.push(...paragraph(st.why, cols, {dim: true}));
  s.instructions().forEach((l, i) => {
    const n = `${i + 1}.`.padEnd(3);
    wrap(l.text, cols - n.length).forEach((t, k) => rows.push({line: [{t: k ? ' '.repeat(n.length) : n, bold: true}, {t}]}));
    for (const a of l.actions) {
      const it = by.get(a.id);
      if (it) rows.push(button(it, focus, cols, 3)); else rows.push(...wrap(a.wait, cols - 6).map((t) => ({line: [{t: `      ${t}`, dim: true}]})));
    }
  });
  if (st.command) rows.push(...paragraph(`It opens a command here${st.command.on ? `, for the computer ${st.command.on}` : ''}. You read it, and only you start it.`, cols), ...paragraph(`${st.command.does}.`.replace(/\.\.$/, '.'), cols));
  const field = fieldRows(s, focus, cols);
  if (field.length) rows.push(GAP, ...field);
  if (status.length) rows.push(GAP, ...status);
  rows.push(GAP, ...items.filter((it) => it.id !== 'field' && !/^a\d/.test(it.id)).map((it) => button(it, focus, cols)));
  return rows;
}

/** At most `room` of the rows: the first one (the name) and the field stay, the others follow the choice. */
function fit(rows: Row[], focus: string, room: number, fresh: boolean): Line[] {
  if (rows.length <= room) return rows.map((r) => r.line);
  const tight = rows.filter((r) => !r.gap);
  if (tight.length <= room) return tight.map((r) => r.line);
  const [head, ...rest] = tight;
  const field = rest.filter((r) => r.field);
  const flow = rest.filter((r) => !r.field);
  const cut2 = rest.findIndex((r) => r.field);
  const split = cut2 < 0 ? flow.length : cut2;
  const h = room - 1 - field.length;
  if (h < 2 || !head) return (field.length ? [...field, ...(head ? [head] : [])] : tight).slice(0, Math.max(0, room)).map((r) => r.line);
  // on the field: the sentence about it, or the last instruction once a value is there. A step that was just
  // opened starts at its first line
  const status = flow.reduce((k, r, i) => (r.status ? i : k), -1);
  const on = flow.findIndex((r) => r.at === focus);
  const anchor = on >= 0 ? on : status >= 0 ? status : fresh ? 0 : Math.max(0, split - 1);
  // the text of a button stands above it, the sentence of a check above its buttons
  const from = Math.min(Math.max(0, anchor - h + 1 + (anchor >= split || flow[anchor + 1]?.at ? Math.min(1, flow.length - 1 - anchor) : 0)), Math.max(0, flow.length - h));
  const seen: (Row & {n: number})[] = flow.slice(from, from + h).map((r, i) => ({...r, n: from + i}));
  const above = from;
  const below = flow.length - from - seen.length;
  const more = (n: number, arrow: string): Row => ({line: [{t: `   ${arrow} ${n} more ${n === 1 ? 'line' : 'lines'}`, dim: true}]});
  const first = seen[0];
  const last = seen.at(-1);
  const lines: (Row & {n: number})[] = [...seen];
  if (above && first && first.n !== anchor) lines[0] = {...more(above + 1, '↑'), n: first.n};
  if (below && last && last.n !== anchor && seen.length > 1) lines[lines.length - 1] = {...more(below + 1, '↓'), n: last.n};
  return [head, ...lines.filter((r) => r.n < split), ...field, ...lines.filter((r) => r.n >= split)].map((r) => r.line);
}

export function screen(s: Setup, columns: number, rows: number): Line[] {
  const cols = Math.max(1, columns - 2);
  const wide = columns >= WIDE;
  const keys: Line[] = [];
  let now = '';
  for (const k of KEYS) {
    if (now && width(now) + 3 + width(k) > cols) { keys.push([{t: now, dim: true}]); now = k; } else now = now ? `${now}   ${k}` : k;
  }
  keys.push([{t: now, dim: true}]);
  const title: Line = [{t: s.def.title, bold: true}, ...(s.def.note ? [{t: ` · ${s.def.note}`, dim: true}] : [])];
  const done = s.def.steps.length - s.open().length;
  const count: Line = [{t: `${done} of ${s.def.steps.length} steps are done`, bold: true}];
  const legend: Line = [{t: '• saved: not checked yet', dim: true}];
  const focus = s.focused()?.id ?? '';
  const fresh = !s.value && !s.savedSize(s.at);
  const margin = (l: Line): Line => (l.length ? [{t: ' '}, ...clip(l, cols)] : l);

  if (wide) {
    const room = rows - keys.length - 1;
    const roomy = room >= s.def.steps.length + 6;
    const left: Line[] = [count, ...Array.from({length: s.def.steps.length + 1}, (_, i) => indexRow(s, i, INDEX_COLS)), ...(roomy ? [legend] : [])];
    const top = roomy ? [title, BLANK] : [title];
    const h = Math.max(1, room - top.length - (roomy ? 1 : 0));
    const right = fit(stepRows(s, cols - INDEX_COLS - 3), focus, h, fresh);
    const index = left.length <= h ? left : narrowIndex(s, INDEX_COLS, h);
    const body = Array.from({length: Math.max(index.length, right.length)}, (_, i): Line => {
      const l = index[i] ?? [];
      return [...clip(l, INDEX_COLS), {t: ' '.repeat(Math.max(0, INDEX_COLS + 3 - width(textOf(clip(l, INDEX_COLS)))))}, ...(right[i] ?? [])];
    });
    return [...top, ...body, ...(roomy ? [BLANK] : []), ...keys].map(margin).slice(0, Math.max(1, rows - 1));
  }

  const step = stepRows(s, cols);
  const room = rows - 1 - keys.length - 1;
  const free = room - step.length;
  // the index has one line a step when the active step still fits, else at most a third of the pane
  const index = narrowIndex(s, cols, free >= s.def.steps.length + 1 ? s.def.steps.length + 1 : Math.max(2, Math.floor(room / 3)));
  const roomy = room >= index.length + step.length + 4;
  const h = Math.max(1, room - index.length - (roomy ? 4 : 0));
  const body = fit(step, focus, h, fresh);
  return [title, ...(roomy ? [BLANK, count] : []), ...index, ...(roomy ? [BLANK] : []), ...body, ...(roomy ? [BLANK] : []), ...keys].map(margin).slice(0, Math.max(1, rows - 1));
}
