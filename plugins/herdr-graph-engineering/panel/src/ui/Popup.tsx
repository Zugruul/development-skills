import {Box, Text} from 'ink';
import {POPUP_FIXED_ROWS, popupInnerRows, popupTextWidth, popupWidth} from '../model/layout.js';
import {alertsPopupLines, answerLines, helpLines} from '../model/popup-lines.js';
import type {Lane} from '../model/types.js';
import {questionTitle, type Popup as PopupState} from '../state/update.js';
import {LinesView} from './LinesView.js';
import {theme} from './theme.js';

interface Props {
  readonly popup: PopupState;
  readonly lane: Lane | null;
  readonly columns: number;
  /** The list's rows: the popup stays inside them and never covers the footer. */
  readonly listHeight: number;
  readonly alertsAll: readonly string[];
  readonly message: string;
}

const SCROLL_KEYS = 'PgUp PgDn ↑↓ wheel';

/** A box drawn over the list: answer, confirm, help or problems. Long content scrolls. */
export function Popup({popup, lane, columns, listHeight, alertsAll, message}: Props) {
  const tw = popupTextWidth(columns);
  const inner = popupInnerRows(listHeight);
  return (
    <Box position="absolute" marginLeft={2} marginTop={2} width={popupWidth(columns)} flexDirection="column"
      borderStyle="round" borderColor={theme.blue} backgroundColor={theme.popupBg} paddingX={1}>
      {popup.kind === 'help' && (
        <>
          <Text bold>Keys</Text>
          <LinesView lines={helpLines(tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.help} keys={SCROLL_KEYS} />
          <Text color={theme.dim}>Esc or ? closes</Text>
        </>
      )}
      {popup.kind === 'alerts' && (
        <>
          <Text bold color={theme.red}>Problems and the last message</Text>
          <LinesView lines={alertsPopupLines(alertsAll, message, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.alerts} keys={SCROLL_KEYS} />
          <Text color={theme.dim}>Esc or ! closes</Text>
        </>
      )}
      {popup.kind === 'confirm' && lane && (
        <>
          <Text bold color={theme.red}>{popup.verb === 'clear' ? 'Clear' : 'Close'} {lane.lane}?</Text>
          <Text color={theme.grey}>{popup.verb === 'clear' ? 'Moves the lane file to closed/cleared/.' : 'Asks its orchestrator to clean it up; it confirms with you first.'}</Text>
          <Text>Enter or y: yes · Esc: no</Text>
        </>
      )}
      {popup.kind === 'pick' && lane && (
        <>
          <Text bold>Which question of {lane.lane}?</Text>
          {popup.ids.map((id, i) => (
            <Text key={id} wrap="truncate-end" inverse={i === popup.cursor} color={i === popup.cursor ? undefined : theme.red}>
              {i === popup.cursor ? '› ' : '  '}{id}: {questionTitle(lane, id)}
            </Text>
          ))}
          <Text color={theme.dim}>↑↓ choose · Enter answers it · Esc cancels</Text>
        </>
      )}
      {popup.kind === 'answer' && lane && (
        <>
          <Text bold>Answer {lane.lane}</Text>
          <LinesView lines={answerLines(lane, popup.qid, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.answer} keys={SCROLL_KEYS} />
          {popup.error
            ? <Text color={theme.red} wrap="truncate-end">✗ {popup.error}</Text>
            : <Text color={theme.grey}>Goes to {lane.owner}, which relays it.</Text>}
          <Text wrap="truncate-start">› {popup.draft}<Text inverse> </Text></Text>
          <Text color={theme.dim}>{popup.sending ? 'sending … (Esc hides it; a failure brings it back)' : 'Enter sends · Esc cancels'}</Text>
        </>
      )}
    </Box>
  );
}
