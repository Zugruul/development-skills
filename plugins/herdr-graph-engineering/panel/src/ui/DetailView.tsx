import {Box, Text} from 'ink';
import {memo, useMemo} from 'react';
import {detailLines} from '../model/detail-lines.js';
import {detailBodyRows} from '../model/layout.js';
import type {Lane} from '../model/types.js';
import {DETAIL_TABS, type DetailTab} from '../state/intent.js';
import {LinesView} from './LinesView.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly lane: Lane | null;
  readonly tab: DetailTab;
  readonly now: string;
  readonly width: number;
  readonly height: number;
  /** A preview beside the list (wide pane) rather than the whole pane. */
  readonly preview: boolean;
  /** First body line on screen (state.detailScroll); the preview always starts at 0. */
  readonly scroll: number;
}

function Tabs({tab, short}: {readonly tab: DetailTab; readonly short: boolean}) {
  return (
    <Text>
      {DETAIL_TABS.map((t) => {
        const name = short ? t.slice(0, 3) : t;
        return t === tab ? <Text key={t} bold inverse> {name} </Text> : <Text key={t} color={theme.grey}> {name} </Text>;
      })}
    </Text>
  );
}

/** One lane: header, tabs, and a scrolling window of the tab's lines. */
export const DetailView = memo(function DetailView({lane, tab, now, width, height, preview, scroll}: Props) {
  const lines = useMemo(() => (lane ? detailLines(lane, tab, now, width) : []), [lane, tab, now, width]);
  if (!lane) return <Box width={width} height={height}><Text color={theme.grey}>Select a lane to see its detail.</Text></Box>;
  return (
    <Box flexDirection="column" width={width} height={height} overflow="hidden">
      <Text wrap="truncate-end">
        <Text bold color={sectionColor[lane.section]}>{lane.lane}</Text>
        <Text color={theme.grey}>  {lane.section} · {lane.pattern_name}{preview ? '' : '  (Esc: back)'}</Text>
      </Text>
      <Tabs tab={tab} short={width < 32} />
      <Box flexDirection="column" marginTop={1}>
        <LinesView lines={lines} scroll={scroll} rows={detailBodyRows(height)} keys={preview ? 'Enter: full detail' : 'PgUp PgDn ↑↓ wheel'} />
      </Box>
    </Box>
  );
});
