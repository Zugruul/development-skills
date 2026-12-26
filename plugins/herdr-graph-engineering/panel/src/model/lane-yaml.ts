// A reader for the text of a lane file as the scripts write it (scripts/src/common.sh write_yaml: yq -P),
// for the one kind of lane file that no view holds (source/lane-marks.ts). It is no general YAML parser. It
// knows block maps and lists, text (plain, quoted, folded, block), and [..] and {..} on one line. Each line
// must have its place: a line it does not know, a quote or a bracket that does not close, a key that is
// there twice, an anchor, a tag or a second document make the whole file unreadable. So it never reads a
// file that yq refuses, and the few forms of YAML that only yq reads count as "cannot be read" (from the
// writer: only a block text with U+2028 or U+2029 at its end).

/** A value of the file: text, a list, a map, null; NOT_TEXT for a number, true or false. */
export type YamlValue = string | null | typeof NOT_TEXT | YamlValue[] | Map<string, YamlValue>;
export const NOT_TEXT = Symbol('a number, true or false');

class Unreadable extends Error {}
const no = (): never => { throw new Unreadable(); };

// what may follow a value on its line
const REST = /^ *(?: #.*)?$/;
const ESCAPES: Record<string, string> = {
  '0': '\0', a: '\x07', b: '\b', t: '\t', n: '\n', v: '\v', f: '\f', r: '\r', e: '\x1b', ' ': ' ', '"': '"', '/': '/', '\\': '\\',
  N: '\x85', _: '\xa0', L: '\u2028', P: '\u2029',
};
const HEX: Record<string, number> = {x: 2, u: 4, U: 8};

/** The text between two double quotes. */
function unescape(s: string): string {
  return s.replace(/\\(?:([xuU])([0-9a-fA-F]*)|(.))/gs, (_, kind: string | undefined, hex: string, one: string) => {
    if (!kind) return ESCAPES[one] ?? no();
    const n = HEX[kind] ?? 0;
    const code = hex.length < n ? NaN : parseInt(hex.slice(0, n), 16);
    if (!(code <= 0x10ffff) || (code >= 0xd800 && code <= 0xdfff)) no();
    return String.fromCodePoint(code) + hex.slice(n);
  });
}

/** What a text with no quotes is: YAML reads some words as null, a number, true or false. */
function plainValue(s: string): YamlValue {
  if (s === '' || /^(?:~|null|Null|NULL)$/.test(s)) return null;
  if (/^(?:true|True|TRUE|false|False|FALSE|[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN))$/.test(s)) return NOT_TEXT;
  const n = s.startsWith('_') ? s : s.replace(/_/g, '');
  return /^[-+]?(?:0[bB][01]+|0[oO]?[0-7]+|0[xX][0-9a-fA-F]+|(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][-+]?\d+)?)$/.test(n) ? NOT_TEXT : s;
}

// the start of a text with no quotes: no sign of YAML, and "-", "?" or ":" only before other text
const PLAIN = /^(?:[^ \t\-?:,[\]{}#&*!|>'"%@`]|[-?:](?=[^ \t]))/;
// what is after the first quote of a text, up to the quote that ends it
const DOUBLE = /[^"\\]*(?:\\.[^"\\]*)*/.source;
const SINGLE = /[^']*(?:''[^']*)*/.source;
const DOUBLE_END = new RegExp(`^${DOUBLE}"`);
const SINGLE_END = new RegExp(`^${SINGLE}'(?!')`);
const QUOTED_KEY = new RegExp(`^(?:"(${DOUBLE})"|'(${SINGLE})') *:(?= |$)`);
const fromJson = (v: unknown): YamlValue =>
  v === null || typeof v === 'string' ? v
    : Array.isArray(v) ? v.map(fromJson)
      : typeof v === 'object' ? new Map(Object.entries(v).map(([k, x]) => [k, fromJson(x)])) : NOT_TEXT;

// two characters that end a line for yq. The writer leaves them in a quoted text and in a block text
const SEPARATOR = /[\u2028\u2029]/;

class Reader {
  private n = 0;
  constructor(private readonly lines: string[]) {}

  file(): Map<string, YamlValue> {
    const v = this.at() === 0 ? this.map(0) : no();
    return this.at() < 0 ? v : no();
  }

  /** The column of the next line that holds something; -1: the end. */
  private at(): number {
    for (; this.n < this.lines.length; this.n++) {
      const col = this.line.search(/[^ ]/);
      if (col >= 0 && this.line[col] !== '#') return col;
      if (SEPARATOR.test(this.line)) no();
    }
    return -1;
  }
  private get line(): string { return this.lines[this.n] ?? ''; }

  private map(col: number): Map<string, YamlValue> {
    const out = new Map<string, YamlValue>();
    while (this.at() === col) {
      let key: string;
      let from: number;
      const long = /^\?( +)/.exec(this.line.slice(col));
      if (long) {
        // a long key has its own line, and its value starts with ":" on the next one
        const k = this.value(col + 1, col, false);
        key = typeof k === 'string' ? k : no();
        if (this.at() !== col || !/^:(?: |$)/.test(this.line.slice(col))) no();
        from = col + 1;
      } else [key, from] = this.key(col);
      if (key === '<<' || out.has(key)) no();
      out.set(key, this.value(from, col, !!long, true));
    }
    return this.at() > col ? no() : out;
  }

  /** The key that starts at the column, and the column after its ":". */
  private key(col: number): [string, number] {
    const s = this.line.slice(col);
    const quoted = QUOTED_KEY.exec(s);
    const m = quoted ?? /^(.*?) *:(?= |$)/.exec(s) ?? no();
    if (m[0].length > 1000) no(); // yq takes no longer key on one line
    if (quoted) return [m[1] !== undefined ? unescape(m[1]) : (m[2] ?? '').replace(/''/g, "'"), col + m[0].length];
    const k = m[1] ?? '';
    if (!PLAIN.test(k) || /\t| #/.test(k) || (col === 0 && /^(?:---|\.\.\.)/.test(k))) no();
    return [k, col + m[0].length];
  }

  private list(col: number): YamlValue[] {
    const out: YamlValue[] = [];
    while (this.at() === col && /^-(?: |$)/.test(this.line.slice(col))) out.push(this.value(col + 1, col, true));
    return this.at() > col ? no() : out;
  }

  /**
   * The value that starts at column `from` of this line, or below it; `col` is the column of its map or list.
   * inline: a map or a list can start on this same line. listHere: a list below can start at `col` itself.
   */
  private value(from: number, col: number, inline: boolean, listHere = false): YamlValue {
    const rest = this.line.slice(from);
    if (REST.test(rest)) {
      this.n++;
      const next = this.at();
      const isList = next >= 0 && /^-(?: |$)/.test(this.line.slice(next));
      if (next > col) return isList ? this.list(next) : this.map(next);
      return isList && listHere && next === col ? this.list(next) : null;
    }
    const start = from + rest.search(/[^ ]/);
    const s = this.line.slice(start);
    if (inline && (/^[-?](?: |$)/.test(s) || this.isKey(s))) {
      // the rest of the line is the first line of a map or a list of its own
      this.lines[this.n] = ' '.repeat(start) + s;
      return /^-(?: |$)/.test(s) ? this.list(start) : this.map(start);
    }
    if (s[0] === '|' || s[0] === '>') return this.block(s, col);
    if (s[0] === '"' || s[0] === "'") return this.quoted(s, col);
    if (s[0] === '[' || s[0] === '{') return this.flow(s);
    return this.plain(s, col);
  }

  private isKey(s: string): boolean {
    return QUOTED_KEY.test(s) || (PLAIN.test(s) && /:(?: |$)/.test(s.replace(/ #.*$/, '')));
  }

  /** The next line when it goes on with a text of this map or list; null: it does not. */
  private more(col: number): string | null {
    const i = this.line.search(/[^ ]/);
    return this.n < this.lines.length && (i < 0 || i > col) ? this.line.replace(/^[ \t]+|[ \t]+$/g, '') : null;
  }

  private plain(first: string, col: number): YamlValue {
    const parts: string[] = [];
    let s: string | null = first.replace(/ +$/, '');
    for (let start = true; s !== null; start = false) {
      if (SEPARATOR.test(s)) no();
      const cut = / #/.exec(s);
      const t = (cut ? s.slice(0, cut.index) : s).replace(/ +$/, '');
      if ((start && !PLAIN.test(t)) || /\t|:(?: |$)/.test(t)) no();
      parts.push(t);
      this.n++;
      if (cut) break;
      const next = this.more(col);
      s = next?.startsWith('#') ? null : next;
    }
    while (parts.length > 1 && parts[parts.length - 1] === '') parts.pop();
    return parts.length === 1 ? plainValue(parts[0] ?? '') : parts.join(' ');
  }

  private quoted(first: string, col: number): string {
    const q = first[0];
    const end = q === '"' ? DOUBLE_END : SINGLE_END;
    const parts: string[] = [];
    for (let s: string | null = first.slice(1); ; s = this.more(col)) {
      if (s === null) return no();
      const m = end.exec(s);
      parts.push(m ? m[0].slice(0, -1) : s);
      this.n++;
      if (!m) continue;
      if (!REST.test(s.slice(m[0].length))) no();
      const text = parts.join(' ');
      return q === '"' ? unescape(text) : text.replace(/''/g, "'");
    }
  }

  private flow(s: string): YamlValue {
    this.n++;
    const list = /^\[ *([\w./-]+(?: *, *[\w./-]+)*) *\](.*)$/.exec(s);
    if (list && REST.test(list[2] ?? '')) return (list[1] ?? '').split(/ *, */).map((w) => (PLAIN.test(w) ? plainValue(w) : no()));
    let v: unknown;
    try { v = JSON.parse(s); } catch { no(); }
    return fromJson(v);
  }

  private block(s: string, col: number): string {
    const m = /^[|>](?:([1-9])([+-]?)|([+-])([1-9])?)?(.*)$/.exec(s);
    if (!m || !REST.test(m[5] ?? '')) return no();
    const digit = m[1] ?? m[4];
    this.n++;
    let own = col + Number(digit ?? 1);
    if (!digit) {
      // the first line that holds something says the column; an empty line before it can only move it to the right
      for (let i = this.n; i < this.lines.length; i++) {
        const l = (this.lines[i] ?? '').split(SEPARATOR);
        const full = l.find((p) => /[^ ]/.test(p));
        own = Math.max(own, ...(full === undefined ? l : [...l.slice(0, l.indexOf(full)), full.slice(0, full.search(/[^ ]/))]).map((p) => p.length));
        if (full !== undefined) break;
      }
    }
    const out: string[] = [];
    for (; this.n < this.lines.length; this.n++) {
      const left = this.line.split(SEPARATOR).map((p) => /[^ ]/.test(p) && p.search(/[^ ]/) < own);
      if (left[0]) break;
      if (left.includes(true)) no();
      out.push(this.line.slice(own));
    }
    while (out[out.length - 1] === '') out.pop();
    return out.join('\n') + ((m[2] ?? m[3]) === '-' ? '' : '\n');
  }
}

// yq refuses these characters; the writer gives them as an escape, and the other line ends and the byte order mark too
const NOT_HERE = /[\x00-\x08\x0b-\x1f\x7f-\x9f\ufeff\ufffe\uffff]/;

/** The map that a lane file holds; null: the text cannot be read, or it is not whole (its last line has no end). */
export function readLaneYaml(text: string): Map<string, YamlValue> | null {
  if (!text.endsWith('\n') || NOT_HERE.test(text)) return null;
  try { return new Reader(text.slice(0, -1).split('\n')).file(); } catch { return null; }
}
