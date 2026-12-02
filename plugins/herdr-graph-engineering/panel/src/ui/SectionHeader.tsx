import {Box, Text} from 'ink';
import {memo} from 'react';
import {groupButtons, type Row} from '../model/rows.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly row: Extract<Row, {kind: 'header'}>;
  readonly width: number;
}

/** "NEEDS YOU (2)", coloured by section; CLOSED adds its bulk action hint; [collapse][expand] at the right end, grey italic. */
export const SectionHeader = memo(function SectionHeader({row, width}: Props) {
  const buttons = groupButtons(row, width);
  return (
    <Box width={width} justifyContent="space-between">
      <Box>
        <Text bold color={sectionColor[row.section]}>{row.title} ({row.count})</Text>
        {row.section === 'closed' && <Text color={theme.dim}>  x clears one</Text>}
      </Box>
      {buttons.length > 0 && <Text italic color={theme.grey}>{buttons.map((b) => b.text).join('')}</Text>}
    </Box>
  );
});
