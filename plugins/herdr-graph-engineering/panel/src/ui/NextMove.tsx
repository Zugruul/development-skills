// The next move card (model/next-move-cells.ts draws its lines): under the overview strip, above the list;
// it stays in place while the list scrolls. Memoized on what it shows, so a clock tick that changes
// nothing on it draws no frame.
import {memo} from 'react';
import {Box, Text} from 'ink';
import type {CardLine, CardTone} from '../model/next-move-cells.js';
import {color, theme} from './theme.js';

const TONE: Readonly<Record<CardTone, string | undefined>> = {
  accent: theme.cyan, fg: theme.fg, grey: theme.grey, dim: theme.dim, red: theme.red, chip: theme.blue,
};

function Card({lines}: {readonly lines: readonly CardLine[]}) {
  return (
    <Box flexDirection="column">
      {lines.map((line, i) => (
        <Text key={i} wrap="truncate-end">
          {line.map((s, j) => <Text key={j} color={s.color ? color(s.color) : TONE[s.tone]} bold={s.bold}>{s.text}</Text>)}
        </Text>
      ))}
    </Box>
  );
}

/** The same text and tones draw the same card: no new frame. */
const same = (a: {readonly lines: readonly CardLine[]}, b: {readonly lines: readonly CardLine[]}): boolean =>
  a.lines.length === b.lines.length && a.lines.every((l, i) => {
    const o = b.lines[i] ?? [];
    return l.length === o.length && l.every((s, j) => s.text === o[j]?.text && s.tone === o[j]?.tone && s.color === o[j]?.color && s.bold === o[j]?.bold);
  });

export const NextMove = memo(Card, same);
