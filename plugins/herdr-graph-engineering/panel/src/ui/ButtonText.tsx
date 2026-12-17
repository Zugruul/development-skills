import {Text} from 'ink';
import {buttonTone} from '../model/button-state.js';
import {buttonColor, buttonFill} from './theme.js';

/** A button in the one style of the panel (model/button-state.ts): blue works, grey does nothing now, an armed [confirm?] is filled red. */
export function ButtonText({text, off = false, bold}: {readonly text: string; readonly off?: boolean; readonly bold?: boolean}) {
  const tone = buttonTone(text, off);
  return <Text bold={bold || tone === 'confirm'} backgroundColor={buttonFill[tone]} color={buttonColor[tone]}>{text}</Text>;
}
