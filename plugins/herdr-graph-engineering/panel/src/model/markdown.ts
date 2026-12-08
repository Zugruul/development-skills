// The Markdown of a report file as data (panel UX plan, PR 2, decision D1: an own parser, a port of
// the removed scripts/src/doctext.sh rules): the block and inline patterns, what a link, a path or a
// Herdr pane id is, and the headings' shape. model/markdown-cells.ts parses a file into terminal
// lines in one pass with these rules.

/** At most this many rendered lines (the bash DOC_MAX_LINES was 2,000), then a marker. */
export const MAX_DOC_LINES = 5000;

export interface Heading {
  /** The heading's line in the rendered lines. */
  readonly line: number;
  readonly level: number;
  readonly text: string;
}

export {cleanText} from './clean.js';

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
