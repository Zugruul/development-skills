import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Row} from '../model/rows.js';
import {LaneHead} from './LaneHead.js';
import {SectionHeader} from './SectionHeader.js';
import {prColor, theme} from './theme.js';

interface Props {
  readonly row: Row;
  readonly selected: boolean;
  readonly width: number;
}

/** One list line. A pure function of its row: React.memo skips unchanged rows. */
export const RowView = memo(function RowView({row, selected, width}: Props) {
  const cursor = selected ? '›' : ' ';
  switch (row.kind) {
    case 'gap': return <Text> </Text>;
    case 'header': return <SectionHeader section={row.section} title={row.title} count={row.count} />;
    case 'lane': return <LaneHead lane={row.lane} folded={row.folded} selected={selected} width={width} />;
    case 'orch':
      return row.first
        ? <Text><Text color={theme.red}>● </Text><Text bold>{row.session}</Text><Text color={theme.grey}>{row.text.slice(2 + row.session.length)}</Text></Text>
        : <Text color={theme.grey}>  {row.text}</Text>;
    case 'more':
      return <Text color={selected ? theme.fg : theme.grey}>{cursor} … {row.hidden} more (Enter shows all)</Text>;
    default:
      return (
        <Box width={width}>
          <Box flexShrink={0}><Text color={theme.dim}>{cursor} │ </Text></Box>
          <Leaf row={row} />
        </Box>
      );
  }
});

function Leaf({row}: {readonly row: Row}) {
  switch (row.kind) {
    case 'goal': return <Text color={theme.cyan} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'chain': return <Text color={theme.fg} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'question': return <Text color={theme.red} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'attention': return <Text color={theme.amber} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'pr': return <Text color={prColor[row.tone]} wrap="truncate-end">● {row.label}</Text>;
    case 'prompt': return <Text color={theme.blue} wrap="truncate-end">▶ {row.text}  <Text color={theme.dim}>(Enter types it, no Enter sent)</Text></Text>;
    case 'last': return <Text color={theme.grey} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    default: return null;
  }
}
