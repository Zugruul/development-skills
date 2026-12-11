import {Box, Text} from 'ink';
import {memo} from 'react';
import {fit} from '../model/derive.js';
import {addressAllButton, closedHeaderParts, CONFIRM_MARK, groupButtons, headerLeft, type ClosedPart, type Row} from '../model/rows.js';
import {sectionColor, theme} from './theme.js';

interface Props {
  readonly row: Extract<Row, {kind: 'header'}>;
  readonly width: number;
  /** The cursor is on it (the folded NEEDS YOU header): "›" before it, the selection colour. */
  readonly selected?: boolean;
}

/**
 * "NEEDS YOU (2)", coloured by section; [collapse][expand] at the right end, grey italic; NEEDS YOU
 * has [N address all], green, left of them. CLOSED adds its hint (x clears one, keep N); its buttons sit at the bottom right of the section (ClosedButtons).
 */
export const SectionHeader = memo(function SectionHeader({row, width, selected = false}: Props) {
  if (row.section === 'closed') {
    const {left, right} = closedHeaderParts(row, width);
    const title = headerLeft(row);
    return (
      <Box width={width} justifyContent="space-between">
        <Box>
          <Text bold color={sectionColor[row.section]}>{title}</Text>
          <Text color={theme.dim}>{left.slice(title.length)}</Text>
        </Box>
        {right.length > 0 && (
          <Text italic color={theme.grey}>{right.map((b) => b.text).join('')}</Text>
        )}
      </Box>
    );
  }
  const buttons = groupButtons(row, width);
  const all = addressAllButton(row, width);
  // NEEDS YOU: its fold mark (▸ folded under the card, ▾ open) and, folded, what the card holds; cut to fit
  const lead = selected ? '› ' : '';
  const title = `${row.title} (${row.count})`;
  const room = Math.max(0, (all ? all.from : buttons[0]?.from ?? width) - 1 - lead.length);
  const left = fit(headerLeft(row), room);
  return (
    <Box width={width} justifyContent="space-between" backgroundColor={selected ? theme.selectBg : undefined}>
      <Box>
        {lead && <Text color={theme.fg}>{lead}</Text>}
        <Text bold color={sectionColor[row.section]}>{left.slice(0, title.length)}</Text>
        {left.length > title.length && <Text color={theme.grey}>{left.slice(title.length)}</Text>}
      </Box>
      {(buttons.length > 0 || all) && (
        <Text>
          {all && <Text color={theme.green}>{all.text}{buttons.length > 0 ? ' ' : ''}</Text>}
          {buttons.length > 0 && <Text italic color={theme.grey}>{buttons.map((b) => b.text).join('')}</Text>}
        </Text>
      )}
    </Box>
  );
});

/** [remove some][remove all][configure], grey italic: an armed one is a red [confirm?] (bold; NO_COLOR: bold only), a failed one red. */
export function ClosedButtons({parts}: {readonly parts: readonly ClosedPart[]}) {
  return (
    <Text>
      {parts.map((b) => (b.text === CONFIRM_MARK
        ? <Text key={b.id} bold backgroundColor={theme.red} color={theme.startFg}>{b.text}</Text>
        : <Text key={b.id} italic color={b.text.endsWith('✗]') ? theme.red : theme.grey}>{b.text}</Text>))}
    </Text>
  );
}
