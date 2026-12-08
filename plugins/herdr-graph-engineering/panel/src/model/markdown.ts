// The Markdown of a report file as data (panel UX plan, PR 2, decision D1: an own parser, a port of
// the removed scripts/src/doctext.sh rules): the block and inline patterns, what a link, a path or a
// Herdr pane id is, and the parse of a file into blocks (parseMarkdown). The text of a block keeps its
// inline Markdown. model/markdown-cells.ts lays the blocks out in terminal lines at a width.

import {cleanText} from './clean.js';

/** At most this many rendered lines (the bash DOC_MAX_LINES was 2,000), then a marker. */
export const MAX_DOC_LINES = 5000;

/** A heading of a parsed file: its block (the index in the top-level blocks), its level and its text. */
export interface Heading {
  readonly block: number;
  readonly level: number;
  readonly text: string;
}

export {cleanText};

/** The inline syntax: **bold**, *italic*, `code`, links, bare URLs, absolute paths and Herdr pane ids. */
export const INLINE = new RegExp([
  /(`+)(.+?)\1/.source, // 1, 2: code
  /\*\*(?=\S)(.+?)\*\*/.source, // 3: bold
  /__(?=\S)(.+?)__(?!\w)/.source, // 4: bold
  /!?\[([^\]]+)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/.source, // 5, 6: a link (an image shows its text)
  /<((?:https?|file):\/\/[^>\s]+)>/.source, // 7: an autolink
  /((?:https?|file):\/\/[^\s<>()`]*[^\s<>()`.,;:!?'"*_])/.source, // 8: a bare URL
  /(?<![\w*])\*(?=\S)(.+?)(?<=\S)\*(?![\w*])/.source, // 9: italic
  /(?<![\w_])_(?=\S)(.+?)(?<=\S)_(?![\w_])/.source, // 10: italic
  /(?<![\w.~/:-])((?:~\/|\/)[\p{L}\p{M}\p{N}_.~@+-]+(?:\/[\p{L}\p{M}\p{N}_.~@+-]+)+)/u.source, // 11: an absolute path
  /(?<![\w.~/:-])(w[A-Za-z0-9]+:p\d+)(?![\w:])/.source, // 12: a Herdr pane id (w1:p2, wKH:p2)
].join('|'), 'gu');

/** The link a pane's [go to] button opens: the opener focuses that pane (effects.ts). */
export const PANE_LINK = 'herdr-pane:';
export const isPane = (s: string): boolean => /^w[A-Za-z0-9]+:p\d+$/.test(s);

export const trimPath = (p: string): string => p.replace(/[.,;:]+$/, '');
export const isUrl = (s: string): boolean => /^(?:https?|file):\/\//i.test(s);
export const isPath = (s: string): boolean => /^(?:~\/|\/)\S+$/.test(s) && !/\s/.test(s);

// ---- blocks ----

export const FENCE = /^ {0,3}(`{3,}|~{3,})\s*([^\s`]*)/;
export const HEADING = /^ {0,3}(#{1,6})\s+(.*?)(?:\s+#+)?\s*$/;
export const RULE = /^ {0,3}([-*_])(?:\s*\1){2,}\s*$/;
export const QUOTE = /^ {0,3}>\s?(.*)$/;
export const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/;
export const TABLE_SEP = /^\s*\|?\s*:?-{1,}:?\s*(?:\|\s*:?-{1,}:?\s*)*\|?\s*$/;

export const blank = (l: string | undefined): boolean => l === undefined || l.trim() === '';
export const cells = (row: string): string[] => row.trim().replace(/^\|/, '').replace(/(?<!\\)\|$/, '').split(/(?<!\\)\|/).map((c) => c.trim().replace(/\\\|/g, '|'));
/** Whether a line starts a block other than a paragraph; a cheap look at its first character first. */
export function startsBlock(l: string): boolean {
  const c = l.trimStart()[0] ?? '';
  if (!'`~#>-*_+0123456789'.includes(c)) return false;
  return FENCE.test(l) || HEADING.test(l) || RULE.test(l) || QUOTE.test(l) || ITEM.test(l);
}

// ---- the parse: lines to blocks ----

/** An item of a list: its indent in columns, its marker as written (-, *, + or 1.), its task box and its text. */
export interface MdItem {
  /** The item's first line in the lines its block sequence was parsed from. */
  readonly line: number;
  readonly indent: number;
  readonly marker: string;
  /** "- [ ] x" is open, "- [x] x" done; null for a plain item. */
  readonly task: 'open' | 'done' | null;
  /** The item's text with its continuation lines joined by a space, without the marker and the task box. */
  readonly text: string;
}

/**
 * A block of a Markdown file. `line` is its first line in the lines its block sequence was parsed
 * from (a quote's blocks count from the quote's first line). A blank line only separates blocks; a
 * construct the parser does not know is a paragraph, shown as its plain text.
 */
export type MdBlock =
  | {readonly kind: 'heading'; readonly line: number; readonly level: number; readonly text: string}
  | {readonly kind: 'paragraph'; readonly line: number; readonly text: string}
  | {readonly kind: 'list'; readonly line: number; readonly items: readonly MdItem[]}
  | {readonly kind: 'quote'; readonly line: number; readonly blocks: readonly MdBlock[]}
  /** A code fence: its language (cleaned; mermaid stays a fence) and its lines as written. */
  | {readonly kind: 'fence'; readonly line: number; readonly lang: string; readonly lines: readonly string[]}
  | {readonly kind: 'table'; readonly line: number; readonly head: readonly string[]; readonly rows: readonly (readonly string[])[]}
  | {readonly kind: 'rule'; readonly line: number};

/** The lines of a Markdown text: line ends made one, a tab four spaces. The shown text is cleaned where it is laid out. */
export const markdownLines = (text: string): string[] => text.replace(/\r\n?/g, '\n').replace(/\t/g, '    ').split('\n');

/** A Markdown text as blocks. */
export function parseMarkdown(text: string): MdBlock[] {
  return parseBlocks(markdownLines(text));
}

/** Lines of Markdown as blocks, in order. */
export function parseBlocks(src: readonly string[]): MdBlock[] {
  const out: MdBlock[] = [];
  let i = 0;
  while (i < src.length) {
    const line = src[i] ?? '';
    if (blank(line)) { i += 1; continue; }
    const at = i;

    const fence = FENCE.exec(line);
    if (fence) {
      const mark = fence[1] ?? '```';
      const body: string[] = [];
      const close = new RegExp(`^ {0,3}${mark[0] === '`' ? '`' : '~'}{${mark.length},}\\s*$`);
      i += 1;
      while (i < src.length && !close.test(src[i] ?? '')) body.push(src[i++] ?? '');
      i += 1;
      out.push({kind: 'fence', line: at, lang: cleanText(fence[2] ?? ''), lines: body});
      continue;
    }

    const h = HEADING.exec(line);
    if (h) {
      i += 1;
      out.push({kind: 'heading', line: at, level: (h[1] ?? '#').length, text: h[2] ?? ''});
      continue;
    }

    if (RULE.test(line)) {
      i += 1;
      out.push({kind: 'rule', line: at});
      continue;
    }

    if (QUOTE.test(line)) {
      const body: string[] = [];
      while (i < src.length && !blank(src[i]) && (QUOTE.test(src[i] ?? '') || !startsBlock(src[i] ?? ''))) {
        const q = QUOTE.exec(src[i] ?? '');
        body.push(q ? q[1] ?? '' : src[i] ?? '');
        i += 1;
      }
      out.push({kind: 'quote', line: at, blocks: parseBlocks(body)});
      continue;
    }

    if (ITEM.test(line)) {
      const items: MdItem[] = [];
      while (i < src.length) {
        const m = ITEM.exec(src[i] ?? '');
        if (!m) break;
        const first = i;
        let body = m[3] ?? '';
        i += 1;
        // continuation lines: indented further, not a new item or block
        while (i < src.length && !blank(src[i]) && !ITEM.test(src[i] ?? '') && !startsBlock(src[i] ?? '') && /^\s+/.test(src[i] ?? '')) body += ` ${(src[i++] ?? '').trim()}`;
        const task = /^\[([ xX])\]\s+/.exec(body);
        items.push({line: first, indent: (m[1] ?? '').length, marker: m[2] ?? '', task: task ? (task[1] === ' ' ? 'open' : 'done') : null, text: task ? body.slice(task[0].length) : body});
        // a blank line before an indented item keeps the list
        while (i < src.length && blank(src[i]) && ITEM.test(src[i + 1] ?? '') && /^\s/.test(src[i + 1] ?? '')) i += 1;
      }
      out.push({kind: 'list', line: at, items});
      continue;
    }

    if (line.includes('|') && (src[i + 1] ?? '').includes('-') && TABLE_SEP.test(src[i + 1] ?? '')) {
      const head = cells(line);
      i += 2;
      const rows: string[][] = [];
      while (i < src.length && !blank(src[i]) && (src[i] ?? '').includes('|')) rows.push(cells(src[i++] ?? ''));
      out.push({kind: 'table', line: at, head, rows});
      continue;
    }

    // a paragraph: lines up to a blank line or another block
    const para: string[] = [line.trim()];
    i += 1;
    while (i < src.length && !blank(src[i]) && !startsBlock(src[i] ?? '') && !((src[i] ?? '').includes('|') && TABLE_SEP.test(src[i + 1] ?? ''))) para.push((src[i++] ?? '').trim());
    out.push({kind: 'paragraph', line: at, text: para.join(' ')});
  }
  return out;
}
