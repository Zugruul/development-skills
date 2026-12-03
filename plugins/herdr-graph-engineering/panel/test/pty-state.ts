// A scratch state folder for the panels that the PTY tests start: the remembered graph view and
// map layout (panel-ui.json, D7) are read from it, never from the user's own state folder.
import {mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

export const PTY_STATE = mkdtempSync(join(tmpdir(), 'pty-state-'));
