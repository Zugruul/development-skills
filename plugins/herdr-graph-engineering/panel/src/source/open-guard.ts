// The one guard of the panel before anything opens on the user's screen (openUrl and openFiles in
// effects.ts). The scripts have the same guard in bash: open_guard in scripts/src/common.sh.
//
// 1. The panel runs for the user: panel-ink.sh started this process, as the command of a live pane.
//    - HERDR_GRAPH_PANEL_PID is this process: panel-ink.sh exports its own pid and exec keeps it.
//    - The running Herdr server says that the first process of this pane is this process
//      (pane process-info, shell_pid). A popup has no pane id in Herdr 0.9.5: there the parent of
//      this process is the server itself.
//    Why this is enough: an agent's shell in a live pane has the pane id and the socket in its
//    environment, and each program it starts inherits them. But such a program is a new process: its
//    pid is never the launcher's pid, never the first process of the pane, and its parent is a shell.
// 2. The limit: the same target not twice in 2 s, and at most 3 in 10 s. One call is one click or key.

import {basename} from 'node:path';

export const NOT_IN_HERDR = 'not opened: this panel does not run in Herdr';
export const SAME_AGAIN = 'not opened: it was opened less than 2 s ago';
export const TOO_MANY = 'not opened: 3 were opened in the last 10 s; wait and try again';

export interface OpenGuardOptions {
  readonly env: NodeJS.ProcessEnv;
  /** Runs a command without a shell; its exit code and output. */
  readonly run: (cmd: string, args: readonly string[]) => Promise<{code: number; out: string}>;
  readonly herdr: (args: readonly string[]) => Promise<{code: number; out: string}>;
  /** The clock of the limit, in ms. */
  readonly now?: () => number;
}

/** True when panel-ink.sh started this process in a live pane (or popup) of a running Herdr server. */
async function runsForUser({env, run, herdr}: OpenGuardOptions): Promise<boolean> {
  const me = String(process.pid);
  if (env['HERDR_GRAPH_PANEL_PID'] !== me) return false;
  const pane = env['HERDR_PANE_ID'];
  if (pane) {
    const {code, out} = await herdr(['pane', 'process-info', '--pane', pane]);
    return code === 0 && /"shell_pid"\s*:\s*(\d+)/.exec(out)?.[1] === me;
  }
  if (!env['HERDR_PLUGIN_ENTRYPOINT_ID']) return false;
  const {code, out} = await run('ps', ['-o', 'comm=', '-p', String(process.ppid)]);
  return code === 0 && basename(out.trim()) === 'herdr';
}

/** The guard: '' when the target may open now (it then counts for the limit), else the footer line. */
export function openGuard(opt: OpenGuardOptions): (target: string) => Promise<string> {
  const now = opt.now ?? (() => performance.now());
  let opened: {at: number; target: string}[] = [];
  return async (target) => {
    if (!(await runsForUser(opt))) return NOT_IN_HERDR;
    const at = now();
    opened = opened.filter((o) => at - o.at < 10_000);
    if (opened.some((o) => o.target === target && at - o.at < 2000)) return SAME_AGAIN;
    if (opened.length >= 3) return TOO_MANY;
    opened.push({at, target});
    return '';
  };
}
