import {Box, Text} from 'ink';
import {memo} from 'react';
import {messageLines} from '../model/derive.js';
import {statusParts} from '../model/targets-cells.js';
import {theme} from './theme.js';

interface Props {
  readonly width: number;
  readonly message: string;
  /** Rows of the message (state/context.ts messageRowsOf): a long message wraps to them. */
  readonly messageRows: number;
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
 * active filter. A long message wraps to at most MESSAGE_ROWS_MAX message lines; "!" shows it in full.
 */
export const Footer = memo(function Footer({width, message, messageRows, filter, filterEditing, writtenAt, facts, needs, alerts, more, layoutMs}: Props) {
  const line2 = filterEditing ? `/ ${filter}▏  (Enter keeps it, Esc clears)` : message;
  // the filter editor and a hover hint (no message) keep one row, cut at its end
  const lines = messageRows > 1 ? messageLines(line2, width).lines.slice(0, messageRows) : [line2];
  return (
    <Box flexDirection="column" width={width}>
      <Text color={theme.dim}>{'─'.repeat(Math.max(0, width))}</Text>
      {alerts.map((a, i) => <Text key={i} color={theme.red} bold wrap="truncate-end">! {a}</Text>)}{/* cut to one line; "!" shows each in full */}
      {lines.map((l, i) => <Text key={`m${i}`} color={filterEditing ? theme.fg : theme.grey} wrap="truncate-end">{l || ' '}</Text>)}
      <Text wrap="truncate-end">
        {statusParts({needs, alertsOrMore: alerts.length > 0 || more, filter, filterEditing, writtenAt, facts}).map((p, i) => (
          <Text key={i} bold={p.bold} color={p.tone === 'chip' ? theme.blue : theme[p.tone]}>{p.text}</Text>
        ))}
        {layoutMs !== null ? <Text color={theme.dim}>  layout {layoutMs.toFixed(1)} ms</Text> : null}
      </Text>
    </Box>
  );
});
