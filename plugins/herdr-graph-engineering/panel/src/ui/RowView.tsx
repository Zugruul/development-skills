import {Box, Text} from 'ink';
import {memo} from 'react';
import {fit} from '../model/derive.js';
import {closedButtonParts, DISMISS_MARK, moreText, NO_CLOSED_MARKS, noteButton, noteText, SEND_MARK, START_MARK, type ClosedMarks, type Row} from '../model/rows.js';
import {CHOICES_LEFT, type PlacedButton} from '../model/approval-cells.js';
import {FOCUS_MARK} from '../model/row-model.js';
import {LaneHead} from './LaneHead.js';
import {IngestRow} from './IngestRow.js';
import {MonitorRow} from './MonitorRow.js';
import {ButtonText} from './ButtonText.js';
import {StartButton} from './StartButton.js';
import {osc8, PrLink} from './PrLink.js';
import {linkUrl} from './LinesView.js';
import {ClosedButtons, SectionHeader} from './SectionHeader.js';
import {ServerLine, ServersHead} from './ServerView.js';
import {TerminalLine, TerminalsHead} from './TerminalView.js';
import {ADD_ONE} from '../model/servers-cells.js';
import {theme} from './theme.js';

/** The state of a row's action (the outcome rule): running, done (2 s), or failed with its error. */
export interface RowMark {
  readonly state: 'pending' | 'done' | 'failed';
  readonly error?: string;
}

interface Props {
  readonly row: Row;
  readonly selected: boolean;
  readonly width: number;
  readonly mark?: RowMark | undefined;
  /** A lane head whose lane changed since the last key press. */
  readonly changed?: boolean;
  /** The row's [start] button text with its mark, when it has one. */
  readonly start?: string | undefined;
  /** That [start] does nothing now: it is grey. */
  readonly startOff?: boolean;
  /** The mouse pointer is on this row (a PR row shows its hover style). */
  readonly hovered?: boolean;
  /** A choices row's option buttons, with their columns (model/targets-cells.ts choiceRowButtons). */
  readonly choices?: readonly PlacedButton[] | undefined;
  /** The CLOSED buttons' marks (only the CLOSED "more" line and button line get them). */
  readonly closed?: ClosedMarks | undefined;
  /** A selected note whose [delete] was clicked: its button reads [confirm deletion?], in red. */
  readonly noteArmed?: boolean;
  /** The link under the mouse pointer (a server's row only: its ports are links). */
  readonly hoverLink?: string | null;
  /** A lane head's Look part (model/look-cells.ts laneLook): the spinner and the done count. */
  readonly look?: string | undefined;
}

/** One list line. A pure function of its row: React.memo skips unchanged rows. */
export const RowView = memo(function RowView({row, selected, width, mark, changed = false, start, startOff = false, choices, hovered = false, closed, noteArmed = false, hoverLink = null, look}: Props) {
  const cursor = selected ? '›' : ' ';
  switch (row.kind) {
    case 'gap': return <Text> </Text>;
    case 'header': return <SectionHeader row={row} width={width} selected={selected} />;
    case 'cols': return <Text color={theme.dim} wrap="truncate-end">{row.text}</Text>;
    case 'lane': return row.lane.section === 'monitoring' && row.lane.monitor
      ? <MonitorRow lane={row.lane} folded={row.folded} selected={selected} width={width} />
      : row.lane.section === 'ingestion' && row.lane.ingest
      ? <IngestRow lane={row.lane} folded={row.folded} selected={selected} width={width} />
      : <LaneHead lane={row.lane} folded={row.folded} selected={selected} width={width} changed={changed} start={start} startOff={startOff} look={look} />;
    case 'title': return <TitleRow row={row} selected={selected} width={width} mark={mark} start={row.ref?.kind === 'block' ? '' : start ?? START_MARK} startOff={startOff} />;
    case 'choices': return <ChoicesRow buttons={choices ?? []} width={width} />;
    case 'files': return <ChoicesRow buttons={row.buttons} lead={row.lead ?? ''} width={width} />;
    case 'orch': return <Text color={theme.grey}>  {row.text}</Text>;
    case 'terminalshead': return <TerminalsHead row={row} width={width} />;
    case 'terminal': return <TerminalLine row={row} selected={selected} width={width} armed={noteArmed} />;
    case 'servershead': return <ServersHead row={row} width={width} selected={selected} />;
    case 'serversnone': return <Text color={theme.grey} wrap="truncate-end">  {ADD_ONE}</Text>;
    case 'server': return <ServerLine row={row} selected={selected} width={width} armed={noteArmed} hoverLink={hoverLink} />;
    case 'noteshead': return <Text bold color={theme.cyan}>NOTES ({row.count})</Text>;
    case 'note': return <NoteRow row={row} selected={selected} width={width} armed={noteArmed} />;
    case 'notetext': return <Text color={theme.grey} wrap="truncate-end">    │ {row.text}</Text>;
    case 'more': {
      const text = <Text color={selected ? theme.fg : theme.grey}>{cursor}{moreText(row.hidden)}</Text>;
      if (!row.buttons) return text;
      const lead = 1 + moreText(row.hidden).length;
      return (
        <Box width={width} justifyContent="space-between">
          {text}
          <ClosedButtons parts={closedButtonParts(row.buttons.remove, width, lead, closed ?? NO_CLOSED_MARKS)} />
        </Box>
      );
    }
    case 'closedbar':
      return (
        <Box width={width} justifyContent="flex-end">
          <ClosedButtons parts={closedButtonParts(row.remove, width, 0, closed ?? NO_CLOSED_MARKS)} />
        </Box>
      );
    default:
      return (
        <Box width={width}>
          <Box flexShrink={0}><Text color={theme.dim}>{cursor} │ </Text></Box>
          <Leaf row={row} hovered={hovered} width={width - LEAF_LEFT} />
        </Box>
      );
  }
});

/** A NEEDS YOU title: the mark and a few words, then [x] at the right end of the row. */
function TitleRow({row, selected, width, mark, start, startOff}: {readonly row: Extract<Row, {kind: 'title'}>; readonly selected: boolean; readonly width: number; readonly mark?: RowMark | undefined; readonly start: string; readonly startOff: boolean}) {
  const orch = row.dismiss.kind === 'orch';
  // an orchestrator title starts the line (its mark turns into the cursor); a question sits under its lane
  const prefix = orch ? '' : `${selected ? '›' : ' '} │ `;
  const button = row.dismiss.kind === 'none' ? ' '.repeat(DISMISS_MARK.length) : dismissButton(mark);
  // [focus] left of [start]: the item points at a pane the user must act in
  const focus = row.pane || row.terminal !== undefined ? FOCUS_MARK : '';
  const buttons = (focus ? focus.length + 1 : 0) + start.length + 1 + button.length;
  const room = Math.max(1, width - prefix.length - buttons - 1);
  const title = orch && selected ? `›${row.text.slice(1)}` : row.text;
  // a failed action keeps the item, with its error on the row; the title is cut first
  const error = mark?.state === 'failed' && mark.error ? `  ${mark.error}` : '';
  const text = fit(title + error, room);
  const head = text.slice(0, Math.min(text.length, title.length));
  const pad = Math.max(1, width - prefix.length - text.length - buttons);
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text color={theme.dim}>{prefix}</Text>
      <Text bold color={orch ? theme.fg : theme.red}>{head}</Text>
      <Text color={theme.amber}>{text.slice(head.length)}</Text>
      <Text>{' '.repeat(pad)}</Text>
      {focus && <><ButtonText text={focus} /><Text> </Text></>}
      <StartButton text={start} off={startOff} />
      <Text> </Text>
      <ButtonText text={button} />
    </Box>
  );
}

/** A note of the user's: "› ▸ name (2)"; the selected one shows [delete] at the right end, armed a red [confirm deletion?]. */
function NoteRow({row, selected, width, armed}: {readonly row: Extract<Row, {kind: 'note'}>; readonly selected: boolean; readonly width: number; readonly armed: boolean}) {
  const b = selected ? noteButton(armed, width) : null;
  const text = fit(noteText(row, selected), Math.max(1, (b ? b.from - 1 : width)));
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text color={selected ? theme.fg : theme.grey}>{text}</Text>
      {b && <Text>{' '.repeat(Math.max(1, b.from - text.length))}</Text>}
      {b && <ButtonText text={b.text} />}
    </Box>
  );
}

/** A plan approval question's option buttons, or the open buttons of an item's files (lead: the option a file belongs to), under its title, at the columns a click is tested against. */
function ChoicesRow({buttons, lead = '', width}: {readonly buttons: readonly PlacedButton[]; readonly lead?: string; readonly width: number}) {
  const LEAD = '  │ ';
  return (
    <Box width={width}>
      <Text color={theme.dim}>{LEAD}</Text>
      {lead && <Text color={theme.fg}>{' '.repeat(CHOICES_LEFT - LEAD.length)}{lead}</Text>}
      {buttons.map((b, i) => {
        // the gap before each button: from the lead, or from the end of the button before it
        const gap = b.from - (i === 0 ? (lead ? CHOICES_LEFT + lead.length : LEAD.length) : (buttons[i - 1] as PlacedButton).to);
        return (
          <Text key={i}>
            {' '.repeat(Math.max(0, gap))}
            <ButtonText text={b.text} />
          </Text>
        );
      })}
    </Box>
  );
}

/** The [x] with its outcome mark: "[x …]" while it runs, "[x ✓]" when done, "[x ✗]" when it failed. */
export function dismissButton(mark: RowMark | undefined): string {
  if (!mark) return DISMISS_MARK;
  return `[x ${mark.state === 'pending' ? '…' : mark.state === 'done' ? '✓' : '✗'}]`;
}

/** The columns before a leaf: "› │ ". */
const LEAF_LEFT = 4;

function Leaf({row, hovered, width}: {readonly row: Row; readonly hovered: boolean; readonly width: number}) {
  switch (row.kind) {
    case 'goal': return <Text color={theme.cyan} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'chain': return <Text color={theme.fg} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'question': return <Text color={theme.red} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'attention': return <Text color={theme.amber} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    case 'pr': return <PrLink label={row.label} tone={row.tone} url={row.url} hovered={hovered} conflict={row.conflict === true} width={width} />;
    case 'prompt': return row.send
      ? <Text color={theme.blue} wrap="truncate-end">▶ <ButtonText text={SEND_MARK} /> {row.text}</Text>
      : <Text color={theme.blue} wrap="truncate-end">▶ {row.text}  <Text color={theme.dim}>(Enter sends it)</Text></Text>;
    case 'last': return row.open
      ? <Text color={theme.grey} wrap="truncate-end" underline bold={hovered}>{row.first ? '' : '  '}{osc8(linkUrl(row.open), row.text)}</Text>
      : <Text color={theme.grey} wrap="truncate-end">{row.first ? '' : '  '}{row.text}</Text>;
    default: return null;
  }
}
