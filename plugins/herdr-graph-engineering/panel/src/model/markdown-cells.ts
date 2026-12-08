// A report file as terminal lines (panel UX plan, PR 2, decision D1: an own parser, a port of the
// removed scripts/src/doctext.sh rules). Pure: text and a width in, Line[] and the headings out: the
// blocks of model/markdown.ts parseMarkdown, laid out at the width.
// The shown text is cleaned before layout (control, direction and zero-width characters go; a wide
// character becomes □, so one character is one column); a link keeps its destination as written.
// Nothing in a file is run, followed or fetched: a link only carries what a click would open. A
// construct this parser does not know shows as plain text, never dropped. The syntax rules (block
// and inline patterns, link targets) and the parse into blocks are data: model/markdown.ts.

import {platform} from '../platform/index.js';
import {lineText, seg, type ColorName, type Line, type Seg} from './lines.js';
import {mermaidLines} from './mermaid-cells.js';
import {cleanText, INLINE, isPane, isPath, isUrl, markdownLines, MAX_DOC_LINES, PANE_LINK, parseBlocks, trimPath, type Heading, type MdBlock} from './markdown.js';

/** A heading as rendered: its text as shown (inline markup applied, cleaned) and its line in the rendered lines. */
export interface RenderedHeading extends Heading {
  readonly line: number;
}

export interface Rendered {
  readonly lines: readonly Line[];
  readonly headings: readonly RenderedHeading[];
}

// ---- inline: **bold**, *italic*, `code`, links, bare URLs and absolute paths ----

interface Style {
  readonly color?: ColorName;
  readonly bold?: boolean;
}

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
      if (isPane(code)) plain(' [go to]', {...base, color: 'blue'}, PANE_LINK + code);
    } else if (m[3] !== undefined || m[4] !== undefined) {
      out.push(...inline(m[3] ?? m[4] ?? '', {...base, bold: true}, dir));
    } else if (m[5] !== undefined) {
      const target = m[6] ?? '';
      const open = isUrl(target) || platform().isAbsolute(target) || target.startsWith('~/') ? target : target.startsWith('#') ? undefined : platform().pathJoin(dir, target);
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
    } else if (m[12] !== undefined) {
      // a pane mentioned in the text: its id, then a [go to] button that focuses it
      plain(m[12]);
      plain(' [go to]', {...base, color: 'blue'}, PANE_LINK + m[12]);
    }
  }
  plain(src.slice(at));
  return out;
}

/** Plain text with its URLs and absolute paths as links (a click opens them): history lines and other free text. */
export function linkSegs(text: string): Seg[] {
  return inline(text, {}, '/');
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

const PLAN_BAR: ReadonlyMap<string, ColorName> = new Map([['tl;dr', 'cyan'], ['decisions', 'amber'], ['risks', 'red']]);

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
  readonly headings: RenderedHeading[];
  /** At most this many lines are rendered. */
  readonly max: number;
  /** The file line of the block or item being rendered. */
  at: number;
  /** The index of the top-level block being rendered (a heading in a quote takes it). */
  topBlock: number;
  /** The file line of the first line not shown, once the limit is reached; else -1. */
  cutAt: number;
  /** A mermaid fence: drawn (default), or its source (v). */
  readonly mermaid: 'draw' | 'source';
}

/** Renders a block sequence at `width`, each output line after `prefix`; `top`: the file's own blocks. */
function blocks(src: readonly MdBlock[], width: number, ctx: Ctx, prefix: readonly Seg[] = [], top = false): void {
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
  for (let k = 0; k < src.length && ctx.cutAt < 0; k += 1) {
    const b = src[k] as MdBlock;
    if (top) {
      ctx.at = b.line;
      ctx.topBlock = k;
    }

    if (b.kind === 'fence') {
      gap();
      if (b.lang === 'mermaid' && ctx.mermaid !== 'source') {
        // a diagram drawn as boxes (model/mermaid-cells.ts); v shows its source
        const drawn = mermaidLines(b.lines.join('\n'), inner());
        if (!lineText(drawn[0] ?? []).startsWith('┌─ mermaid')) push([seg('mermaid (v: source)', 'dim')]);
        for (const l of drawn) push(l);
        continue;
      }
      const label = b.lang === 'mermaid' ? 'mermaid (source; v draws it)' : b.lang;
      const cw = Math.max(1, inner() - 4);
      const head = label ? `┌─ ${label.slice(0, Math.max(0, inner() - 6))} ` : '┌';
      push([seg(head + '─'.repeat(Math.max(0, inner() - head.length - 1)) + '┐', 'grey')]);
      for (const l of b.lines) for (const c of chunks(cleanText(l), cw)) push([seg('│ ', 'grey'), seg(c.padEnd(cw)), seg(' │', 'grey')]);
      push([seg(`└${'─'.repeat(Math.max(0, inner() - 2))}┘`, 'grey')]);
      continue;
    }

    if (b.kind === 'heading') {
      // parse the inline markup first: a link destination stays as written (no marker is removed from it)
      const style: Style = b.level === 1 ? {} : b.level === 2 ? {bold: true, color: 'cyan'} : {bold: true};
      const segs = inline(b.text, style, ctx.dir);
      const title = segs.map((s) => s.text).join('');
      gap(); // the blank line before a heading belongs to the section above
      if (top && b.level <= 2) {
        section = b.level === 2 ? title.trim().toLowerCase() : '';
        const c = PLAN_BAR.get(section);
        bar = c ? seg('▎ ', c) : null;
      }
      ctx.headings.push({block: top ? k : ctx.topBlock, line: ctx.out.length, level: b.level, text: title});
      if (b.level === 1) {
        // inverse and bold; a link keeps its target (the colour goes, so the inverse reads the same)
        for (const l of wrap(segs.map(({color: _c, ...s}) => ({...s, bold: true, inverse: true})), inner())) push(l);
      } else {
        for (const l of wrap(segs.map((s) => ({...s, bold: true})), inner())) push(l);
        if (b.level === 2) push([seg('─'.repeat(Math.min(inner(), 60)), 'dim')]);
      }
      continue;
    }

    if (b.kind === 'rule') {
      gap();
      push([seg('─'.repeat(inner()), 'dim')]);
      continue;
    }

    if (b.kind === 'quote') {
      gap();
      const start = ctx.out.length;
      blocks(b.blocks, inner() - 2, ctx, [...prefix, ...(bar ? [bar] : []), seg('│ ', 'grey')]);
      // a quote's own blank lines keep the bar
      for (let q = start; q < ctx.out.length; q += 1) if ((ctx.out[q] ?? []).length === 0) ctx.out[q] = [...prefix, seg('│', 'grey')];
      continue;
    }

    if (b.kind === 'list') {
      gap();
      for (let n = 0; n < b.items.length && ctx.cutAt < 0; n += 1) {
        const it = b.items[n] as (typeof b.items)[number];
        if (top) ctx.at = it.line;
        const pad = ' '.repeat(Math.min(Math.floor(it.indent / 2) * 2, Math.floor(inner() / 3)));
        const mark = it.task ? (it.task === 'open' ? '☐' : '☑') : /\d/.test(it.marker) ? it.marker : '•';
        const lead = `${pad}${mark} `;
        for (const l of wrap([seg(lead, mark === '•' ? 'grey' : undefined), ...inline(it.text, {}, ctx.dir)], inner(), lead.length)) push(l);
      }
      continue;
    }

    if (b.kind === 'table') {
      gap();
      table(b.head, b.rows, inner(), ctx.dir).forEach(push);
      continue;
    }

    gap();
    for (const l of wrap(inline(b.text, {}, ctx.dir), inner())) push(l);
  }
}

/** A table with box lines; a table wider than the width becomes one block of "header: value" lines a row. */
function table(head: readonly string[], rows: readonly (readonly string[])[], width: number, dir: string): Line[] {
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
      // the header label through the inline parser too, so a linked header keeps its target
      const lead = cell(head, c).map((s) => (s.open ? s : {...s, color: 'grey' as const}));
      out.push(...wrap([...lead, ...(lead.length ? [seg(': ', 'grey')] : []), ...cell(r, c)], width, 2));
    }
  });
  return out;
}

/** A Markdown text as lines of `width` columns, and its headings. `dir` is the file's folder (relative links). */
export function renderMarkdown(text: string, width: number, opt: {readonly dir?: string; readonly maxLines?: number; readonly mermaid?: 'draw' | 'source'} = {}): Rendered {
  const src = markdownLines(text);
  const ctx: Ctx = {dir: opt.dir ?? '/', out: [], headings: [], max: opt.maxLines ?? MAX_DOC_LINES, at: 0, topBlock: 0, cutAt: -1, mermaid: opt.mermaid ?? 'draw'};
  blocks(parseBlocks(src), width, ctx, [], true);
  if (ctx.cutAt < 0) return {lines: ctx.out, headings: ctx.headings};
  // rendering stops at the limit: the rest is counted in lines of the file
  const more = src.length - ctx.cutAt - (src.at(-1) === '' ? 1 : 0);
  return {
    lines: [...ctx.out, [seg(`… ${more} more lines of the file; Enter opens the whole file`, 'dim')]],
    headings: ctx.headings.filter((h) => h.line < ctx.max),
  };
}
