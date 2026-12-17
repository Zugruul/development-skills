// A faked live pane for the tests of the openers: the environment that panel-ink.sh gives the panel, and a
// Herdr answer that names this process as the first one of the pane (source/open-guard.ts).
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';

/** Writes hx.sh in `scripts` (other calls go to `hx`, when given); returns the variables of the pane. */
export function livePane(scripts: string, hx = ''): NodeJS.ProcessEnv {
  writeFileSync(join(scripts, 'hx.sh'), [
    '#!/usr/bin/env bash',
    `[ "$*" != "pane process-info --pane w1:p9" ] || { echo '{"result":{"process_info":{"pane_id":"w1:p9","shell_pid":${process.pid}}}}'; exit 0; }`,
    hx ? `exec bash "${hx}" "$@"` : 'exit 1',
    '',
  ].join('\n'));
  return {HERDR_PANE_ID: 'w1:p9', HERDR_GRAPH_PANEL_PID: String(process.pid)};
}
