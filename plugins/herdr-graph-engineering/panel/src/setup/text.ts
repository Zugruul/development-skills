// Texts of the guided set-up: cleaned (no control, direction or zero-width character), measured and cut into
// lines. Unlike model/clean.ts it keeps wide characters: the names of the buttons are in the user's language.

import {isWide} from '../model/clean.js';

/* eslint-disable no-control-regex */
const SEQUENCES = /\u001b(?:\[[0-9;?<=>]*[ -/]*[@-~]|\][^\u0007\u001b]*(?:\u0007|\u001b\\)?|.)?/g;
const HIDDEN = /[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u00ad\u061c\u180e\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff\ufff9-\ufffb]|[\u{e0000}-\u{e0fff}]/gu;
/* eslint-enable no-control-regex */
const cells = new Intl.Segmenter('en', {granularity: 'grapheme'});

/** Safe to draw; tabs are spaces, line ends stay. */
export const clean = (s: string): string => s.replace(/\r\n?/g, '\n').replace(SEQUENCES, '').replace(/\t/g, '  ').replace(HIDDEN, '');
export const oneLine = (s: string): string => clean(s).replace(/\s+/g, ' ').trim();
export const manyLines = (s: string): string => clean(s).split('\n').map((l) => l.trimEnd()).join('\n').trim();

const graphemes = (s: string): string[] => Array.from(cells.segment(s), (g) => g.segment);
const cellsOf = (g: string): number => (isWide(g) ? 2 : /^\p{M}+$/u.test(g) ? 0 : 1);
export const width = (s: string): number => graphemes(s).reduce((n, g) => n + cellsOf(g), 0);
/** At most n cells, with … when it was longer. */
export function cut(s: string, n: number): string {
  if (width(s) <= n) return s;
  let out = '';
  let used = 0;
  for (const g of graphemes(s)) {
    if (used + cellsOf(g) > n - 1) break;
    out += g;
    used += cellsOf(g);
  }
  return n > 0 ? `${out}…` : '';
}
export const pad = (s: string, n: number): string => s + ' '.repeat(Math.max(0, n - width(s)));

/** Lines of at most n cells. A line keeps its spaces at the start; a word that is too long is cut in parts. */
export function wrap(text: string, n: number): string[] {
  const max = Math.max(4, n);
  return text.split('\n').flatMap((line) => {
    const indent = ' '.repeat(Math.min(/^ */.exec(line)?.[0].length ?? 0, max >> 1));
    const out: string[] = [];
    let now = indent;
    for (const word of line.trim().split(/ +/)) {
      let w = word;
      const gap = now === indent ? '' : ' ';
      if (width(now + gap + w) <= max) { now += gap + w; continue; }
      if (now !== indent) { out.push(now); now = indent; }
      while (width(now + w) > max) {
        let part = '';
        for (const g of graphemes(w)) { if (width(now + part + g) > max) break; part += g; }
        out.push(now + part);
        w = w.slice(part.length);
        now = indent;
      }
      now += w;
    }
    out.push(now);
    return out;
  });
}
