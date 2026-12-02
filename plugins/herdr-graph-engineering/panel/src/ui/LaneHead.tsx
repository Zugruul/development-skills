import {Box, Text} from 'ink';
import {memo} from 'react';
import type {Lane} from '../model/types.js';
import {StartButton} from './StartButton.js';
import {NO_COLOR, sectionColor, theme} from './theme.js';

interface Props {
  readonly lane: Lane;
  readonly folded: boolean;
  readonly selected: boolean;
  readonly width: number;
  /** Changed since the last key press: • before the name. */
  readonly changed?: boolean;
  /** [start] at the right end: a NEEDS YOU lane with no recorded question. */
  readonly start?: string | undefined;
}

/** A lane's first line: chevron, name, pattern, repository, and badges on the right. */
export const LaneHead = memo(function LaneHead({lane, folded, selected, width, changed = false, start}: Props) {
  const badges: string[] = [];
  if (lane.question_live) badges.push('asks');
  if (lane.manual) badges.push('‼ manual');
  if (lane.queue) badges.push(`queue ${lane.queue.place}/${lane.queue.of}`);
  const repo = lane.repo.split('/').at(-1) ?? '';
  const right = badges.join(' · ');
  const note = lane.addressedNote ? ` · ${lane.addressedNote}` : '';
  const left = `${folded ? '▸' : '▾'} ${changed ? '• ' : ''}${lane.lane}  ${lane.pattern_name} · ${repo}${note}`;
  const tail = (right ? right.length + 1 : 0) + (selected && NO_COLOR ? 2 : 0) + (start ? start.length + 1 : 0);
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
          {note ? <Text color={theme.dim}>{note}</Text> : null}
          <Text>{' '.repeat(pad)}</Text>
        </Text>
      </Box>
      <Box flexShrink={0}>
        <Text color={lane.manual ? theme.red : theme.amber}>{right ? ` ${right}` : ''}</Text>
        {selected && NO_COLOR && <Text> ◂</Text>}
        {start ? <><Text> </Text><StartButton text={start} /></> : null}
      </Box>
    </Box>
  );
});
