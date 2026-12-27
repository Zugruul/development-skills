import {Box, Text} from 'ink';
import {memo} from 'react';
import {serverRowLine, serversHeadLine, type ServerDrawn, type ServerRow} from '../model/servers-cells.js';
import type {Line} from '../model/lines.js';
import type {Row} from '../model/row-model.js';
import {ButtonText} from './ButtonText.js';
import {LinesView, SegText} from './LinesView.js';
import {theme} from './theme.js';

const Segs = ({line, hoverLink = null}: {readonly line: Line; readonly hoverLink?: string | null}) => <>{line.map((s, i) => <SegText key={i} s={s} hoverOpen={hoverLink} />)}</>;

/** "SERVERS (8) ▾      5 up · 1 down · 2 unknown"; the cursor on it: "›" before it, the selection colour, as SectionHeader. */
export function ServersHead({row, width, selected}: {readonly row: Extract<Row, {kind: 'servershead'}>; readonly width: number; readonly selected: boolean}) {
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text wrap="truncate-end"><Segs line={serversHeadLine(row, width, selected)} /></Text>
    </Box>
  );
}

/** A server of the list: its mark, its name, its ports (links), its count; one that waits for its deletion has a red [confirm deletion?]. */
export function ServerLine({row, selected, width, armed, hoverLink}: {readonly row: ServerRow; readonly selected: boolean; readonly width: number; readonly armed: boolean; readonly hoverLink: string | null}) {
  const {line, button} = serverRowLine(row, selected, width, armed);
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text><Segs line={line} hoverLink={hoverLink} /></Text>
      {button && <ButtonText text={button} />}
    </Box>
  );
}

/** The detail of a server (model/servers-cells.ts serverDetail): its lines in a window, then the keys and [delete]. */
export const ServerView = memo(function ServerView({drawn, width, height, scroll, rows, hoverLink}: {readonly drawn: ServerDrawn; readonly width: number; readonly height: number; readonly scroll: number; readonly rows: number; readonly hoverLink: string | null}) {
  return (
    <Box flexDirection="column" width={width} height={height} overflow="hidden">
      <LinesView lines={drawn.lines} scroll={scroll} rows={rows} keys="↑↓ PgUp PgDn wheel" hoverOpen={hoverLink} />
      <Box flexGrow={1} />
      <Text wrap="truncate-end">{drawn.bar.map((s, i) => (s.server ? <ButtonText key={i} text={s.text} /> : <SegText key={i} s={s} />))}</Text>
    </Box>
  );
});
