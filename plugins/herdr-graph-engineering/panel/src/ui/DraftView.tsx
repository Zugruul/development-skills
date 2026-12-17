// The text of a text box (the answer, [set up epics]): its rows with the cursor. It reads the typed text itself
// (state/screen-state.ts), so a key draws these rows and nothing else of the panel; the frame gate
// writes them to the terminal without an Ink frame (ui/frame-gate.ts).

import {Box, Text, type DOMElement} from 'ink';
import {useLayoutEffect, useRef, useSyncExternalStore} from 'react';
import {editorRows, editorWidth} from '../model/editor-cells.js';
import {graphemes} from '../model/editor.js';
import type {ScreenState} from '../state/screen-state.js';
import type {TextPopup} from '../state/update.js';
import {markLive} from './frame-gate.js';

interface Props {
  readonly popup: TextPopup;
  readonly typing?: ScreenState;
  /** The popup's text width, and the most rows this takes. */
  readonly width: number;
  readonly max: number;
}

const never = (): (() => void) => () => undefined;
const none = (): null => null;

export function DraftView({popup, typing, width, max}: Props) {
  const typed = useSyncExternalStore(typing?.subscribe ?? never, typing?.typed ?? none);
  const p = typed?.of === popup ? typed.popup : popup;
  const v = editorRows({text: p.draft, cursor: p.cursor ?? p.draft.length}, editorWidth(width), max);
  const box = useRef<DOMElement>(null);
  useLayoutEffect(() => { if (box.current) markLive(box.current); }, []);
  return (
    <Box ref={box} flexDirection="column">
      {v.rows.map((r, i) => {
        // hidden rows: … in place of the mark
        const mark = (i === 0 && v.above) || (i === v.rows.length - 1 && v.below) ? '… ' : i === 0 ? '› ' : '  ';
        if (i !== v.cursorRow) return <Text key={i}>{mark}{r.text}{' '}</Text>;
        const at = (p.cursor ?? p.draft.length) - r.from;
        const under = graphemes(r.text.slice(at))[0]?.segment ?? ' ';
        return <Text key={i}>{mark}{r.text.slice(0, at)}<Text inverse>{under}</Text>{r.text.slice(at + under.length)}</Text>;
      })}
    </Box>
  );
}
