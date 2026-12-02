import {Box} from 'ink';
import {memo} from 'react';
import type {Row} from '../model/rows.js';
import {RowView} from './RowView.js';

interface Props {
  readonly rows: readonly Row[];
  readonly scroll: number;
  readonly height: number;
  readonly cursor: number;
  readonly width: number;
  readonly hoverId?: string | null;
}

/** The visible window of rows only: cost follows the pane height, not the lane count. */
export const ListView = memo(function ListView({rows, scroll, height, cursor, width, hoverId = null}: Props) {
  const window = rows.slice(scroll, scroll + height);
  return (
    <Box flexDirection="column" height={height} overflow="hidden">
      {window.map((row, i) => (
        // one terminal line per row, as the row model counts them: a long row is cut, never wrapped
        // into a second line that would push the rows under it out of place
        <Box key={row.id} height={1} flexShrink={0} overflow="hidden">
          <RowView row={row} selected={scroll + i === cursor} width={width} hovered={row.id === hoverId} />
        </Box>
      ))}
    </Box>
  );
});
