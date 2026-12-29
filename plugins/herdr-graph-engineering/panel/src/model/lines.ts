// Coloured text as lines that fit a width. Every scrollable view (the detail
// tabs, the popups) is a list of these lines, so a view can show any window
// of them and say how many there are: nothing the user must read is cut off.

import type {PrTone} from './derive.js';
import type {BoardAct} from './ingest-board.js';
import type {LookKind} from './look.js';
import {CONFLICT_MARK} from './pr-mark.js';
import type {Screen} from './types.js';

/** Colour names; ui/theme.ts maps them to terminal colours. */
export type BaseColor = 'fg' | 'grey' | 'dim' | 'red' | 'amber' | 'green' | 'blue' | 'purple' | 'cyan';
/** A base colour, or a mix of it with the panel background: name@1 (near the background) to name@9 (the colour); the Look's area fill and heatmap ramp. */
export type ColorName = BaseColor | `${BaseColor}@${1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9}`;

/** The mix of a colour with the panel background at step 1 to 9 (9: the colour itself). */
export const mixColor = (name: ColorName, step: number): ColorName => `${name.split('@')[0] as BaseColor}@${Math.max(1, Math.min(9, Math.round(step))) as 1}`;

export interface Seg {
  readonly text: string;
  readonly color?: ColorName;
  /** The cell background (the Look's half blocks: ▀ with the top pixel as colour and the bottom one as background); 'select': the selected row's background (ui/theme.ts selectBg). */
  readonly bg?: ColorName | 'select';
  readonly bold?: boolean;
  readonly inverse?: boolean;
  /** The number of a pull request that conflicts, and the red * after it (model/pr-mark.ts withMarks). */
  readonly conflict?: true;
  readonly star?: true;
  /** A click opens this URL or file (a link in a report, the report file itself). */
  readonly open?: string;
  /** A piece of a pull request line: drawn as ui/PrLink.tsx draws it, in the colour of this tone; with `open`, the number (the link). */
  readonly pr?: PrTone;
  /** A click opens these files or folders (an open button of a question's files). */
  readonly files?: readonly string[];
  /** A click steps the report tab's file by this much (its ‹ › arrows). */
  readonly step?: -1 | 1;
  /** A click shows this view of the graph tab (its map │ time switch). */
  readonly view?: 'map' | 'time';
  /** A click selects this node of the lane graph (the graph tab's boxes). */
  readonly node?: string;
  /** A click shows only these audit entries (the observability tab's audit filter). */
  readonly filter?: 'all' | 'state' | 'nodes' | 'asks' | 'decisions' | 'merges';
  /** A click sets the graph map's layout (the map layout control at the bottom of the graph tab). */
  readonly layout?: 'auto' | 'tall' | 'wide';
  /** A click on this box marks or moves the standup tab's shared marker at this entry id (model/standup-cells.ts). */
  readonly standup?: number;
  /** A click on this toggle excludes the standup entry with this id, or includes it again (model/standup-cells.ts). */
  readonly exclude?: number;
  /** A click shows this top tab (model/standup-summary-cells.ts topTabLine). */
  readonly screen?: Screen;
  /** A click on this item of the standup screen (its index in standupItems) or of the epics screen (its index in EpicsView.items) selects it, a second one acts as Enter. */
  readonly item?: number;
  /** A click opens the settings of the epics screen ([configure] in its header line). */
  readonly configure?: true;
  /** A click on this row of the epics settings popup toggles it (its index in model/epics-config.ts EPICS_CONFIG_ROWS). */
  readonly epicsConfig?: number;
  /** A click shows the standup note to paste into Slack ([c copy for Slack]). */
  readonly slack?: true;
  /** A click shows the standup archive (the archive line of the standup screen; lane.sh standup archive). */
  readonly archive?: true;
  /** A click on this footer button opens the keys popup ([? keys]). */
  readonly keys?: true;
  /** A click on this standup heading (a day block or a repository under it) or its marker folds or unfolds it: its fold id (model/standup-summary.ts standupItems); on the epics screen the marker of a group. */
  readonly fold?: string;
  /** A click on this [copy] of a standup day heading copies that day only (lane.sh standup copy --day). */
  readonly copyDay?: string;
  /** A click on this footer button of the standup screen collapses (false) or expands (true) every block. */
  readonly foldAll?: boolean;
  /** A click on this [share all] of the standup tab shares every entry of its lane (lane.sh standup share --all). */
  readonly shareAll?: true;
  /** A click on this [share] of the standup screen shares every update of the change or day at this stop (its index in standupItems). */
  readonly share?: number;
  /** A click selects the lane of this name (a lane of an ingest board, model/ingest-board-cells.ts). */
  readonly lane?: string;
  /** A click shows the epics screen (the epic of a task of an ingest board). */
  readonly epic?: string;
  /** A click acts on an ingest board: a fold, a task, an owner choice (model/ingest-board.ts). */
  readonly board?: BoardAct;
  /** A click marks the lane's lifecycle with this event (validated, deployed, problem), after a confirm (model/lifecycle.ts). */
  readonly mark?: string;
  /** A click acts on this link or item of the server in the detail (model/servers-cells.ts); at: its place in serverStops. */
  readonly server?: {readonly act: 'select' | 'open' | 'copy' | 'tick' | 'delete'; readonly at: number};
  /** A click on this ‹ or › of the Look popup steps that kind's style (model/look-cells.ts lookLines). */
  readonly lookStep?: {readonly kind: LookKind; readonly delta: -1 | 1};
}

export type Line = readonly Seg[];

/** The red * after the number of a pull request that conflicts. */
export const MARK_SEG: Seg = {text: CONFLICT_MARK, color: 'red', star: true};

export const seg = (text: string, color?: ColorName, bold = false): Seg => ({text, color, bold});

/**
 * Wraps segments into lines of at most `width` columns, by words, keeping each
 * word's colour. Continuation lines start with `hang` spaces. A word longer
 * than a line is cut into pieces; no text is ever dropped.
 */
export function fitSegs(segs: readonly Seg[], width: number, hang = 0): Line[] {
  const w = Math.max(4, width);
  const h = Math.min(hang, w - 2);
  const lines: Seg[][] = [];
  let line: Seg[] = [];
  let used = 0;
  let started = false; // whitespace before the first word is an indent, and is kept
  const newLine = (): void => {
    lines.push(line);
    line = h ? [{text: ' '.repeat(h)}] : [];
    used = h;
  };
  for (const s of segs) {
    for (const token of s.text.split(/(\s+)/)) {
      if (!token) continue;
      if (/^\s+$/.test(token)) {
        const keep = !started || used > (lines.length ? h : 0);
        if (keep && used + token.length <= w) { line.push({...s, text: token}); used += token.length; }
        continue;
      }
      started = true;
      let word = token;
      while (word.length > 0) {
        const room = w - used;
        if (word.length <= room) { line.push({...s, text: word}); used += word.length; word = ''; break; }
        if (used > (lines.length ? h : 0)) { newLine(); continue; } // the word starts on the next line
        line.push({...s, text: word.slice(0, room)}); // longer than a whole line: cut it
        word = word.slice(room);
        newLine();
      }
    }
  }
  if (line.length || !lines.length) lines.push(line);
  // trailing spaces never count against the width
  return lines.map((l) => trimEnd(l));
}

function trimEnd(l: readonly Seg[]): Line {
  const out = [...l];
  while (out.length && /^\s+$/.test(out[out.length - 1]?.text ?? '')) out.pop();
  return out;
}

/** The plain text of a line (tests, widths). */
export function lineText(l: Line): string {
  return l.map((s) => s.text).join('');
}

/** The footer hint for the link under the mouse pointer: its whole target, also when the link is cut or wrapped; '' for none. */
export function linkHint(target: string | null): string {
  return target ? `click opens ${target}` : '';
}
