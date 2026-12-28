import {pathToFileURL} from 'node:url';
import {Box, Text} from 'ink';
import {memo, type ReactNode} from 'react';
import type {Line} from '../model/lines.js';
import {windowFor} from '../model/scroll.js';
import {osc8, PrNumber} from './PrLink.js';
import {color, prColor, theme} from './theme.js';

interface Props {
  readonly lines: readonly Line[];
  readonly scroll: number;
  readonly rows: number;
  /** Shown in the indicator, for example "PgUp PgDn". */
  readonly keys: string;
  /** The link target under the mouse pointer (PanelState.hoverLink): every piece of that link shows the hover style. */
  readonly hoverOpen?: string | null;
  /** What draws line `i` in place of its segments (one terminal line); null: its segments. */
  readonly draw?: (i: number) => ReactNode;
}

/** The OSC 8 URL of a link target: a URL as it is, an absolute file path as file://, else none. */
export function linkUrl(open: string): string {
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(open)) return open;
  // pathToFileURL escapes # ? % and spaces, so the terminal opens the named file, not a cut one
  return open.startsWith('/') ? pathToFileURL(open).href : '';
}

/** One segment; a link (`open`) is underlined, an OSC 8 hyperlink, and bold + inverse under the pointer; a lane or an epic a click selects (an ingest board) is underlined. */
export function SegText({s, hoverOpen = null}: {readonly s: Line[number]; readonly hoverOpen?: string | null}) {
  const bg = s.bg === 'select' ? theme.selectBg : color(s.bg);
  if (s.pr) {
    const pr = s.open ? <PrNumber text={s.text} url={s.open} hovered={s.open === hoverOpen} tone={s.pr} /> : <Text color={prColor[s.pr]}>{s.text}</Text>;
    return bg ? <Text backgroundColor={bg}>{pr}</Text> : pr;
  }
  if (!s.open && (s.lane || s.epic)) return <Text color={color(s.color)} backgroundColor={bg} bold={s.bold} underline>{s.text}</Text>;
  if (!s.open) return bg ? <Text color={color(s.color)} backgroundColor={bg} bold={s.bold} inverse={s.inverse}>{s.text}</Text> : <Text color={color(s.color)} bold={s.bold} inverse={s.inverse}>{s.text}</Text>;
  const hovered = s.open === hoverOpen;
  return <Text color={color(s.color)} backgroundColor={bg} bold={s.bold || hovered} inverse={s.inverse || hovered} underline>{osc8(linkUrl(s.open), s.text)}</Text>;
}

/**
 * A window of lines. When they do not fit, the last row says which lines show
 * and how to scroll, so the user always knows there is more to read.
 */
export const LinesView = memo(function LinesView({lines, scroll, rows, keys, hoverOpen = null, draw}: Props) {
  const win = windowFor(lines.length, rows);
  const first = Math.max(0, Math.min(scroll, win.max));
  const shown = lines.slice(first, first + win.rows);
  return (
    <Box flexDirection="column">
      {shown.map((line, i) => draw?.(first + i) ?? (
        <Text key={first + i} wrap="truncate-end">
          {line.length ? line.map((s, j) => (
            <SegText key={j} s={s} hoverOpen={hoverOpen} />
          )) : ' '}
        </Text>
      ))}
      {win.scrollable && (
        <Text color={theme.dim} wrap="truncate-end">
          {first > 0 ? '↑' : ' '}{first < win.max ? '↓' : ' '} lines {first + 1}–{first + shown.length} of {lines.length} · {keys}
        </Text>
      )}
    </Box>
  );
});

