import {Text} from 'ink';
import {buttonTone} from '../model/button-state.js';
import {buttonColor, buttonFill} from './theme.js';

/** A button in the one style of the panel (model/button-state.ts): blue works, grey does nothing now, an armed [confirm?] is filled red. `text` can be a piece of the button `of`, with a `color` of its own while the button works (the number of a pull request). */
export function ButtonText({text, of = text, off = false, bold, color}: {readonly text: string; readonly of?: string; readonly off?: boolean; readonly bold?: boolean; readonly color?: string | undefined}) {
  const tone = buttonTone(of, off);
  return <Text bold={bold || tone === 'confirm'} backgroundColor={buttonFill[tone]} color={(tone === 'on' ? color : undefined) ?? buttonColor[tone]}>{text}</Text>;
}
