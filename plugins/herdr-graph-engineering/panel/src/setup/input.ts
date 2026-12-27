// The keyboard of the guided set-up: it turns the text of the terminal into keys, typed text and pastes.
// A paste is one value: between the marks of the terminal (bracketed paste), and without them each part
// that comes within PART_MS of the part before. A line end that comes with a paste is never an Enter.

export type Key = 'up' | 'down' | 'left' | 'right' | 'enter' | 'backspace' | 'empty' | 'stop';
export type InputEvent =
  | {readonly type: 'key'; readonly key: Key}
  /** One typed character (or what an input method gives at one time). */
  | {readonly type: 'text'; readonly text: string}
  /** more: it belongs to the paste just before it. */
  | {readonly type: 'paste'; readonly text: string; readonly more: boolean};

export const PART_MS = 150;
const OPEN = '\u001b[200~';
const CLOSE = '\u001b[201~';
/** A paste of more than this is no value. The rest is thrown away. */
const MAX_PASTE = 65_536;
const KEYS: Record<string, Key> = {
  '\u001b[A': 'up', '\u001bOA': 'up', '\u001b[B': 'down', '\u001bOB': 'down', '\u001b[C': 'right', '\u001bOC': 'right', '\u001b[D': 'left', '\u001bOD': 'left', '\u001b[Z': 'up',
  '\r': 'enter', '\n': 'enter', '\t': 'down', '\u007f': 'backspace', '\b': 'backspace', '\u0015': 'empty', '\u0003': 'stop',
};
/* eslint-disable no-control-regex */
const SEQUENCE = /^\u001b(?:\[[0-9;?<=>]*[ -/]*[@-~]|O[ -~]|[^[O\u001b])/;
const CUT = /^\u001b(?:\[[0-9;?<=>]*[ -/]*|O)?$/;
const PLAIN = /^[^\u0000-\u001f\u007f]+/;
/* eslint-enable no-control-regex */

export class InputReader {
  private held = '';
  private heldAt = 0;
  private paste: string | null = null;
  private lastText = -Infinity;
  /** The last text was a paste, not a typed character: an Enter close behind it is a part of it. */
  private pasted = false;
  constructor(private readonly emit: (e: InputEvent) => void) {}

  /** True while the start of a sequence waits for its end: call flush when nothing comes. */
  get waits(): boolean { return this.held !== ''; }

  feed(chunk: string, at: number): void {
    // the end of a cut sequence comes at once: an old start was a lone Escape
    if (this.paste === null && at - this.heldAt > PART_MS) this.held = '';
    let s = this.held + chunk;
    this.heldAt = at;
    this.held = '';
    if (this.paste === null && !s.includes('\u001b')) return this.plain(s, at);
    while (s) {
      if (this.paste !== null) {
        const stop = s.indexOf('\u0003');
        const end = s.indexOf(CLOSE);
        if (stop >= 0 && (end < 0 || stop < end)) { this.paste = null; this.emit({type: 'key', key: 'stop'}); s = s.slice(stop + 1); continue; }
        if (end < 0) {
          // the closing mark can be cut: its start waits for the next part
          let keep = 0;
          for (let k = Math.min(CLOSE.length - 1, s.length); k > 0; k--) if (CLOSE.startsWith(s.slice(-k))) { keep = k; break; }
          this.add(keep ? s.slice(0, -keep) : s);
          this.held = keep ? s.slice(-keep) : '';
          return;
        }
        this.add(s.slice(0, end));
        this.emit({type: 'paste', text: this.paste, more: false});
        this.paste = null;
        s = s.slice(end + CLOSE.length);
        // a line end that comes with the paste
        s = s.replace(/^[\r\n]+/, '');
        this.lastText = at;
        this.pasted = true;
        continue;
      }
      const esc = s.indexOf('\u001b');
      if (esc !== 0) { this.plain(esc < 0 ? s : s.slice(0, esc), at); s = esc < 0 ? '' : s.slice(esc); continue; }
      if (s.startsWith(OPEN)) { this.paste = ''; s = s.slice(OPEN.length); continue; }
      if (CUT.test(s)) { this.held = s; return; }
      const seq = SEQUENCE.exec(s)?.[0] ?? '\u001b';
      const key = KEYS[seq];
      if (key) this.emit({type: 'key', key});
      s = s.slice(seq.length);
    }
  }

  /** Nothing more came: a held start of a sequence was a lone Escape. An open paste stays open. */
  flush(): void { if (this.paste === null) this.held = ''; else { this.add(this.held); this.held = ''; } }

  private add(t: string): void { this.paste = ((this.paste ?? '') + t).slice(0, MAX_PASTE); }

  /** Text with no Escape in it: keys, a typed character, or a paste with no marks. */
  private plain(s: string, at: number): void {
    const more = at - this.lastText < PART_MS;
    if (/^[\r\n]+$/.test(s) && more && this.pasted) { this.lastText = at; this.emit({type: 'paste', text: s, more: true}); return; }
    // more than one character with text in it came at one time: no person types so
    if ([...s].length > 1 && PLAIN.test(s.replace(/^[\r\n\t]+/, '')) && !s.includes('\u0003')) {
      this.lastText = at;
      this.pasted = true;
      this.emit({type: 'paste', text: s.slice(0, MAX_PASTE), more});
      return;
    }
    for (const c of s) {
      const key = KEYS[c];
      if (key) this.emit({type: 'key', key});
      else if (PLAIN.test(c)) {
        // a part of a paste can be one character long
        if (!more) this.pasted = false;
        this.emit(more && this.pasted ? {type: 'paste', text: c, more: true} : {type: 'text', text: c});
        this.lastText = at;
      }
    }
  }
}
