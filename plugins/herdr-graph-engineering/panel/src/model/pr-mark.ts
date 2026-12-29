// The conflict mark: a red * right after the number of a pull request that conflicts with its base
// ("#489*"; view.json prs[].conflict, never a rule of its own). A segment that is a number carries
// `conflict`; withMarks puts the * after it once the line is laid out, so the mark never decides
// what fits: no text is cut or wrapped because of it. And the legend of the mark in the footer.

/** The sign itself; ui draws it in the colour of errors, never as a part of the link. */
export const CONFLICT_MARK = '*';

/** What a line of any view is made of: the list's segments, the card's, the action bar's. */
export interface Markable {
  readonly text: string;
  /** The text is the number of a pull request that conflicts: withMarks puts the * after it. */
  readonly conflict?: true;
  /** The * itself. */
  readonly star?: true;
}

/** The column that a gap after column `at` gives (what stands at the right stays in place), or the free end of the line; -1: none. */
function giveAt(text: string, at: number): number {
  const gap = text.slice(at).search(/ {2}/);
  if (gap >= 0) return at + gap;
  return text.length > at && text.endsWith(' ') ? text.length - 1 : -1;
}

/** The column that a full line gives: the space after the number, else a gap before it, else any one space; -1: none. */
function giveInFull(text: string, at: number): number {
  if (text[at] === ' ') return at;
  const before = text.slice(0, at).lastIndexOf('  ');
  if (before >= 0) return before;
  const next = text.indexOf(' ', at);
  return next >= 0 ? next : text.slice(0, at).lastIndexOf(' ');
}

/** The line without its character at `col`. */
function without<S extends Markable>(line: readonly S[], col: number): S[] {
  let x = 0;
  return line.flatMap((s) => {
    const i = col - x;
    x += s.text.length;
    if (i < 0 || i >= s.text.length) return [s];
    const text = s.text.slice(0, i) + s.text.slice(i + 1);
    return text ? [{...s, text}] : [];
  });
}

/**
 * The line with a * (`mark`) after each number that conflicts, in at most `width` columns, or in the
 * columns the line has when it is wider. The column of a * comes from a gap after the number (two or more
 * spaces: the text at the right stays in place), else from the free end of the line, else from the space
 * after the number, else from a space before it. A line with no space at all stays as it is.
 */
export function withMarks<S extends Markable>(line: readonly S[], width: number, mark: S): readonly S[] {
  const numbers = line.filter((s) => s.conflict);
  if (!numbers.length) return line;
  let out: S[] = [...line];
  for (const number of numbers) {
    const text = out.map((s) => s.text).join('');
    const at = out.slice(0, out.indexOf(number) + 1).reduce((n, s) => n + s.text.length, 0);
    let give = giveAt(text, at);
    if (give < 0 && text.length >= width) {
      give = giveInFull(text, at);
      if (give < 0) continue;
    }
    // a number holds no space, so `number` itself is still in the line
    if (give >= 0) out = without(out, give);
    out.splice(out.indexOf(number) + 1, 0, mark);
  }
  return out;
}

/** The line with each `num` ("#489") in its texts as a segment of its own that carries `conflict`. */
export function flagNumbers<S extends Markable>(line: readonly S[], nums: readonly string[]): readonly S[] {
  return nums.reduce<readonly S[]>((segs, num) => segs.flatMap((s): S[] => {
    if (s.conflict || !s.text.includes(num)) return [s];
    return s.text.split(new RegExp(`(${num}(?!\\d))`))
      .flatMap((text, i): S[] => (!text ? [] : i % 2 ? [{...s, text, conflict: true as const}] : [{...s, text}]));
  }), line);
}

/** The numbers ("#489") of the pull requests that conflict. */
export const conflictNums = (prs: readonly {readonly number: number; readonly conflict?: boolean}[]): readonly string[] =>
  prs.filter((p) => p.conflict).map((p) => `#${p.number}`);

/** Whether some line has a *: the footer shows the legend. */
export const hasMark = (lines: readonly (readonly Markable[])[]): boolean => lines.some((l) => l.some((s) => s.star));

/** The legend of the footer, the long form and the one for a narrow panel. */
export const LEGENDS = [`${CONFLICT_MARK} merge conflict`, `${CONFLICT_MARK} conflict`] as const;

/** The legend's place: at the right end of a footer line, after `pad` spaces. */
export interface LegendPlace {
  readonly row: 'message' | 'status';
  readonly text: string;
  readonly pad: number;
}

/**
 * Where the legend goes in a footer `width` columns wide: in the free room of the message line (of `message`
 * columns), else of the status line; the short form when the long one has no room in either; else null. It takes
 * no row and no column of a text, a button or "need you".
 */
export function legendPlace(width: number, message: number, status: number): LegendPlace | null {
  for (const text of LEGENDS) {
    for (const [row, used] of [['message', message], ['status', status]] as const) {
      if (used + 2 + text.length <= width) return {row, text, pad: width - used - text.length};
    }
  }
  return null;
}
