import {Text} from 'ink';
import {theme} from './theme.js';

/** The filled green [start] (theme startBg/startFg), bold; a failure shows it red. With NO_COLOR: bold text. */
export function StartButton({text}: {readonly text: string}) {
  return <Text bold backgroundColor={text.endsWith('✗]') ? theme.red : theme.startBg} color={theme.startFg}>{text}</Text>;
}
