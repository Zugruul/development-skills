import {Box, Text} from 'ink';
import {memo} from 'react';
import {bufferTone} from '../model/ingest.js';
import {ingestLine} from '../model/ingest-cells.js';
import type {Lane} from '../model/types.js';
import {ButtonText} from './ButtonText.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly lane: Lane;
  readonly folded: boolean;
  readonly selected: boolean;
  readonly width: number;
}

/** An ingest lane's line in the INGESTION group (model/ingest.ts): the table cells, then [stop] and x
 * (close). A failing fetch turns the name, the buffer and the fetch time red; a buffer below
 * refill-below is amber; the lane it fed is amber, and an open proposal ("1 waits in NEEDS") red. */
export const IngestRow = memo(function IngestRow({lane, folded, selected, width}: Props) {
  const line = ingestLine(lane, folded, width);
  const t = line.text;
  const err = Boolean(lane.ingest?.error);
  const tone = bufferTone(lane);
  const fedColor = lane.ingest?.proposal ? theme.red : (lane.ingest?.fed.length ?? 0) > 0 ? theme.amber : theme.grey;
  return (
    <Box backgroundColor={selected ? theme.selectBg : undefined} width={width} height={1}>
      <Text wrap="truncate-end">
        <Text color={err ? theme.red : sectionColor.ingestion}>{t.slice(0, line.name[0])}</Text>
        <Text bold color={err ? theme.red : theme.fg}>{t.slice(line.name[0], line.name[1])}</Text>
        <Text color={tone === 'red' ? theme.red : tone === 'amber' ? theme.amber : theme.fg}>{t.slice(line.buf[0], line.buf[1])}</Text>
        <Text color={theme.grey}>{t.slice(line.buf[1], line.fed[0])}</Text>
        <Text color={fedColor}>{t.slice(line.fed[0], line.fed[1])}</Text>
        <Text bold={err} color={err ? theme.red : theme.grey}>{t.slice(line.fetch[0], line.fetch[1])}</Text>
        <Text>{t.slice(line.fetch[1], line.stop)}</Text>
        <ButtonText text="[stop]" bold />
        <Text> </Text>
        <ButtonText text="x" bold />
      </Text>
    </Box>
  );
});
