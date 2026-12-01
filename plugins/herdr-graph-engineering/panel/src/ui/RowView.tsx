import {Box, Text} from 'ink';
import {memo} from 'react';
import {DISMISS_MARK, type Row} from '../model/rows.js';
import {LaneHead} from './LaneHead.js';
import {PrLink} from './PrLink.js';
import {SectionHeader} from './SectionHeader.js';
import {theme} from './theme.js';

interface Props {
  readonly row: Row;
  readonly selected: boolean;
  readonly width: number;
  /** The mouse pointer is on this row (a PR row shows its hover style). */
  readonly hovered?: boolean;
}

/** One list line. A pure function of its row: React.memo skips unchanged rows. */
export const RowView = memo(function RowView({row, selected, width, hovered = false}: Props) {
  const cursor = selected ? '›' : ' ';
  switch (row.kind) {
    case 'gap': return <Text> </Text>;
    case 'header': return <SectionHeader section={row.section} title={row.title} count={row.count} />;
    case 'lane': return <LaneHead lane={row.lane} folded={row.folded} selected={selected} width={width} />;
    case 'title': return <TitleRow row={row} selected={selected} width={width} />;
    case 'orch': return <Text color={theme.grey}>  {row.text}</Text>;
    case 'more':
      return <Text color={selected ? theme.fg : theme.grey}>{cursor} … {row.hidden} more (Enter shows all)</Text>;
    default:
      return (
        <Box width={width}>
          <Box flexShrink={0}><Text color={theme.dim}>{cursor} │ </Text></Box>
          <Leaf row={row} hovered={hovered} />
        </Box>
      );
  }
});

/** A NEEDS YOU title: the mark and a few words, then [x] at the right end of the row. */
function TitleRow({row, selected, width}: {readonly row: Extract<Row, {kind: 'title'}>; readonly selected: boolean; readonly width: number}) {
  const orch = row.dismiss.kind === 'orch';
  // an orchestrator title starts the line (its mark turns into the cursor); a question sits under its lane
  const prefix = orch ? '' : `${selected ? '›' : ' '} │ `;
  const text = orch && selected ? `›${row.text.slice(1)}` : row.text;
  const pad = Math.max(1, width - prefix.length - text.length - DISMISS_MARK.length);
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text color={theme.dim}>{prefix}</Text>
      <Text bold color={orch ? theme.fg : theme.red}>{text}</Text>
      <Text>{' '.repeat(pad)}</Text>
      <Text color={theme.red}>{DISMISS_MARK}</Text>
    </Box>
  );
}

function Leaf({row, hovered}: {readonly row: Row; readonly hovered: boolean}) {
  switch (row.kind) {
    case 'goal': return <Text color={theme.cyan} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'chain': return <Text color={theme.fg} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'question': return <Text color={theme.red} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'attention': return <Text color={theme.amber} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'pr': return <PrLink label={row.label} tone={row.tone} url={row.url} hovered={hovered} />;
    case 'prompt': return <Text color={theme.blue} wrap="truncate-end">▶ {row.text}  <Text color={theme.dim}>(Enter types it, no Enter sent)</Text></Text>;
    case 'last': return <Text color={theme.grey} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    default: return null;
  }
}
