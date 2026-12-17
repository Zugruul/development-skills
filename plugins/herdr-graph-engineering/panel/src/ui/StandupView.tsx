// The top tabs (the panel's first line) and the standup screen: the lines of
// model/standup-summary-cells.ts, scrolled, with the legend and the buttons on its last line.

import {Box, Text} from 'ink';
import {memo, useMemo} from 'react';
import type {Screen, StandupSummary} from '../model/types.js';
import {standupFooterLine, standupScreen, topTabLine} from '../model/standup-summary-cells.js';
import {NO_FOLDS, NO_SHARE} from '../model/standup-summary.js';
import {LinesView, SegText} from './LinesView.js';

/** control │ standup, or control │ epics │ standup, the active one bold with ▌, then since when and the switch key. */
export const TopTabs = memo(function TopTabs({screen, summary, width, epics}: {readonly screen: Screen; readonly summary: StandupSummary | undefined; readonly width: number; readonly epics: boolean}) {
  const line = useMemo(() => topTabLine(screen, summary, width, epics), [screen, summary, width, epics]);
  return <Text wrap="truncate-end">{line.map((s, i) => <SegText key={i} s={s} />)}</Text>;
});

interface Props {
  readonly summary: StandupSummary | undefined;
  readonly width: number;
  readonly height: number;
  readonly cursor: number;
  readonly scroll: number;
  readonly hoverOpen?: string | null;
  /** The fold ids of the collapsed blocks and repositories. */
  readonly collapsed?: ReadonlySet<string>;
  /** Why the engine could not build the summary (view-standup.error). */
  readonly error?: string | undefined;
  /** The share ids of the changes and days with updates not shared yet (standupShareable): each shows [share]. */
  readonly shareable?: ReadonlySet<string>;
}

/** Day first: Still going, then each day, newest first, each with one heading per repository, its items by project (a block and a repository fold); the last line: the legend and the buttons. */
export const StandupView = memo(function StandupView({summary, width, height, cursor, scroll, hoverOpen = null, collapsed = NO_FOLDS, error = '', shareable = NO_SHARE}: Props) {
  const {lines} = useMemo(() => standupScreen(summary, width, cursor, collapsed, error, shareable), [summary, width, cursor, collapsed, error, shareable]);
  const footer = useMemo(() => standupFooterLine(width), [width]);
  const rows = Math.max(1, height - 1);
  return (
    <Box flexDirection="column" height={height} width={width}>
      <Box flexDirection="column" height={rows}>
        <LinesView lines={lines} scroll={scroll} rows={rows} keys="↑↓ PgUp PgDn" hoverOpen={hoverOpen} />
      </Box>
      {height > 1 && <Text wrap="truncate-end">{footer.map((s, i) => <SegText key={i} s={s} />)}</Text>}
    </Box>
  );
});
