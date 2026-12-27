// The programs that a guided set-up starts: a check, the clipboard and the browser. None starts through a shell.
// A value goes only to a check, by its standard input or its environment, never as an argument; its output is
// read as one answer and never shown.

import {spawn, type ChildProcess} from 'node:child_process';
import type {Check} from './definition.js';
import type {Answer} from './setup.js';

const MAX_OUT = 65_536;
const running = new Set<ChildProcess>();
const stop = (c: ChildProcess): void => { try { if (c.pid) process.kill(-c.pid, 'SIGKILL'); } catch { /* it ended */ } };
/** Stops each check that still runs, with the programs that it started. */
export function stopChecks(): void { for (const c of running) stop(c); }

/** The last line of the output, when it is an answer. */
function read(out: string): Answer | null {
  try {
    const x = JSON.parse(out.trim().split('\n').at(-1) ?? '') as Record<string, unknown> | null;
    if (typeof x !== 'object' || x === null || typeof x['ok'] !== 'boolean') return null;
    const step = x['step'];
    return {ok: x['ok'], say: typeof x['say'] === 'string' ? x['say'] : '', ...(typeof step === 'string' || typeof step === 'number' ? {step} : {})};
  } catch { return null; }
}

/** names: the variable of each field, for a check that gets the values by its environment. */
export function runCheck(c: Check, values: Record<string, string>, opt: {readonly cwd: string; readonly names: Record<string, string>}): Promise<Answer> {
  return new Promise((resolve) => {
    const bad = (say: string): void => resolve({ok: false, say});
    const [program, ...args] = c.run;
    const env = {...process.env};
    if (c.give === 'env') for (const [k, v] of Object.entries(values)) env[opt.names[k] ?? k] = v;
    let child: ChildProcess;
    // detached: a session of its own, so it has no terminal and can ask nobody for a password
    try { child = spawn(program ?? '', args, {cwd: opt.cwd, env, detached: true, stdio: ['pipe', 'pipe', 'ignore']}); } catch { bad('The check could not start.'); return; }
    running.add(child);
    let out = '';
    // a program that left the group can hold the output open: the answer does not wait for its end
    const timer = setTimeout(() => {
      stop(child);
      child.stdout?.destroy();
      end(() => bad(`The check gave no answer in ${c.seconds} ${c.seconds === 1 ? 'second' : 'seconds'}. Look at the internet connection, then check again.`));
    }, c.seconds * 1000);
    const end = (f: () => void): void => { clearTimeout(timer); running.delete(child); f(); };
    child.on('error', () => end(() => bad('The check could not start: its program is not there, or it may not run.')));
    child.stdout?.setEncoding('utf8');
    child.stdout?.on('data', (d: string) => { out = (out + d).slice(-MAX_OUT); });
    child.stdin?.on('error', () => undefined); // a check that does not read its input
    child.stdin?.end(c.give === 'stdin' ? `${JSON.stringify(values)}\n` : '');
    child.on('close', (code) => end(() => {
      const a = code === 0 ? read(out) : null;
      if (a) resolve(a); else bad(`The check gave no answer that can be read (exit code ${code ?? 'none'}). Check again. If this comes again, tell it in the chat.`);
    }));
  });
}

/** Windows, also when WSL does not add its folders to PATH; macOS; Wayland; X11. */
const CLIPBOARDS = ['clip.exe', '/mnt/c/Windows/System32/clip.exe', 'pbcopy', 'wl-copy', 'xclip'];
/** Gives the text to the first clipboard program that takes it. */
export async function copyText(text: string, env: NodeJS.ProcessEnv = process.env, programs: readonly string[] = CLIPBOARDS): Promise<boolean> {
  for (const p of programs) {
    // under the tests only a stub on PATH
    if (p.startsWith('/') && env['HERDR_GRAPH_TEST_RUN']) continue;
    // clip.exe reads other letters than ASCII only as UTF-16
    // eslint-disable-next-line no-control-regex
    const input = p.endsWith('clip.exe') && /[^\u0000-\u007f]/.test(text) ? Buffer.from(text, 'utf16le') : Buffer.from(text, 'utf8');
    if (await feed(p, p === 'xclip' ? ['-selection', 'clipboard'] : [], input, env) === 0) return true;
  }
  return false;
}
/** Runs a program with a text on its standard input; its exit code, or -1. said: gets its output and its faults. */
function feed(program: string, args: readonly string[], input: Buffer, env: NodeJS.ProcessEnv, said?: (out: string) => void): Promise<number> {
  return new Promise((resolve) => {
    const child = spawn(program, args, {env, stdio: ['pipe', said ? 'pipe' : 'ignore', said ? 'pipe' : 'ignore']});
    const timer = setTimeout(() => { child.kill(); resolve(-1); }, said ? 15_000 : 3000);
    let out = '';
    for (const s of [child.stdout, child.stderr]) s?.on('data', (d: Buffer) => { out = (out + d.toString()).slice(-2000); });
    child.on('error', () => { clearTimeout(timer); resolve(-1); });
    child.on(said ? 'close' : 'exit', (code) => { clearTimeout(timer); said?.(out); resolve(code ?? -1); });
    child.stdin?.on('error', () => undefined);
    child.stdin?.end(input);
  });
}
/** setup.sh open-url: the settings of the user, the limit and the browser are its work. '' or why not. */
export async function openUrl(script: string, id: string, url: string): Promise<string> {
  let out = '';
  const code = await feed('bash', [script, 'open-url', '--id', id], Buffer.from(url), process.env, (o) => { out = o; });
  return code === 0 ? '' : /^NOT OPENED: (.+)$/m.exec(out)?.[1] ?? 'no browser was found';
}
