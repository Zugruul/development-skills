import {Box, Text} from 'ink';
import {memo} from 'react';
import {closedHeaderParts, CONFIRM_MARK, groupButtons, headerLeft, NO_CLOSED_MARKS, type ClosedMarks, type Row} from '../model/rows.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly row: Extract<Row, {kind: 'header'}>;
  readonly width: number;
  /** The CLOSED buttons' marks: the armed [confirm?], and each one's … ✓ ✗. */
  readonly closed?: ClosedMarks;
}

/**
 * "NEEDS YOU (2)", coloured by section; [collapse][expand] at the right end, grey italic. CLOSED adds
 * its hint (x clears one, keep N) and [remove some][remove all][configure]: an armed one is a red
 * [confirm?] (bold; NO_COLOR: bold only), a failed one red.
 */
export const SectionHeader = memo(function SectionHeader({row, width, closed = NO_CLOSED_MARKS}: Props) {
  if (row.section === 'closed') {
    const {left, right} = closedHeaderParts(row, width, closed);
    const title = headerLeft(row);
    return (
      <Box width={width} justifyContent="space-between">
        <Box>
          <Text bold color={sectionColor[row.section]}>{title}</Text>
          <Text color={theme.dim}>{left.slice(title.length)}</Text>
        </Box>
        {right.length > 0 && (
          <Text>
            {right.map((b) => (b.text === CONFIRM_MARK
              ? <Text key={b.id} bold backgroundColor={theme.red} color={theme.startFg}>{b.text}</Text>
              : <Text key={b.id} italic color={b.text.endsWith('✗]') ? theme.red : theme.grey}>{b.text}</Text>))}
          </Text>
        )}
      </Box>
    );
  }
  const buttons = groupButtons(row, width);
  return (
    <Box width={width} justifyContent="space-between">
      <Box>
        <Text bold color={sectionColor[row.section]}>{row.title} ({row.count})</Text>
      </Box>
      {buttons.length > 0 && <Text italic color={theme.grey}>{buttons.map((b) => b.text).join('')}</Text>}
    </Box>
  );
});
