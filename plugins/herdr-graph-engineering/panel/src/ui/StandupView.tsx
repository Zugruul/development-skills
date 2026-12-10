// The top tabs (the panel's first line) and the standup screen: the lines of
// model/standup-summary-cells.ts, scrolled, with the legend and the buttons on its last line.

import {Box, Text} from 'ink';
import {memo, useMemo} from 'react';
import type {StandupSummary} from '../model/types.js';
import {standupFooterLine, standupScreen, topTabLine} from '../model/standup-summary-cells.js';
import {LinesView, SegText} from './LinesView.js';

/** control │ standup, the active one bold with ▌, then since when and the switch key. */
export const TopTabs = memo(function TopTabs({screen, summary, width}: {readonly screen: 'control' | 'standup'; readonly summary: StandupSummary | undefined; readonly width: number}) {
  const line = useMemo(() => topTabLine(screen, summary, width), [screen, summary, width]);
  return <Text wrap="truncate-end">{line.map((s, i) => <SegText key={i} s={s} />)}</Text>;
});

interface Props {
  readonly summary: StandupSummary | undefined;
  readonly width: number;
  readonly height: number;
  readonly cursor: number;
  readonly scroll: number;
  readonly hoverOpen?: string | null;
  /** Why the engine could not build the summary (view-standup.error). */
  readonly error?: string | undefined;
}

/** One heading per repository and project, each with its Still going, then its days, newest first; the last line: the legend, [? keys], [c copy for Slack]. */
export const StandupView = memo(function StandupView({summary, width, height, cursor, scroll, hoverOpen = null, error = ''}: Props) {
  const {lines} = useMemo(() => standupScreen(summary, width, cursor, error), [summary, width, cursor, error]);
  const footer = useMemo(() => standupFooterLine(width), [width]);
  const rows = Math.max(1, height - 1);
  return (
    <Box flexDirection="column" height={height} width={width}>
      <Box flexDirection="column" height={rows}>
        <LinesView lines={lines} scroll={scroll} rows={rows} keys="↑↓ PgUp PgDn" hoverOpen={hoverOpen} />
      </Box>
      <Text wrap="truncate-end">{footer.map((s, i) => <SegText key={i} s={s} />)}</Text>
    </Box>
  );
});
