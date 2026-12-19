// The keys of a text box, from the bytes of the terminal. Ink's own key parser is for single keys: it
// gives two Backspaces that arrive in one read as text, it says the same thing for Backspace and
// Delete, and it gives up on an escape code whose end is not there yet (an Alt key then closed the
// answer box). So while a text box is open this reads the input instead: it splits every key, and it
// waits ESC_REST_MS for the rest of a code before a lone Esc counts as Esc.
//
// Codes: xterm and Windows Terminal (ESC [ 1 ; mod D, ESC [ 3 ; mod ~), kitty and xterm's
// modifyOtherKeys (ESC [ code ; mod u, ESC [ 27 ; mod ; code ~), rxvt (ESC O d, ESC [ 3 ^, ESC ESC [ D),
// and ESC + a key for Alt, as tmux and Herdr pass it on. Byte 08 is Ctrl+Backspace (xterm, Windows
// Terminal and kitty send 7f for Backspace), so it deletes a word.

import type {EditOp} from '../model/editor.js';
import type {Intent} from '../state/intent.js';

export type TextIntent = Extract<Intent, {type: 'text' | 'edit' | 'submit' | 'back' | 'move' | 'page' | 'answerFile'}>;

/** Bracketed paste: the terminal marks a paste, so no line of it is an Enter. */
export const PASTE_ON = '\x1b[?2004h';
export const PASTE_OFF = '\x1b[?2004l';

/** How long the start of an escape code waits for its rest. */
export const ESC_REST_MS = 100;
/** How long a paste with no end mark lasts after its last text. */
export const PASTE_REST_MS = 1000;

const CTRL: Readonly<Record<string, EditOp>> = {a: 'home', d: 'delete', e: 'end', h: 'wordBackspace', k: 'killEnd', u: 'killStart', w: 'wordBackspace'};
const ALT: Readonly<Record<string, EditOp>> = {b: 'wordLeft', d: 'wordDelete', f: 'wordRight', '\x7f': 'wordBackspace', '\x08': 'wordBackspace'};

const text = (t: string): TextIntent => ({type: 'text', text: t});
const op = (o: EditOp): TextIntent => ({type: 'edit', op: o, count: 1});
/** Alt+1 to Alt+9: a file of the answer box's question. */
const fileKey = (key: string): TextIntent | null => (/^[1-9]$/.test(key) ? {type: 'answerFile', index: Number(key) - 1} : null);

/** The modifier bits that mean "by word": Alt (2), Ctrl (4), Meta (32); Shift and the locks do not. */
const byWord = (mod: number): boolean => ((mod - 1) & (2 | 4 | 32)) !== 0;

/** A key given by its code point and its modifiers (kitty, modifyOtherKeys). */
function coded(code: number, mod: number): TextIntent | null {
  const word = byWord(mod);
  if (code === 13) return mod > 1 && ((mod - 1) & 7) !== 0 ? text('\n') : {type: 'submit'};
  if (code === 27) return {type: 'back'};
  if (code === 127 || code === 8) return op(word ? 'wordBackspace' : 'backspace');
  if (code < 32 || (code >= 57344 && code <= 63743)) return null;
  const ch = String.fromCodePoint(code);
  const known = ((mod - 1) & 4 ? CTRL : ALT)[ch.toLowerCase()];
  if (((mod - 1) & (4 | 32)) === 0 && (mod - 1) & 2 && fileKey(ch)) return fileKey(ch);
  if (word) return known ? op(known) : null;
  return text((mod - 1) & 1 ? ch.toUpperCase() : ch);
}

/** A whole ESC [ or ESC O code; alt: it came after one more ESC. */
function csi(params: string, final: string, alt: boolean): TextIntent | null {
  const [first = '', second = '', third = ''] = params.split(';');
  const [modText = '', event = ''] = second.split(':');
  if (event === '3') return null; // a key release
  const mod = Number(modText) || 1;
  const word = alt || byWord(mod);
  switch (final) {
    case 'D': return op(word ? 'wordLeft' : 'left');
    case 'C': return op(word ? 'wordRight' : 'right');
    case 'd': return op('wordLeft');
    case 'c': return op('wordRight');
    case 'H': return op('home');
    case 'F': return op('end');
    case 'A': return {type: 'move', delta: -1};
    case 'B': return {type: 'move', delta: 1};
    case 'u': return coded(Number.parseInt(first, 10) || 0, mod);
    case '^': return first === '3' ? op('wordDelete') : null;
    case '~':
      switch (first) {
        case '1': case '7': return op('home');
        case '4': case '8': return op('end');
        case '3': return op(word ? 'wordDelete' : 'delete');
        case '5': return {type: 'page', direction: -1};
        case '6': return {type: 'page', direction: 1};
        case '27': return coded(Number(third) || 0, mod);
        default: return null;
      }
    default: return null;
  }
}

/** The start of an escape code whose end is not there yet. */
const PARTIAL = /^\x1b{1,2}(?:\[[0-?]*[ -/]*|O)?$/;
const CODE = /^(\x1b{1,2})(?:\[([0-?]*)[ -/]*([@-~])|O([@-~]))/;
const PASTE_END = '\x1b[201~';
const X10 = '\x1b[M';

export interface TextKeys {
  /** One input event of Ink (a text, a whole escape code or the part of one that came). */
  feed(chunk: string): void;
  /** Drops what waits: the text box closed. */
  reset(): void;
}

type Later = (run: () => void, ms: number) => () => void;

/**
 * The timer, then one turn of the event loop: after a stall the timer is late and the rest of the code
 * already waits on stdin, so it is read before the Esc counts.
 */
const afterInput: Later = (run, ms) => {
  let turn: NodeJS.Immediate | undefined;
  const t = setTimeout(() => { turn = setImmediate(run); }, ms);
  return () => { clearTimeout(t); if (turn) clearImmediate(turn); };
};

/** Reads the input of a text box: each feed gives its intents at once, equal keys in a row as one with a count. */
export function createTextKeys(emit: (intent: TextIntent) => void, later: Later = afterInput): TextKeys {
  let rest = '';
  let pasting = false;
  let cancel: (() => void) | null = null;

  const flush = (): void => {
    cancel = null;
    const was = rest;
    rest = '';
    if (pasting) { pasting = false; return; }
    if (was === '\x1b' || was === '\x1b\x1b') emit({type: 'back'});
    // else the end of a code never came: no key
  };

  const read = (chunk: string): TextIntent[] => {
    const out: TextIntent[] = [];
    const push = (i: TextIntent | null): void => {
      const last = out.at(-1);
      if (!i) return;
      if (i.type === 'text' && last?.type === 'text') out[out.length - 1] = text(last.text + i.text);
      else if (i.type === 'edit' && last?.type === 'edit' && last.op === i.op) out[out.length - 1] = {...last, count: last.count + i.count};
      else out.push(i);
    };
    let s = rest + chunk;
    rest = '';
    while (s) {
      if (pasting) {
        const end = s.indexOf(PASTE_END);
        if (end >= 0) {
          if (end) push(text(lines(s.slice(0, end))));
          pasting = false;
          s = s.slice(end + PASTE_END.length);
          continue;
        }
        // the end mark can be cut too
        const tail = /\x1b(?:\[(?:2(?:0(?:1)?)?)?)?$/.exec(s)?.[0] ?? '';
        if (s.length > tail.length) push(text(lines(s.slice(0, s.length - tail.length))));
        rest = tail;
        return out;
      }
      if (s[0] === '\x1b') {
        // an old X10 mouse report, ESC [ M and 3 bytes: no key, also when its bytes come in a later read
        if (s.startsWith(X10)) {
          const bytes = [...s.slice(X10.length)].slice(0, 3);
          if (bytes.length < 3) { rest = s; return out; }
          s = s.slice(X10.length + bytes.join('').length);
          continue;
        }
        if (PARTIAL.test(s)) { rest = s; return out; }
        const m = CODE.exec(s);
        if (m) {
          s = s.slice(m[0].length);
          if (m[2] === '200' && m[3] === '~') pasting = true;
          else push(csi(m[2] ?? '', m[3] ?? m[4] ?? '', m[1] === '\x1b\x1b'));
          continue;
        }
        // Alt + a key: one this box does not know is no key, never an Esc and never a text
        const key = String.fromCodePoint(s.codePointAt(1) ?? 0);
        s = s.slice(1 + key.length);
        if (key === '\x1b') push({type: 'back'});
        else if (key === '\r' || key === '\n') push(text('\n'));
        else { const o = ALT[key.toLowerCase()]; push(o ? op(o) : fileKey(key)); }
        continue;
      }
      const esc = s.indexOf('\x1b');
      const run = esc < 0 ? s : s.slice(0, esc);
      s = s.slice(run.length);
      // an Enter with more text after it is a paste of a terminal that does not mark one: nothing of it sends
      if (/[\r\n][^\r\n]/.test(run) && run.length > 1) { push(text(lines(run))); continue; }
      for (const ch of run) {
        if (ch === '\r') push({type: 'submit'});
        else if (ch === '\n') push(text('\n'));
        else if (ch === '\x7f') push(op('backspace'));
        else if (ch < ' ') { const o = CTRL[String.fromCharCode(ch.charCodeAt(0) + 96)]; push(o ? op(o) : null); }
        else push(text(ch));
      }
    }
    return out;
  };

  return {
    feed(chunk) {
      cancel?.();
      cancel = null;
      const out = read(chunk);
      if (pasting) cancel = later(flush, PASTE_REST_MS);
      else if (rest) cancel = later(flush, ESC_REST_MS);
      for (const i of out) emit(i);
    },
    reset() {
      cancel?.();
      cancel = null;
      rest = '';
      pasting = false;
    },
  };
}

const lines = (s: string): string => s.replace(/\r\n?/g, '\n');
