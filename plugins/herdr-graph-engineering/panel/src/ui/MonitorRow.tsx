import {Box, Text} from 'ink';
import {memo} from 'react';
import {monitorCols, monitorLine} from '../model/monitor-cells.js';
import type {Lane} from '../model/types.js';
import {ButtonText} from './ButtonText.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly lane: Lane;
  readonly folded: boolean;
  readonly selected: boolean;
  readonly width: number;
}

/** A monitor's line in the MONITORING group (model/monitor.ts): the table cells, then [stop] and x (close). */
export const MonitorRow = memo(function MonitorRow({lane, folded, selected, width}: Props) {
  const line = monitorLine(lane, folded, width, '');
  const body = line.text.slice(0, line.stop);
  const findings = (lane.monitor?.findings_open ?? 0) > 0;
  // the name cell, as cut to its column (model/monitor.ts)
  const name = 4 + Math.min(lane.lane.length, monitorCols(width).name - 1);
  return (
    <Box backgroundColor={selected ? theme.selectBg : undefined} width={width} height={1}>
      <Text wrap="truncate-end">
        <Text color={sectionColor.monitoring}>{body.slice(0, 4)}</Text>
        <Text bold color={theme.fg}>{body.slice(4, name)}</Text>
        <Text color={findings ? theme.amber : theme.grey}>{body.slice(name)}</Text>
        <ButtonText text="[stop]" bold />
        <Text> </Text>
        <ButtonText text="x" bold />
      </Text>
    </Box>
  );
});
