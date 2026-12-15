// The next move card (model/next-move-cells.ts draws its lines): under the overview strip, above the list;
// it stays in place while the list scrolls. Memoized on what it shows, so a clock tick that changes
// nothing on it draws no frame.
import {memo} from 'react';
import {Box, Text} from 'ink';
import type {CardLine, CardTone} from '../model/next-move-cells.js';
import {osc8} from './PrLink.js';
import {color, theme} from './theme.js';

// move and text take the segment's colour (the move's section colour, the amber NEEDS YOU text);
// start is the filled green of StartButton, confirm the filled red of an armed button
const TONE: Readonly<Record<CardTone, string | undefined>> = {
  move: theme.fg, text: theme.fg, start: theme.startFg, confirm: theme.startFg, fg: theme.fg, grey: theme.grey, dim: theme.dim,
};
const FILL: Partial<Record<CardTone, string | undefined>> = {start: theme.startBg, confirm: theme.red};

function Card({lines}: {readonly lines: readonly CardLine[]}) {
  return (
    <Box flexDirection="column">
      {lines.map((line, i) => (
        <Text key={i} wrap="truncate-end">
          {line.map((s, j) => {
            const fill = FILL[s.tone];
            // a failed [start] (its ✗ mark) fills red, as StartButton does
            const bg = s.tone === 'start' && s.text.endsWith('✗]') ? theme.red : fill;
            return <Text key={j} color={fill ? TONE[s.tone] : s.color ? color(s.color) : TONE[s.tone]} backgroundColor={bg} bold={s.bold || fill !== undefined} underline={s.link !== undefined}>{s.link ? osc8(s.link, s.text) : s.text}</Text>;
          })}
        </Text>
      ))}
    </Box>
  );
}

/** The same text and tones draw the same card: no new frame. */
const same = (a: {readonly lines: readonly CardLine[]}, b: {readonly lines: readonly CardLine[]}): boolean =>
  a.lines.length === b.lines.length && a.lines.every((l, i) => {
    const o = b.lines[i] ?? [];
    return l.length === o.length && l.every((s, j) => s.text === o[j]?.text && s.tone === o[j]?.tone && s.color === o[j]?.color && s.bold === o[j]?.bold && s.link === o[j]?.link);
  });

export const NextMove = memo(Card, same);
