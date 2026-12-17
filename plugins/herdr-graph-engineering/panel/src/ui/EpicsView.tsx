// The epics screen: the lines of model/epics-cells.ts, as the context lays them out, scrolled.

import {Box} from 'ink';
import {memo} from 'react';
import type {Line} from '../model/lines.js';
import {LinesView} from './LinesView.js';

interface Props {
  readonly lines: readonly Line[];
  readonly width: number;
  readonly height: number;
  readonly scroll: number;
}

/** Each initiative with its epics, their state, count, next step and open tasks; under them the parked epics, the tasks with no epic, and Done. */
export const EpicsView = memo(function EpicsView({lines, width, height, scroll}: Props) {
  return (
    <Box flexDirection="column" height={height} width={width}>
      <LinesView lines={lines} scroll={scroll} rows={height} keys="↑↓ PgUp PgDn" />
    </Box>
  );
});
