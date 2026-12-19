// The epics screen: the monitors as the control screen draws them (ui/RowView.tsx), then the lines of
// model/epics-cells.ts, as the context lays them out, scrolled as one list.

import {Box} from 'ink';
import {memo} from 'react';
import type {Line} from '../model/lines.js';
import type {Row} from '../model/rows.js';
import {LinesView} from './LinesView.js';
import {RowView} from './RowView.js';

interface Props {
  readonly lines: readonly Line[];
  /** The rows of the MONITORING group: they are drawn in place of the first lines. */
  readonly monitors: readonly Row[];
  /** The id of the selected monitor row. */
  readonly selected: string | null;
  readonly width: number;
  readonly height: number;
  readonly scroll: number;
  /** The URL of the pull request under the mouse pointer. */
  readonly hoverOpen?: string | null;
}

/** The monitors; under them each initiative with its epics, their state, count, next step and open tasks (an open one with its pull requests), the parked epics, the tasks with no epic, and Done. */
export const EpicsView = memo(function EpicsView({lines, monitors, selected, width, height, scroll, hoverOpen = null}: Props) {
  return (
    <Box flexDirection="column" height={height} width={width}>
      <LinesView lines={lines} scroll={scroll} rows={height} keys="↑↓ PgUp PgDn" hoverOpen={hoverOpen} draw={(i) => {
        const row = monitors[i];
        return row ? <Box key={row.id} height={1} flexShrink={0} overflow="hidden"><RowView row={row} selected={row.id === selected} width={width} /></Box> : null;
      }} />
    </Box>
  );
});
