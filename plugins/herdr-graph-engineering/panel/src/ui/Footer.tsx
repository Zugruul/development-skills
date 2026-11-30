import {Box, Text} from 'ink';
import {memo} from 'react';
import {theme} from './theme.js';

interface Props {
  readonly width: number;
  readonly message: string;
  readonly filter: string;
  readonly filterEditing: boolean;
  readonly writtenAt: string;
  /** factsStatus(): the GitHub facts age, from the facts cache through view.json. */
  readonly facts: string;
  readonly needs: number;
  /** alertLines(): drawn on their own lines, never replaced by a message. */
  readonly alerts: readonly string[];
  /** Some alert or the message is cut or folded: the status line says "! all". */
  readonly more: boolean;
  /** Input to React layout (not to the terminal); null hides it. */
  readonly layoutMs: number | null;
}

/**
 * Pinned to the bottom: divider; one red line per alert (a file problem, needs
 * hidden by the filter); the message line (the filter editor, else the last
 * action's message); the status line, which always shows the need count and an
 * active filter. A message only ever takes the message line.
 */
export const Footer = memo(function Footer({width, message, filter, filterEditing, writtenAt, facts, needs, alerts, more, layoutMs}: Props) {
  const line2 = filterEditing ? `/ ${filter}▏  (Enter keeps it, Esc clears)` : message;
  const stamp = writtenAt.slice(11, 19);
  return (
    <Box flexDirection="column" width={width}>
      <Text color={theme.dim}>{'─'.repeat(Math.max(0, width))}</Text>
      {alerts.map((a, i) => <Text key={i} color={theme.red} bold wrap="truncate-end">! {a}</Text>)}{/* cut to one line; "!" shows each in full */}
      <Text color={filterEditing ? theme.fg : theme.grey} wrap="truncate-end">{line2 || ' '}</Text>
      <Text wrap="truncate-end">
        {needs > 0 ? <Text color={theme.red} bold>{needs} need you  </Text> : null}
        {alerts.length > 0 || more ? <Text color={theme.red} bold>! all  </Text> : null}
        {filter && !filterEditing ? <Text color={theme.amber}>filter: {filter}  </Text> : null}
        <Text color={theme.grey}>view {stamp}</Text>
        <Text color={theme.grey}> · {facts}</Text>
        {layoutMs !== null ? <Text color={theme.dim}> · layout {layoutMs.toFixed(1)} ms</Text> : null}
        <Text color={theme.dim}>  ? keys · n next · a answer · f focus · / filter</Text>
      </Text>
    </Box>
  );
});
