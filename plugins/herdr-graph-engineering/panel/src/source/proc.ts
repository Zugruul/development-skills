// F16: the panel runs a script in a process group of its own (detached: true), and past its time
// limit it stops the whole group, TERM then KILL 2 s later. Node's own timeout option sends its
// signal to the script alone, and the script's children (jq, yq, a lane.sh) could outlive it.
// A group still running when the panel exits gets TERM.
import {spawn, type ChildProcess} from 'node:child_process';

export interface GroupResult {
  /** The exit code; 127 when the command could not start; 1 when a signal ended it. */
  code: number;
  out: string;
  err: string;
  /** stdout and stderr in the order they came. */
  all: string;
  timedOut: boolean;
  /** More output than maxBuffer: the group was stopped. */
  overflow: boolean;
}

export interface GroupOptions {
  env?: NodeJS.ProcessEnv;
  timeoutMs: number;
  /** Bytes of stdout and stderr together; past it the group is stopped (default: no limit). */
  maxBuffer?: number;
}

const live = new Set<number>();
let exitHooked = false;

/** Sends a signal to a process group, else to the process alone; a gone one is no error. */
export function killGroup(pid: number, sig: NodeJS.Signals): void {
  try {
    process.kill(-pid, sig);
  } catch {
    try { process.kill(pid, sig); } catch { /* gone */ }
  }
}

function hookExit(): void {
  if (exitHooked) return;
  exitHooked = true;
  process.on('exit', () => {
    for (const pid of live) killGroup(pid, 'SIGTERM');
  });
}

/** Runs a command without a shell, in a process group of its own, for at most timeoutMs. */
export function runGroup(cmd: string, args: readonly string[], opt: GroupOptions): Promise<GroupResult> {
  return new Promise((resolve) => {
    let out = '';
    let err = '';
    let all = '';
    let timedOut = false;
    let overflow = false;
    let done = false;
    let child: ChildProcess;
    const stop = (pid: number | undefined): void => {
      if (pid === undefined) return;
      killGroup(pid, 'SIGTERM');
      setTimeout(() => killGroup(pid, 'SIGKILL'), 2000).unref();
    };
    try {
      child = spawn(cmd, args, {env: opt.env, stdio: ['ignore', 'pipe', 'pipe'], detached: true});
    } catch (e) {
      resolve({code: 127, out: '', err: String(e), all: String(e), timedOut: false, overflow: false});
      return;
    }
    const pid = child.pid;
    if (pid !== undefined) {
      live.add(pid);
      hookExit();
    }
    const timer = setTimeout(() => {
      timedOut = true;
      stop(pid);
    }, opt.timeoutMs);
    const take = (d: Buffer, toOut: boolean): void => {
      const s = d.toString();
      if (toOut) out += s; else err += s;
      all += s;
      if (opt.maxBuffer !== undefined && !overflow && out.length + err.length > opt.maxBuffer) {
        overflow = true;
        stop(pid);
      }
    };
    child.stdout?.on('data', (d: Buffer) => take(d, true));
    child.stderr?.on('data', (d: Buffer) => take(d, false));
    const finish = (code: number, message?: string): void => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      if (pid !== undefined) live.delete(pid);
      if (message !== undefined) {
        err += message;
        all += message;
      }
      resolve({code, out, err, all, timedOut, overflow});
    };
    child.on('error', (e) => finish(127, e.message));
    child.on('close', (code) => finish(code ?? 1));
  });
}
