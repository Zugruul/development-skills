import {Box} from 'ink';
import {memo} from 'react';
import {laneLook} from '../model/look-cells.js';
import {rowLaneKey} from '../model/row-model.js';
import {laneSignature} from '../model/derive.js';
import type {ClosedMarks, Row} from '../model/rows.js';
import type {PlacedButton} from '../model/approval-cells.js';
import {RowView, type RowMark} from './RowView.js';

interface Props {
  readonly rows: readonly Row[];
  readonly scroll: number;
  readonly height: number;
  readonly cursor: number;
  readonly width: number;
  /** The action mark of a row, by row id (title rows with a running or finished [x]). */
  readonly marks?: ReadonlyMap<string, RowMark>;
  /** Lane signatures at the last key press: a lane that differs shows •. */
  readonly seen?: ReadonlyMap<string, string> | null;
  /** The [start] text of each row that has one. */
  readonly starts?: ReadonlyMap<string, string>;
  /** The rows whose [start] does nothing now. */
  readonly startsOff?: ReadonlySet<string>;
  /** The button of the selected lane row (model/lane-action.ts), and whether it does nothing now. */
  readonly button?: string | undefined;
  readonly buttonOff?: boolean;
  /** The option buttons of each choices row (a plan approval question), with their columns. */
  readonly choices?: ReadonlyMap<string, readonly PlacedButton[]>;
  readonly hoverId?: string | null;
  /** The link under the mouse pointer: a port of a server's row shows its hover style. */
  readonly hoverLink?: string | null;
  /** The CLOSED buttons' marks (armed, … ✓ ✗). */
  readonly closed?: ClosedMarks;
  /** The note row whose [delete] was clicked: it shows [confirm deletion?]. */
  readonly noteArmed?: string | null;
  /** The Look as drawn (model/look-cells.ts lookKey): a change draws the lane rows again (spinner, pie). */
  readonly drawKey?: unknown;
}

/** The visible window of rows only: cost follows the pane height, not the lane count. */
export const ListView = memo(function ListView({rows, scroll, height, cursor, width, marks, seen, starts, startsOff, button, buttonOff = false, choices, hoverId = null, hoverLink = null, closed, noteArmed = null}: Props) {
  const window = rows.slice(scroll, scroll + height);
  // the selected lane (the cursor on its head or on one of its rows): the spinner turns on its head only
  const sel = rows[cursor];
  const selectedKey = sel ? rowLaneKey(sel) : null;
  return (
    <Box flexDirection="column" height={height} overflow="hidden">
      {window.map((row, i) => (
        // one terminal line per row, as the row model counts them: a long row is cut, never wrapped
        // into a second line that would push the rows under it out of place
        <Box key={row.id} height={1} flexShrink={0} overflow="hidden">
          <RowView row={row} selected={scroll + i === cursor} width={width} mark={marks?.get(row.id)} start={(scroll + i === cursor ? button : undefined) ?? starts?.get(row.id)} startOff={button && scroll + i === cursor ? buttonOff : startsOff?.has(row.id) === true} choices={choices?.get(row.id)} hovered={row.id === hoverId}
            closed={row.kind === 'more' || row.kind === 'closedbar' ? closed : undefined} noteArmed={row.id === noteArmed} hoverLink={row.kind === 'server' ? hoverLink : null}
            changed={row.kind === 'lane' && seen ? seen.get(row.key) !== laneSignature(row.lane) : false} look={row.kind === 'lane' ? laneLook(row.lane, row.key === selectedKey) : undefined} />
        </Box>
      ))}
    </Box>
  );
});
