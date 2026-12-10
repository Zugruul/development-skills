import {Box, Text} from 'ink';
import {memo} from 'react';
import {addressAllButton, closedHeaderParts, CONFIRM_MARK, groupButtons, headerLeft, type ClosedPart, type Row} from '../model/rows.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly row: Extract<Row, {kind: 'header'}>;
  readonly width: number;
}

/**
 * "NEEDS YOU (2)", coloured by section; [collapse][expand] at the right end, grey italic; NEEDS YOU
 * has [address all], green, left of them. CLOSED adds its hint (x clears one, keep N); its buttons sit at the bottom right of the section (ClosedButtons).
 */
export const SectionHeader = memo(function SectionHeader({row, width}: Props) {
  if (row.section === 'closed') {
    const {left, right} = closedHeaderParts(row, width);
    const title = headerLeft(row);
    return (
      <Box width={width} justifyContent="space-between">
        <Box>
          <Text bold color={sectionColor[row.section]}>{title}</Text>
          <Text color={theme.dim}>{left.slice(title.length)}</Text>
        </Box>
        {right.length > 0 && (
          <Text italic color={theme.grey}>{right.map((b) => b.text).join('')}</Text>
        )}
      </Box>
    );
  }
  const buttons = groupButtons(row, width);
  const all = addressAllButton(row, width);
  return (
    <Box width={width} justifyContent="space-between">
      <Box>
        <Text bold color={sectionColor[row.section]}>{row.title} ({row.count})</Text>
      </Box>
      {(buttons.length > 0 || all) && (
        <Text>
          {all && <Text color={theme.green}>{all.text}{buttons.length > 0 ? ' ' : ''}</Text>}
          {buttons.length > 0 && <Text italic color={theme.grey}>{buttons.map((b) => b.text).join('')}</Text>}
        </Text>
      )}
    </Box>
  );
});

/** [remove some][remove all][configure], grey italic: an armed one is a red [confirm?] (bold; NO_COLOR: bold only), a failed one red. */
export function ClosedButtons({parts}: {readonly parts: readonly ClosedPart[]}) {
  return (
    <Text>
      {parts.map((b) => (b.text === CONFIRM_MARK
        ? <Text key={b.id} bold backgroundColor={theme.red} color={theme.startFg}>{b.text}</Text>
        : <Text key={b.id} italic color={b.text.endsWith('✗]') ? theme.red : theme.grey}>{b.text}</Text>))}
    </Text>
  );
}
