import {Text} from 'ink';
import {buttonTone} from '../model/button-state.js';
import {buttonColor, buttonFill, theme} from './theme.js';

/** The filled green [start] (theme startBg/startFg), bold; a failure shows it red; grey without a fill while it does nothing. With NO_COLOR: bold text. */
export function StartButton({text, off = false}: {readonly text: string; readonly off?: boolean}) {
  const tone = buttonTone(text, off, true);
  return <Text bold={tone !== 'off'} backgroundColor={text.endsWith('✗]') && tone !== 'off' ? theme.red : buttonFill[tone]} color={buttonColor[tone]}>{text}</Text>;
}
