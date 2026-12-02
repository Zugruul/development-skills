import {Text} from 'ink';
import {theme} from './theme.js';

/** The filled green [start] (theme startBg/startFg); a failure shows it red. */
export function StartButton({text}: {readonly text: string}) {
  return <Text backgroundColor={text.endsWith('✗]') ? theme.red : theme.startBg} color={theme.startFg}>{text}</Text>;
}
