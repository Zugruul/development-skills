import {Box, Text} from 'ink';
import {Fragment} from 'react';
import {terminalLine, terminalsHeadLine, type TerminalRow} from '../model/terminals-cells.js';
import type {Row} from '../model/row-model.js';
import {ButtonText} from './ButtonText.js';
import {SegText} from './LinesView.js';
import {theme} from './theme.js';

/** "TERMINALS (3)      1 running · 1 failed · 1 done". */
export function TerminalsHead({row, width}: {readonly row: Extract<Row, {kind: 'terminalshead'}>; readonly width: number}) {
  return <Text wrap="truncate-end">{terminalsHeadLine(row, width).map((s, i) => <SegText key={i} s={s} />)}</Text>;
}

/** A terminal of the list: its mark, its title, its state and its buttons (model/terminals-cells.ts terminalLine). */
export function TerminalLine({row, selected, width, armed}: {readonly row: TerminalRow; readonly selected: boolean; readonly width: number; readonly armed: boolean}) {
  const {line, buttons} = terminalLine(row, selected, width, armed);
  return (
    <Box width={width} backgroundColor={selected ? theme.selectBg : undefined}>
      <Text wrap="truncate-end">{line.map((s, i) => <SegText key={i} s={s} />)}</Text>
      {buttons.map((b) => <Fragment key={b.act}><Text> </Text><ButtonText text={b.text} /></Fragment>)}
    </Box>
  );
}
