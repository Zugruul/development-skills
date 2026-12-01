import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Line} from '../model/lines.js';
import {windowFor} from '../model/scroll.js';
import {color, theme} from './theme.js';

interface Props {
  readonly lines: readonly Line[];
  readonly scroll: number;
  readonly rows: number;
  /** Shown in the indicator, for example "PgUp PgDn". */
  readonly keys: string;
}

/**
 * A window of lines. When they do not fit, the last row says which lines show
 * and how to scroll, so the user always knows there is more to read.
 */
export const LinesView = memo(function LinesView({lines, scroll, rows, keys}: Props) {
  const win = windowFor(lines.length, rows);
  const first = Math.max(0, Math.min(scroll, win.max));
  const shown = lines.slice(first, first + win.rows);
  return (
    <Box flexDirection="column">
      {shown.map((line, i) => (
        <Text key={first + i} wrap="truncate-end">
          {line.length ? line.map((s, j) => (
            <Text key={j} color={color(s.color)} bold={s.bold} inverse={s.inverse}>{s.text}</Text>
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

