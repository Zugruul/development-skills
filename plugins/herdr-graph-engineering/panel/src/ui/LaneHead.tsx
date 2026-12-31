import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Lane} from '../model/types.js';
import {laneBadges} from '../model/targets.js';
import {laneLook} from '../model/look-cells.js';
import {laneHeadLine} from '../model/rows.js';
import {PrNumber} from './PrLink.js';
import {ButtonText} from './ButtonText.js';
import {StartButton} from './StartButton.js';
import {color, NO_COLOR, theme} from './theme.js';

interface Props {
  readonly lane: Lane;
  readonly folded: boolean;
  readonly selected: boolean;
  readonly width: number;
  /** Changed since the last key press: • before the name. */
  readonly changed?: boolean;
  /** The button left of the badges: [start] of a NEEDS YOU lane with no recorded question, or the one of the selected row (model/lane-action.ts). */
  readonly start?: string | undefined;
  readonly startOff?: boolean;
  /** The Look part (model/look-cells.ts laneLook); absent: from the Look as drawn now. */
  readonly look?: string | undefined;
}

/** A lane's first line: chevron, name, pattern, step, repository, its pull request numbers (links), "<node> failing", and badges on the right. */
export const LaneHead = memo(function LaneHead({lane, folded, selected, width, changed = false, start, startOff = false, look: given}: Props) {
  const right = laneBadges(lane);
  const line = laneHeadLine(lane, {folded, width, changed, start, look: given ?? laneLook(lane), cursor: selected && NO_COLOR ? 2 : 0});
  // One line at any width: the name side is cut, the badges keep their place on the right.
  return (
    <Box backgroundColor={selected ? theme.selectBg : undefined} width={width} height={1}>
      <Box flexGrow={1} flexShrink={1} minWidth={0}>
        <Text wrap="truncate-end">
          {line.map((s, i) => (s.open ? <PrNumber key={i} text={s.text} url={s.open} hovered={false} tone={s.pr ?? 'unknown'} /> : <Text key={i} color={color(s.color)} bold={s.bold}>{s.text}</Text>))}
        </Text>
      </Box>
      <Box flexShrink={0}>
        {selected && NO_COLOR && start ? <Text> ◂</Text> : null}
        {start ? <><Text> </Text>{start.startsWith('[start') ? <StartButton text={start} off={startOff} /> : <ButtonText text={start} off={startOff} />}</> : null}
        <Text color={lane.manual ? theme.red : theme.amber}>{right ? ` ${right}` : ''}</Text>
        {selected && NO_COLOR && !start && <Text> ◂</Text>}
      </Box>
    </Box>
  );
});
