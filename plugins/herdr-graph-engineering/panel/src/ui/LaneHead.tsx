import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Lane} from '../model/types.js';
import {failingTag} from '../model/derive.js';
import {laneBadges} from '../model/targets.js';
import {laneLook} from '../model/look-cells.js';
import {laneHeadPrs} from '../model/rows.js';
import {PrNumber} from './PrLink.js';
import {StartButton} from './StartButton.js';
import {NO_COLOR, sectionColor, theme} from './theme.js';

interface Props {
  readonly lane: Lane;
  readonly folded: boolean;
  readonly selected: boolean;
  readonly width: number;
  /** Changed since the last key press: • before the name. */
  readonly changed?: boolean;
  /** [start] left of the badges: a NEEDS YOU lane with no recorded question. */
  readonly start?: string | undefined;
  readonly startOff?: boolean;
  /** The Look part (model/look-cells.ts laneLook); absent: from the Look as drawn now. */
  readonly look?: string | undefined;
}

/** A lane's first line: chevron, name, pattern, repository, its pull request numbers (links), "<node> failing", and badges on the right. */
export const LaneHead = memo(function LaneHead({lane, folded, selected, width, changed = false, start, startOff = false, look: given}: Props) {
  const right = laneBadges(lane);
  const repo = lane.repo.split('/').at(-1) ?? '';
  const note = lane.addressedNote ? ` · ${lane.addressedNote}` : '';
  const tail = (right ? right.length + 1 : 0) + (selected && NO_COLOR ? 2 : 0) + (start ? start.length + 1 : 0);
  const {prs, more} = laneHeadPrs(lane, width, changed, start);
  const base = `${folded ? '▸' : '▾'} ${changed ? '• ' : ''}${lane.lane}  ${lane.pattern_name} · ${repo}${prs.map((p) => ` ${p.text}`).join('')}${more}`;
  const tag = failingTag(lane, width - base.length - note.length - tail - 4);
  const failing = tag ? ` · ${tag}` : '';
  // the Look on the lane row: the spinner while a node runs, the nodes done of all with eighths+pie;
  // dropped whole when the row would not fit, never cutting the name, the badges, the age or the PR
  const look = given ?? laneLook(lane);
  const extra = look && `${base}${failing}${note}`.length + look.length + tail <= width ? look : '';
  const left = `${base}${failing}${note}${extra}`;
  const pad = Math.max(1, width - left.length - tail);
  // One line at any width: the name side is cut, the badges keep their place on the right.
  return (
    <Box backgroundColor={selected ? theme.selectBg : undefined} width={width} height={1}>
      <Box flexGrow={1} flexShrink={1} minWidth={0}>
        <Text wrap="truncate-end">
          <Text color={sectionColor[lane.section]}>{folded ? '▸' : '▾'} </Text>
          {changed ? <Text color={theme.cyan}>• </Text> : null}
          <Text bold color={theme.fg}>{lane.lane}</Text>
          <Text color={theme.grey}>  {lane.pattern_name} · {repo}</Text>
          {prs.map((p) => <Text key={p.url}> <PrNumber text={p.text} url={p.url} hovered={false} /></Text>)}
          {more ? <Text color={theme.dim}>{more}</Text> : null}
          {failing ? <Text color={theme.grey}> · </Text> : null}
          {tag ? <Text color={theme.red}>{tag}</Text> : null}
          {note ? <Text color={theme.dim}>{note}</Text> : null}
          {extra ? <Text color={theme.amber}>{extra}</Text> : null}
          <Text>{' '.repeat(pad)}</Text>
        </Text>
      </Box>
      <Box flexShrink={0}>
        {start ? <><Text> </Text><StartButton text={start} off={startOff} /></> : null}
        <Text color={lane.manual ? theme.red : theme.amber}>{right ? ` ${right}` : ''}</Text>
        {selected && NO_COLOR && <Text> ◂</Text>}
      </Box>
    </Box>
  );
});
