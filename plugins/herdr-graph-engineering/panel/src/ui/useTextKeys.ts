// The keys of the text boxes (the answer, the filters), read from the input itself (input/text-keys.ts)
// while one is open. Ink's useInput gets every event too: it asks `took` and leaves those to this.
// Call it before useInput, so that it sees each event first.

import {useStdin, useStdout} from 'ink';
import {useEffect, useMemo, useRef, type RefObject} from 'react';
import {createTextKeys, PASTE_OFF, PASTE_ON, type TextIntent} from '../input/text-keys.js';

export interface TextInput {
  /** The last input event went to the text box. */
  readonly took: RefObject<boolean>;
  /** Text that came in the same event as the key that opened the box. */
  readonly feed: (text: string) => void;
}

/** typing: a text box is open now; open: the same as drawn (the paste marks are on while it is). */
export function useTextKeys(typing: () => boolean, open: boolean, apply: (intent: TextIntent) => void): TextInput {
  const {internal_eventEmitter: events, isRawModeSupported} = useStdin();
  const {stdout} = useStdout();
  const now = useRef({typing, apply});
  now.current = {typing, apply};
  const took = useRef(false);
  const keys = useMemo(() => createTextKeys((i) => now.current.apply(i)), []);
  useEffect(() => {
    const onInput = (chunk: string): void => {
      took.current = now.current.typing();
      if (took.current) keys.feed(String(chunk)); else keys.reset();
    };
    events.on('input', onInput);
    return () => { events.off('input', onInput); keys.reset(); };
  }, [events, keys]);
  useEffect(() => {
    if (!open || !stdout.isTTY || isRawModeSupported !== true) return undefined;
    stdout.write(PASTE_ON);
    return () => { stdout.write(PASTE_OFF); };
  }, [open, stdout, isRawModeSupported]);
  return useMemo(() => ({took, feed: (text) => keys.feed(text)}), [keys]);
}
