// A scratch state folder for the panels that the PTY tests start: the remembered graph view and
// map layout (panel-ui.json, D7) are read from it, never from the user's own state folder. Its
// NEEDS YOU section starts open, as these tests walk its rows (test/pty-card.test.tsx starts folded).
import {mkdirSync, mkdtempSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

export const PTY_STATE = mkdtempSync(join(tmpdir(), 'pty-state-'));
mkdirSync(join(PTY_STATE, 'herdr-graph'), {recursive: true});
writeFileSync(join(PTY_STATE, 'herdr-graph', 'panel-ui.json'), '{"graph_view":"map","map_layout":"auto","needs_open":true}\n');

/** A scratch state folder with nothing saved: the NEEDS YOU section starts folded under the card. */
export const PTY_STATE_FOLDED = mkdtempSync(join(tmpdir(), 'pty-state-folded-'));
