import {Box, Text} from 'ink';
import {POPUP_FIXED_ROWS, popupInnerRows, popupTextWidth, popupWidth} from '../model/layout.js';
import {alertsPopupLines, answerLines, helpLines, notePopupLines, setupLines} from '../model/popup-lines.js';
import {statsLines} from '../model/stats-cells.js';
import {roundsPopup, whyLines} from '../model/flow-cells.js';
import type {Lane, ViewSnapshot} from '../model/types.js';
import {popupButtons} from '../model/targets.js';
import {answerRows, confirmLines, fileScroll, popupChoiceRows} from '../model/targets-cells.js';
import {filePopupLines} from '../model/file-cells.js';
import {isTextPopup, questionTitle, type Popup as PopupState} from '../state/update.js';
import {refKey} from '../model/requests.js';
import {laneKey} from '../model/derive.js';
import type {ScreenState} from '../state/screen-state.js';
import {ButtonText} from './ButtonText.js';
import {DraftView} from './DraftView.js';
import {LinesView} from './LinesView.js';
import {fit} from '../model/derive.js';
import {seg, type Line} from '../model/lines.js';
import type {RenderedHeading} from '../model/markdown-cells.js';
import {theme} from './theme.js';
import {LOOK_SCROLL_KEYS, lookLines, lookScroll} from '../model/look-cells.js';
import type {Look} from '../model/look.js';
import {epicsConfigLines, epicsConfigScroll} from '../model/epics-cells.js';
import type {EpicsConfig} from '../model/epics-config.js';

interface Props {
  readonly popup: PopupState;
  readonly lane: Lane | null;
  readonly columns: number;
  /** The list's rows: the popup stays inside them and never covers the footer. */
  readonly listHeight: number;
  readonly alertsAll: readonly string[];
  readonly message: string;
  /** The snapshot as shown, for the stats popup. */
  readonly snap: ViewSnapshot;
  /** The report tab's headings, for the outline. */
  readonly headings?: readonly RenderedHeading[];
  /** Real paths (source/real-paths.ts): an approval question's options show only for its listed plan file. */
  readonly real?: ReadonlyMap<string, string>;
  /** The link target under the mouse pointer (PanelState.hoverLink): a link in the popup's lines shows the hover style. */
  readonly hoverLink?: string | null;
  /** The Look, for the Look popup. */
  readonly look?: Look;
  /** The settings of the epics screen, for its popup. */
  readonly epicsConfig?: EpicsConfig;
  /** The text typed in the answer box since this was drawn. */
  readonly typing?: ScreenState;
}

/** One line a heading, indented by level; the cursor's line has › and is inverse. */
function outlineLines(headings: readonly RenderedHeading[], cursor: number, width: number): Line[] {
  return headings.map((h, i): Line => {
    const text = fit(`${'  '.repeat(Math.min(h.level - 1, 4))}${h.text}`, Math.max(1, width - 2));
    return i === cursor ? [{text: `› ${text}`, inverse: true}] : [seg(`  ${text}`, h.level <= 2 ? 'cyan' : undefined)];
  });
}

const SCROLL_KEYS = 'PgUp PgDn ↑↓ wheel';

/** A popup's last line: its buttons (model/targets.ts popupButtons, the same a click is tested against). */
function Buttons({popup, note = ''}: {readonly popup: PopupState; readonly note?: string}) {
  return (
    <Text wrap="truncate-end">
      {popupButtons(popup).map((b, i) => <Text key={i}>{i ? ' ' : ''}<ButtonText text={b.text} off={b.off !== undefined} /></Text>)}
      {note ? <Text color={theme.dim}>  {note}</Text> : null}
    </Text>
  );
}

/** A box drawn over the list: answer, confirm, help or problems. Long content scrolls. */
export function Popup({popup, lane, columns, listHeight, alertsAll, message, snap, headings = [], real, hoverLink = null, look, epicsConfig, typing}: Props) {
  const tw = popupTextWidth(columns);
  const inner = popupInnerRows(listHeight);
  // a plan approval question's own options, on as many lines as they need above the draft
  // (model/targets-cells.ts popupBox tests clicks against the same lines)
  const choiceRows = lane ? popupChoiceRows(popup, new Map([[laneKey(lane), lane]]), real, columns) : [];
  const space = isTextPopup(popup) ? answerRows(popup, inner, choiceRows.length, tw) : null;
  return (
    <Box position="absolute" marginLeft={2} marginTop={2} width={popupWidth(columns)} flexDirection="column"
      borderStyle="round" borderColor={theme.blue} backgroundColor={theme.popupBg} paddingX={1}>
      {popup.kind === 'help' && (
        <>
          <Text bold>Keys</Text>
          <LinesView lines={helpLines(tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.help} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          <Text color={theme.dim}>Esc or ? closes</Text>
        </>
      )}
      {popup.kind === 'alerts' && (
        <>
          <Text bold color={theme.red}>Problems and the last message</Text>
          <LinesView lines={alertsPopupLines(alertsAll, message, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.alerts} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          <Text color={theme.dim}>Esc or ! closes</Text>
        </>
      )}
      {popup.kind === 'note' && (
        <>
          <Text bold>{popup.title === 'archive' ? 'Standup archive: older and shared updates' : popup.title === 'alert' ? 'Why this panel alert happened' : popup.title === 'monitor' ? 'Why this monitor check failed' : 'Standup note: select it and copy it into Slack'}</Text>
          <LinesView lines={notePopupLines(popup.text, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.note} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          <Text color={theme.dim}>{popup.title === 'archive' ? 'Esc or A closes' : popup.title === 'alert' || popup.title === 'monitor' ? 'Esc or w closes' : 'Esc or c closes'}</Text>
        </>
      )}
      {popup.kind === 'outline' && (
        <>
          <Text bold>Outline</Text>
          <LinesView lines={outlineLines(headings, popup.cursor, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.outline} keys="↑↓ PgUp PgDn" />
          <Buttons popup={popup} />
        </>
      )}
      {popup.kind === 'files' && (
        <>
          <Text bold>Files of this item</Text>
          <LinesView lines={filePopupLines(popup.buttons, popup.cursor, tw)} scroll={fileScroll(popup.buttons.length, inner - POPUP_FIXED_ROWS.files, popup.cursor)} rows={inner - POPUP_FIXED_ROWS.files} keys="↑↓" />
          <Buttons popup={popup} />
        </>
      )}
      {popup.kind === 'stats' && (
        <>
          <Text bold>Stats: each number with its source and coverage</Text>
          <LinesView lines={statsLines(snap, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.stats} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          <Text color={theme.dim}>Esc or M closes</Text>
        </>
      )}
      {popup.kind === 'epicsConfig' && epicsConfig && (
        <>
          <Text bold>Epics screen: what shows</Text>
          {(() => {
            const {lines, rowLines} = epicsConfigLines(epicsConfig, popup.cursor, tw);
            const rows = inner - POPUP_FIXED_ROWS.epicsConfig;
            return <LinesView lines={lines} scroll={epicsConfigScroll(rowLines, lines.length, rows, popup.cursor)} rows={rows} keys="↑↓ row" />;
          })()}
        </>
      )}
      {popup.kind === 'look' && look && (
        <>
          <Text bold>Look: a drawing style per chart kind</Text>
          {(() => {
            const lines = lookLines(look, popup.cursor, tw);
            const rows = inner - POPUP_FIXED_ROWS.look;
            return <LinesView lines={lines} scroll={lookScroll(lines.length, rows, popup.cursor)} rows={rows} keys={LOOK_SCROLL_KEYS} />;
          })()}
        </>
      )}
      {popup.kind === 'why' && lane && (
        <>
          <Text bold wrap="truncate-end">Why {lane.lane} is where it is</Text>
          <LinesView lines={whyLines(lane, tw)} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.why} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          <Text color={theme.dim}>Esc or w closes</Text>
        </>
      )}
      {popup.kind === 'rounds' && lane && (() => {
        const r = roundsPopup(lane, snap.now, popup.station, tw);
        return (
          <>
            <Text bold wrap="truncate-end">{r.title}</Text>
            <LinesView lines={r.lines} scroll={popup.scroll} rows={inner - POPUP_FIXED_ROWS.rounds} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
            <Buttons popup={popup} />
          </>
        );
      })()}
      {popup.kind === 'confirm' && lane && (
        <>
          <Text bold color={theme.red} wrap="truncate-end">{popup.verb === 'clear' ? 'Clear' : popup.verb === 'stop-ingest' ? 'Stop' : popup.verb === 'lifecycle' ? `Mark ${popup.event ?? ''}:` : 'Close'} {lane.lane}?</Text>
          {confirmLines(popup.verb, tw, popup.questions ?? 0, popup.text ?? '').map((l, i) => <Text key={i} color={theme.grey}>{l}</Text>)}
          <Buttons popup={popup} />
        </>
      )}
      {popup.kind === 'pick' && lane && (
        <>
          <Text bold wrap="truncate-end">Which question of {lane.lane}?</Text>
          {popup.refs.map((ref, i) => (
            <Text key={refKey(ref)} wrap="truncate-end" inverse={i === popup.cursor} color={i === popup.cursor ? undefined : theme.red}>
              {i === popup.cursor ? '› ' : '  '}{ref.kind === 'question' ? `${ref.id}` : ref.kind === 'live' ? ref.node : '-'}: {questionTitle(lane, ref)}
            </Text>
          ))}
          <Buttons popup={popup} />
        </>
      )}
      {popup.kind === 'setup' && (
        <>
          <Text bold>Set up epics</Text>
          <LinesView lines={setupLines(tw)} scroll={popup.scroll} rows={space?.question ?? 1} keys={SCROLL_KEYS} />
          {popup.error
            ? <Text color={theme.red} wrap="truncate-end">✗ {popup.error}</Text>
            : <Text color={theme.grey} wrap="truncate-end">Goes to your orchestrator, which asks you before it makes them.</Text>}
          <DraftView popup={popup} width={tw} max={space?.draftMax ?? 1} {...(typing ? {typing} : {})} />
          <Buttons popup={popup} note={popup.sending ? 'sending … a failure brings it back' : ''} />
        </>
      )}
      {popup.kind === 'answer' && lane && (
        <>
          <Text bold wrap="truncate-end">Answer {lane.lane}</Text>
          <LinesView lines={answerLines(lane, popup.ref, tw)} scroll={popup.scroll} rows={space?.question ?? 1} keys={SCROLL_KEYS} hoverOpen={hoverLink} />
          {popup.error
            ? <Text color={theme.red} wrap="truncate-end">✗ {popup.error}</Text>
            : <Text color={theme.grey} wrap="truncate-end">Goes to {lane.owner}, which relays it.</Text>}
          {choiceRows.map((row, r) => (
            <Text key={`c${r}`} wrap="truncate-end">{row.map((b, i) => <Text key={i}>{i ? ' ' : ''}<ButtonText text={b.text} /></Text>)}</Text>
          ))}
          <DraftView popup={popup} width={tw} max={space?.draftMax ?? 1} {...(typing ? {typing} : {})} />
          <Buttons popup={popup} note={popup.sending ? 'sending … a failure brings it back' : ''} />
        </>
      )}
    </Box>
  );
}
