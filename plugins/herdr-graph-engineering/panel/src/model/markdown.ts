// A report file as lines (panel UX plan, PR 2, decision D1: an own parser, a port of the
// removed scripts/src/doctext.sh rules). Pure: text and a width in, Line[] and the headings out.
// The shown text is cleaned before layout (control, direction and zero-width characters go; a wide
// character becomes □, so one character is one column); a link keeps its destination as written. Nothing in a file is run, followed or
// fetched: a link only carries what a click would open. A construct this parser does not know
// shows as plain text, never dropped.

import {isAbsolute, join} from 'node:path';
import {seg, type ColorName, type Line, type Seg} from './lines.js';

/** At most this many rendered lines (the bash DOC_MAX_LINES was 2,000), then a marker. */
export const MAX_DOC_LINES = 5000;

export interface Heading {
  /** The heading's line in the rendered lines. */
  readonly line: number;
  readonly level: number;
  readonly text: string;
}

export interface Rendered {
  readonly lines: readonly Line[];
  readonly headings: readonly Heading[];
}

const range = (pairs: readonly (readonly [number, number])[]): string =>
  pairs.map(([a, b]) => (a === b ? `\\u{${a.toString(16)}}` : `\\u{${a.toString(16)}}-\\u{${b.toString(16)}}`)).join('');

// controls but the newline; direction marks; zero-width and combining characters, which take no column
const HIDDEN = new RegExp(`[${range([[0, 9], [11, 31], [127, 159], [173, 173], [768, 879], [1564, 1564], [6158, 6158],
  [8203, 8207], [8232, 8238], [8288, 8303], [8400, 8447], [65024, 65039], [65056, 65071], [65279, 65279],
  [65529, 65531], [917504, 917999]])}]`, 'gu');
// East Asian wide and fullwidth, and the symbols a terminal draws as emoji
const WIDE = new RegExp(`[${range([[4352, 4447], [8986, 8987], [9001, 9002], [9193, 9196], [9200, 9200], [9203, 9203], [9725, 9726],
  [9748, 9749], [9800, 9811], [9855, 9855], [9875, 9875], [9889, 9889], [9898, 9899], [9917, 9918], [9924, 9925],
  [9934, 9934], [9940, 9940], [9962, 9962], [9970, 9971], [9973, 9973], [9978, 9978], [9981, 9981], [9989, 9989],
  [9994, 9995], [10024, 10024], [10060, 10060], [10062, 10062], [10067, 10069], [10071, 10071], [10133, 10135],
  [10160, 10160], [10175, 10175], [11035, 11036], [11088, 11088], [11093, 11093], [11904, 12350], [12353, 13311],
  [13312, 19903], [19968, 40959], [40960, 42191], [43360, 43391], [44032, 55203], [63744, 64255], [65040, 65049],
  [65072, 65135], [65280, 65376], [65504, 65510], [94176, 101631], [110576, 111359], [126980, 126980],
  [127183, 127183], [127374, 127374], [127377, 127386], [127488, 127743], [127744, 128591], [128640, 128767],
  [128992, 129003], [129292, 129535], [129648, 129791], [131072, 196605], [196608, 262141]])}]`, 'gu');
// any other character outside the first plane is two UTF-16 units: one □ keeps one unit a column
const ASTRAL = /[\u{10000}-\u{10FFFF}]/gu;

/** Text that is safe to lay out and print. A newline stays; a tab is 4 spaces. */
export function cleanText(s: string): string {
  if (!/[^\x20-\x7e\n]/.test(s)) return s;
  return s.normalize('NFC').replace(/\r\n?/g, '\n').replace(/\t/g, '    ').replace(HIDDEN, '').replace(WIDE, '□').replace(ASTRAL, '□');
}

// ---- inline: **bold**, *italic*, `code`, links, bare URLs and absolute paths ----

interface Style {
  readonly color?: ColorName;
  readonly bold?: boolean;
}

const INLINE = new RegExp([
  /(`+)(.+?)\1/.source, // 1, 2: code
  /\*\*(?=\S)(.+?)\*\*/.source, // 3: bold
  /__(?=\S)(.+?)__(?!\w)/.source, // 4: bold
  /!?\[([^\]]+)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/.source, // 5, 6: a link (an image shows its text)
  /<((?:https?|file):\/\/[^>\s]+)>/.source, // 7: an autolink
  /((?:https?|file):\/\/[^\s<>()`]*[^\s<>()`.,;:!?'"*_])/.source, // 8: a bare URL
  /(?<![\w*])\*(?=\S)(.+?)(?<=\S)\*(?![\w*])/.source, // 9: italic
  /(?<![\w_])_(?=\S)(.+?)(?<=\S)_(?![\w_])/.source, // 10: italic
  /(?<![\w.~/:-])((?:~\/|\/)[\p{L}\p{M}\p{N}_.~@+-]+(?:\/[\p{L}\p{M}\p{N}_.~@+-]+)+)/u.source, // 11: an absolute path
].join('|'), 'gu');

const trimPath = (p: string): string => p.replace(/[.,;:]+$/, '');
const isUrl = (s: string): boolean => /^(?:https?|file):\/\//i.test(s);
const isPath = (s: string): boolean => /^(?:~\/|\/)\S+$/.test(s) && !/\s/.test(s);

/**
 * One line of inline Markdown as segments in `base` style; `dir` resolves a relative link.
 * `src` is not cleaned: a destination opens as written, and only the shown text is cleaned.
 */
function inline(src: string, base: Style, dir: string): Seg[] {
  // no character that can start a span: one segment
  if (!/[`*_[<:/]/.test(src)) return cleanText(src) ? [{text: cleanText(src), ...(base.color ? {color: base.color} : {}), ...(base.bold ? {bold: true} : {})}] : [];
  const out: Seg[] = [];
  const plain = (t: string, style: Style = base, open?: string): void => {
    const shown = cleanText(t);
    if (!shown) return;
    out.push({text: shown, ...(style.color ? {color: style.color} : {}), ...(style.bold ? {bold: true} : {}), ...(open ? {open} : {})});
  };
  let at = 0;
  for (const m of src.matchAll(INLINE)) {
    const i = m.index ?? 0;
    plain(src.slice(at, i));
    at = i + m[0].length;
    if (m[2] !== undefined) {
      const code = m[2].trim();
      plain(code, {...base, color: 'amber'}, isUrl(code) ? code : isPath(code) ? trimPath(code) : undefined);
    } else if (m[3] !== undefined || m[4] !== undefined) {
      out.push(...inline(m[3] ?? m[4] ?? '', {...base, bold: true}, dir));
    } else if (m[5] !== undefined) {
      const target = m[6] ?? '';
      const open = isUrl(target) || isAbsolute(target) || target.startsWith('~/') ? target : target.startsWith('#') ? undefined : join(dir, target);
      for (const s of inline(m[5], {...base, color: 'blue'}, dir)) out.push(open ? {...s, open} : s);
    } else if (m[7] !== undefined || m[8] !== undefined) {
      const url = m[7] ?? m[8] ?? '';
      plain(url, {...base, color: 'blue'}, url);
    } else if (m[9] !== undefined || m[10] !== undefined) {
      out.push(...inline(m[9] ?? m[10] ?? '', {...base, color: base.color ?? 'dim'}, dir));
    } else if (m[11] !== undefined) {
      const p = trimPath(m[11]);
      plain(p, {...base, color: 'blue'}, p);
      plain(m[11].slice(p.length));
    }
  }
  plain(src.slice(at));
  return out;
}

// ---- wrap: words to lines, one segment per run of one style ----

const same = (a: Seg, b: Seg): boolean =>
  a.color === b.color && !a.bold === !b.bold && !a.inverse === !b.inverse && a.open === b.open && a.step === b.step;

/** One line being built: text of one style is joined into one segment. */
class LineBuilder {
  readonly segs: Seg[] = [];
  used = 0;
  private style: Seg | null = null;
  private buf = '';

  put(style: Seg, text: string): void {
    if (this.style && same(this.style, style)) this.buf += text;
    else { this.flush(); this.style = style; this.buf = text; }
    this.used += text.length;
  }

  done(): Line {
    this.flush();
    // trailing spaces never count
    while (this.segs.length) {
      const last = this.segs[this.segs.length - 1] as Seg;
      const t = last.text.trimEnd();
      if (t === last.text) break;
      if (t) { this.segs[this.segs.length - 1] = {...last, text: t}; break; }
      this.segs.pop();
    }
    return this.segs;
  }

  private flush(): void {
    if (this.style && this.buf) this.segs.push(this.buf === this.style.text ? this.style : {...this.style, text: this.buf});
    this.style = null;
    this.buf = '';
  }
}

/**
 * Segments wrapped by words into lines of at most `width` columns (the rules of
 * lines.ts fitSegs: an indent before the first word is kept, continuation lines
 * start with `hang` spaces, a word longer than a line is cut, nothing is dropped).
 */
function wrap(segs: readonly Seg[], width: number, hang = 0): Line[] {
  const w = Math.max(4, width);
  const h = Math.min(hang, w - 2);
  const out: Line[] = [];
  let line = new LineBuilder();
  let first = true;
  let started = false;
  let space: {style: Seg; text: string} | null = null;
  const next = (): void => {
    out.push(line.done());
    line = new LineBuilder();
    first = false;
    if (h) line.put({text: ''}, ' '.repeat(h));
    space = null;
  };
  // a word can span segments ("(" then a code span): its pieces are placed together
  let word: {style: Seg; text: string}[] = [];
  let wordLen = 0;
  const place = (): void => {
    if (!wordLen) return;
    started = true;
    const lead = space ? space.text.length : 0;
    if (line.used + lead + wordLen <= w) {
      if (space) line.put(space.style, space.text);
      for (const p of word) line.put(p.style, p.text);
    } else {
      if (line.used > (first ? 0 : h)) next();
      for (const p of word) {
        let rest = p.text;
        // longer than a whole line: cut it
        while (rest.length > w - line.used) {
          const room = w - line.used;
          line.put(p.style, rest.slice(0, room));
          rest = rest.slice(room);
          next();
        }
        if (rest) line.put(p.style, rest);
      }
    }
    space = null;
    word = [];
    wordLen = 0;
  };
  for (const s of segs) {
    const t = s.text;
    let p = 0;
    while (p < t.length) {
      // the next run of spaces or of other characters, without a match object
      const white = t.charCodeAt(p) === 32;
      let e = p + 1;
      while (e < t.length && (t.charCodeAt(e) === 32) === white) e += 1;
      const tok = t.slice(p, e);
      p = e;
      if (white) {
        place();
        if (!started) { if (line.used + tok.length <= w) line.put(s, tok); }
        else space = {style: s, text: tok};
        continue;
      }
      word.push({style: s, text: tok});
      wordLen += tok.length;
    }
  }
  place();
  out.push(line.done());
  return out;
}

// ---- blocks ----

const FENCE = /^ {0,3}(`{3,}|~{3,})\s*([^\s`]*)/;
const HEADING = /^ {0,3}(#{1,6})\s+(.*?)(?:\s+#+)?\s*$/;
const RULE = /^ {0,3}([-*_])(?:\s*\1){2,}\s*$/;
const QUOTE = /^ {0,3}>\s?(.*)$/;
const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/;
const TABLE_SEP = /^\s*\|?\s*:?-{1,}:?\s*(?:\|\s*:?-{1,}:?\s*)*\|?\s*$/;
const PLAN_BAR: ReadonlyMap<string, ColorName> = new Map([['tl;dr', 'cyan'], ['decisions', 'amber'], ['risks', 'red']]);

const blank = (l: string | undefined): boolean => l === undefined || l.trim() === '';
const cells = (row: string): string[] => row.trim().replace(/^\|/, '').replace(/(?<!\\)\|$/, '').split(/(?<!\\)\|/).map((c) => c.trim().replace(/\\\|/g, '|'));
/** Whether a line starts a block other than a paragraph; a cheap look at its first character first. */
function startsBlock(l: string): boolean {
  const c = l.trimStart()[0] ?? '';
  if (!'`~#>-*_+0123456789'.includes(c)) return false;
  return FENCE.test(l) || HEADING.test(l) || RULE.test(l) || QUOTE.test(l) || ITEM.test(l);
}
const segLen = (segs: readonly Seg[]): number => segs.reduce((n, s) => n + s.text.length, 0);

/** Hard-cut a line of code into pieces of `w` columns, spaces kept. */
function chunks(s: string, w: number): string[] {
  if (!s) return [''];
  const out: string[] = [];
  for (let i = 0; i < s.length; i += w) out.push(s.slice(i, i + w));
  return out;
}

interface Ctx {
  readonly dir: string;
  readonly out: Line[];
  readonly headings: Heading[];
  /** At most this many lines are rendered. */
  readonly max: number;
  /** The file line of the block or item being rendered. */
  at: number;
  /** The file line of the first line not shown, once the limit is reached; else -1. */
  cutAt: number;
}

/** Renders the lines of a block sequence at `width`, each output line after `prefix`. */
function blocks(src: readonly string[], width: number, ctx: Ctx, prefix: readonly Seg[] = [], top = false): void {
  const w = Math.max(4, width);
  let section = '';
  let bar: Seg | null = null;
  const push = (l: Line): void => {
    if (ctx.out.length >= ctx.max) {
      if (ctx.cutAt < 0) ctx.cutAt = ctx.at;
      return;
    }
    if (!prefix.length && !bar) ctx.out.push(l);
    else if (bar) ctx.out.push(l.length ? [...prefix, bar, ...l] : [...prefix, {...bar, text: '▎'}]);
    else ctx.out.push([...prefix, ...l]);
  };
  const inner = (): number => (bar ? w - 2 : w);
  const start = ctx.out.length;
  // one blank line between blocks, none at the top of a block sequence
  const gap = (): void => {
    if (ctx.out.length > start) push([]);
  };
  let i = 0;
  while (i < src.length && ctx.cutAt < 0) {
    const line = src[i] ?? '';
    if (blank(line)) { i += 1; continue; }
    if (top) ctx.at = i;

    const fence = FENCE.exec(line);
    if (fence) {
      const mark = fence[1] ?? '```';
      const body: string[] = [];
      const close = new RegExp(`^ {0,3}${mark[0] === '`' ? '`' : '~'}{${mark.length},}\\s*$`);
      i += 1;
      while (i < src.length && !close.test(src[i] ?? '')) body.push(src[i++] ?? '');
      i += 1;
      gap();
      const lang = cleanText(fence[2] ?? '');
      const label = lang === 'mermaid' ? 'mermaid (source; diagrams come later)' : lang;
      const cw = Math.max(1, inner() - 4);
      const head = label ? `┌─ ${label.slice(0, Math.max(0, inner() - 6))} ` : '┌';
      push([seg(head + '─'.repeat(Math.max(0, inner() - head.length - 1)) + '┐', 'grey')]);
      for (const b of body) for (const c of chunks(cleanText(b), cw)) push([seg('│ ', 'grey'), seg(c.padEnd(cw)), seg(' │', 'grey')]);
      push([seg(`└${'─'.repeat(Math.max(0, inner() - 2))}┘`, 'grey')]);
      continue;
    }

    const h = HEADING.exec(line);
    if (h) {
      i += 1;
      const level = (h[1] ?? '#').length;
      const raw = h[2] ?? '';
      const title = cleanText(raw).replace(/[*_`]/g, '');
      gap(); // the blank line before a heading belongs to the section above
      if (top && level <= 2) {
        section = level === 2 ? title.trim().toLowerCase() : '';
        const c = PLAN_BAR.get(section);
        bar = c ? seg('▎ ', c) : null;
      }
      ctx.headings.push({line: ctx.out.length, level, text: title});
      if (level === 1) {
        for (const l of wrap([{text: title, bold: true, inverse: true}], inner())) push(l);
      } else {
        const style: Style = level === 2 ? {bold: true, color: 'cyan'} : {bold: true};
        for (const l of wrap(inline(raw.replace(/[*_`]/g, ''), style, ctx.dir).map((s) => ({...s, bold: true})), inner())) push(l);
        if (level === 2) push([seg('─'.repeat(Math.min(inner(), 60)), 'dim')]);
      }
      continue;
    }

    if (RULE.test(line)) {
      i += 1;
      gap();
      push([seg('─'.repeat(inner()), 'dim')]);
      continue;
    }

    if (QUOTE.test(line)) {
      const body: string[] = [];
      while (i < src.length && !blank(src[i]) && (QUOTE.test(src[i] ?? '') || !startsBlock(src[i] ?? ''))) {
        const q = QUOTE.exec(src[i] ?? '');
        body.push(q ? q[1] ?? '' : src[i] ?? '');
        i += 1;
      }
      gap();
      const start = ctx.out.length;
      blocks(body, inner() - 2, ctx, [...prefix, ...(bar ? [bar] : []), seg('│ ', 'grey')]);
      // a quote's own blank lines keep the bar
      for (let k = start; k < ctx.out.length; k += 1) if ((ctx.out[k] ?? []).length === 0) ctx.out[k] = [...prefix, seg('│', 'grey')];
      continue;
    }

    if (ITEM.test(line)) {
      gap();
      while (i < src.length && ctx.cutAt < 0) {
        const m = ITEM.exec(src[i] ?? '');
        if (!m) break;
        if (top) ctx.at = i;
        const indent = (m[1] ?? '').length;
        let body = m[3] ?? '';
        i += 1;
        // continuation lines: indented further, not a new item or block
        while (i < src.length && !blank(src[i]) && !ITEM.test(src[i] ?? '') && !startsBlock(src[i] ?? '') && /^\s+/.test(src[i] ?? '')) body += ` ${(src[i++] ?? '').trim()}`;
        const pad = ' '.repeat(Math.min(Math.floor(indent / 2) * 2, Math.floor(inner() / 3)));
        let mark = /\d/.test(m[2] ?? '') ? (m[2] ?? '') : '•';
        const task = /^\[([ xX])\]\s+/.exec(body);
        if (task) { mark = task[1] === ' ' ? '☐' : '☑'; body = body.slice(task[0].length); }
        const lead = `${pad}${mark} `;
        for (const l of wrap([seg(lead, mark === '•' ? 'grey' : undefined), ...inline(body, {}, ctx.dir)], inner(), lead.length)) push(l);
        while (i < src.length && blank(src[i]) && ITEM.test(src[i + 1] ?? '') && /^\s/.test(src[i + 1] ?? '')) i += 1;
      }
      continue;
    }

    if (line.includes('|') && (src[i + 1] ?? '').includes('-') && TABLE_SEP.test(src[i + 1] ?? '')) {
      const head = cells(line);
      i += 2;
      const rows: string[][] = [];
      while (i < src.length && !blank(src[i]) && (src[i] ?? '').includes('|')) rows.push(cells(src[i++] ?? ''));
      gap();
      table(head, rows, inner(), ctx.dir).forEach(push);
      continue;
    }

    // a paragraph: lines up to a blank line or another block
    const para: string[] = [line.trim()];
    i += 1;
    while (i < src.length && !blank(src[i]) && !startsBlock(src[i] ?? '') && !((src[i] ?? '').includes('|') && TABLE_SEP.test(src[i + 1] ?? ''))) para.push((src[i++] ?? '').trim());
    gap();
    for (const l of wrap(inline(para.join(' '), {}, ctx.dir), inner())) push(l);
  }
}

/** A table with box lines; a table wider than the width becomes one block of "header: value" lines a row. */
function table(head: readonly string[], rows: readonly string[][], width: number, dir: string): Line[] {
  const n = Math.max(head.length, ...rows.map((r) => r.length));
  const cell = (r: readonly string[], c: number): Seg[] => inline(r[c] ?? '', {}, dir);
  const widths = Array.from({length: n}, (_, c) => Math.max(1, segLen(cell(head, c)), ...rows.map((r) => segLen(cell(r, c)))));
  const total = widths.reduce((a, b) => a + b, 0) + 3 * n + 1;
  if (total <= width) {
    const rule = (l: string, m: string, r: string): Line => [seg(l + widths.map((w) => '─'.repeat(w + 2)).join(m) + r, 'grey')];
    const row = (r: readonly string[], bold: boolean): Line => {
      const out: Seg[] = [seg('│', 'grey')];
      for (let c = 0; c < n; c += 1) {
        const segs = cell(r, c).map((s) => (bold ? {...s, bold: true} : s));
        out.push(seg(' '), ...segs, seg(' '.repeat((widths[c] ?? 0) - segLen(segs) + 1)), seg('│', 'grey'));
      }
      return out;
    };
    return [rule('┌', '┬', '┐'), row(head, true), rule('├', '┼', '┤'), ...rows.map((r) => row(r, false)), rule('└', '┴', '┘')];
  }
  const out: Line[] = [];
  rows.forEach((r, k) => {
    if (k) out.push([]);
    for (let c = 0; c < n; c += 1) {
      const name = head[c] ?? '';
      const lead = name ? `${name}: ` : '';
      out.push(...wrap([seg(lead, 'grey'), ...cell(r, c)], width, 2));
    }
  });
  return out;
}

/** A Markdown text as lines of `width` columns, and its headings. `dir` is the file's folder (relative links). */
export function renderMarkdown(text: string, width: number, opt: {readonly dir?: string; readonly maxLines?: number} = {}): Rendered {
  // only line ends and tabs change here: the shown text is cleaned where it is laid out
  const src = text.replace(/\r\n?/g, '\n').replace(/\t/g, '    ').split('\n');
  const ctx: Ctx = {dir: opt.dir ?? '/', out: [], headings: [], max: opt.maxLines ?? MAX_DOC_LINES, at: 0, cutAt: -1};
  blocks(src, width, ctx, [], true);
  if (ctx.cutAt < 0) return {lines: ctx.out, headings: ctx.headings};
  // rendering stops at the limit: the rest is counted in lines of the file
  const more = src.length - ctx.cutAt - (src.at(-1) === '' ? 1 : 0);
  return {
    lines: [...ctx.out, [seg(`… ${more} more lines of the file; Enter opens the whole file`, 'dim')]],
    headings: ctx.headings.filter((h) => h.line < ctx.max),
  };
}
