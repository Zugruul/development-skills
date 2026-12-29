import {Box, Text} from 'ink';
import {memo} from 'react';
import {messageLines} from '../model/derive.js';
import {caretLine} from '../model/editor-cells.js';
import {CONFLICT_MARK, legendPlace} from '../model/pr-mark.js';
import {statusParts} from '../model/targets-cells.js';
import {buttonTone} from '../model/button-state.js';
import {ConflictMark} from './PrLink.js';
import {buttonColor, theme} from './theme.js';

/** After the filter while it is typed; the filter keeps its cursor in the rest of the row. */
export const FILTER_HINT = '  (Enter keeps it, Esc clears)';

interface Props {
  readonly width: number;
  readonly message: string;
  /** Rows of the message (state/context.ts messageRowsOf): a long message wraps to them. */
  readonly messageRows: number;
  readonly filter: string;
  readonly filterEditing: boolean;
  /** The cursor in the filter; null: its end. */
  readonly filterCursor?: number | null;
  readonly writtenAt: string;
  /** factsStatus(): the GitHub facts age, from the facts cache through view.json. */
  readonly facts: string;
  readonly needs: number;
  /** The chips that do nothing now (state/context.ts chipsOff). */
  readonly off?: string;
  /** The label of [f focus] (state/context.ts focusChip); '' on a screen without it. */
  readonly focus?: string;
  /** alertLines(): drawn on their own lines, never replaced by a message. */
  readonly alerts: readonly string[];
  /** Some alert is cut or folded: the status line says "! all" (a message is never cut). */
  readonly more: boolean;
  /** A * is on the screen (state/conflict-shown.ts): its legend, in the free room of a footer line. */
  readonly conflict?: boolean;
  /** Input to React layout (not to the terminal); null hides it. */
  readonly layoutMs: number | null;
}

/**
 * Pinned to the bottom: divider; one red line per alert (a file problem, needs
 * hidden by the filter); the message line (the filter editor, else the last
 * action's message); the status line, which always shows the need count and an
 * active filter. A long message wraps to as many message lines as it needs, never cut.
 */
export const Footer = memo(function Footer({width, message, messageRows, filter, filterEditing, filterCursor = null, writtenAt, facts, needs, off = '', focus = '', alerts, more, conflict = false, layoutMs}: Props) {
  const line2 = filterEditing ? `/ ${caretLine({text: filter, cursor: filterCursor ?? filter.length}, width - FILTER_HINT.length - 2)}${FILTER_HINT}` : message;
  // the filter editor and a hover hint (no message) keep one row, cut at its end
  const lines = messageRows > 1 ? messageLines(line2, width) : [line2];
  const status = statusParts({needs, alertsOrMore: alerts.length > 0 || more, filter, filterEditing, writtenAt, facts, off, focus, width});
  const timing = layoutMs !== null ? `  layout ${layoutMs.toFixed(1)} ms` : '';
  const place = conflict ? legendPlace(width, (lines.at(-1) ?? '').length, status.reduce((n, p) => n + p.text.length, timing.length)) : null;
  const legend = place ? <>{' '.repeat(place.pad)}<ConflictMark /><Text color={theme.grey}>{place.text.slice(CONFLICT_MARK.length)}</Text></> : null;
  return (
    <Box flexDirection="column" width={width}>
      <Text color={theme.dim}>{'─'.repeat(Math.max(0, width))}</Text>
      {alerts.map((a, i) => <Text key={i} color={theme.red} bold wrap="truncate-end">! {a}</Text>)}{/* cut to one line; "!" shows each in full */}
      {lines.map((l, i) => <Text key={`m${i}`} color={filterEditing ? theme.fg : theme.grey} wrap="truncate-end">{l || (place ? '' : ' ')}{place?.row === 'message' && i === lines.length - 1 ? legend : null}</Text>)}
      <Text wrap="truncate-end">
        {status.map((p, i) => (
          <Text key={i} bold={p.bold} color={p.tone === 'chip' ? buttonColor[buttonTone(p.text, p.off)] : theme[p.tone]}>{p.text}</Text>
        ))}
        {timing ? <Text color={theme.dim}>{timing}</Text> : null}
        {place?.row === 'status' ? legend : null}
      </Text>
    </Box>
  );
});
