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
}

/** The visible window of rows only: cost follows the pane height, not the lane count. */
export const ListView = memo(function ListView({rows, scroll, height, cursor, width}: Props) {
  const window = rows.slice(scroll, scroll + height);
  return (
    <Box flexDirection="column" height={height} overflow="hidden">
      {window.map((row, i) => (
        <RowView key={row.id} row={row} selected={scroll + i === cursor} width={width} />
      ))}
    </Box>
  );
});
