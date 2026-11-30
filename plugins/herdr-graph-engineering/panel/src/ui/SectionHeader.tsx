import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Section} from '../model/types.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly section: Section;
  readonly title: string;
  readonly count: number;
}

/** "NEEDS YOU (2)", coloured by section; CLOSED adds its bulk action hint. */
export const SectionHeader = memo(function SectionHeader({section, title, count}: Props) {
  return (
    <Box>
      <Text bold color={sectionColor[section]}>{title} ({count})</Text>
      {section === 'closed' && <Text color={theme.dim}>  x clears one</Text>}
    </Box>
  );
});
