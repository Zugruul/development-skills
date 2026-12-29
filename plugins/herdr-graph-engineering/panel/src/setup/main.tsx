// Entry of the guided set-up: node dist/setup.mjs MODE. scripts/setup.sh is the only caller.
//   check                       the definition on standard input: OK, or one line a fault: PLACE TAB SENTENCE (exit 1)
//   trial COLUMNS ROWS [STEP[:TO]]   the definition on standard input: the text screens of a trial
//   screen FOLDER CWD SCRIPT [trial | STEP:STATE:CODE]   the interactive screen: FOLDER has definition.json, and gets the values and
//                               result.json; CWD: where the checks run; SCRIPT: setup.sh, which opens the addresses
//                               STEP:STATE:CODE: how the command of that step ended (terminal.sh)
// Exit codes of screen: 0 it ended (result.json says how), 20 the command step "run" of result.json is to open now, 3 it could not start (why on standard output), 70 a fault.

import '../platform/install-node.js'; // first
import {render} from 'ink';
import {closeSync, openSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {readDefinition, type Definition, type Fault} from './definition.js';
import {App} from './App.js';
import {envAdd, envFault, placeFault, readSaved, saveWhole} from './files.js';
import {InputReader, PART_MS} from './input.js';
import {copyText, openUrl, runCheck, stopChecks} from './programs.js';
import {Setup, type Ports} from './setup.js';
import {standIns, trial} from './trial.js';

const [mode, ...args] = process.argv.slice(2);
/** Keys count only after this long without one: the focus can come here while the user types in the chat. */
const QUIET_MS = 700;
/** The exit code that gives this pane to the plain program of a command step. */
const HAND_OVER = 20;

function definition(text: string): Definition {
  let raw: unknown;
  try { raw = JSON.parse(text); } catch { return refuse([{at: '.', say: 'the definition cannot be read as JSON or YAML'}]); }
  const r = readDefinition(raw);
  return r.ok ? r.def : refuse(r.faults);
}
function refuse(faults: readonly Fault[]): never {
  // the texts of the definition are cleaned, so a sentence is one line
  writeFileSync(1, faults.map((f) => `${f.at.replace(/^\.\./, '.')}\t${f.say}\n`).join(''));
  process.exit(1);
}

if (mode === 'check') {
  const def = definition(readFileSync(0, 'utf8'));
  const places: Fault[] = [];
  const v = def.values_file ? placeFault(def.values_file) : '';
  if (v) places.push({at: '.values_file', say: v});
  const e = def.env_file ? envFault(def.env_file) : '';
  if (e) places.push({at: '.env_file', say: `the env file cannot be used. ${e}`});
  if (places.length) refuse(places);
  writeFileSync(1, `OK\t${def.id}\t${def.steps.length}\t${def.title}\n`);
} else if (mode === 'trial') {
  const def = definition(readFileSync(0, 'utf8'));
  const [step, to] = (args[2] ?? '').split(':').map(Number);
  const r = await trial(def, {columns: Number(args[0]) || 100, rows: Number(args[1]) || 30, ...(step ? {bad: {step, ...(to ? {to} : {})}} : {})});
  writeFileSync(1, `${r.lines.join('\n')}\n`);
  process.exitCode = r.ok ? 0 : 1;
} else if (mode === 'screen') {
  await run(args[0] ?? '', args[1] ?? '', args[2] ?? '', args[3] ?? '');
} else {
  writeFileSync(2, 'setup.mjs: scripts/setup.sh starts this program\n');
  process.exitCode = 2;
}

async function run(folder: string, cwd: string, script: string, how: string): Promise<void> {
  const isTrial = how === 'trial';
  const cannot = (why: string): never => { writeFileSync(1, `${why}\n`); process.exit(3); };
  if (!process.stdin.isTTY || !process.stdout.isTTY) cannot('This screen needs a real terminal.');
  const def = definition(readFileSync(join(folder, 'definition.json'), 'utf8'));
  const valuesFile = def.values_file ?? join(folder, 'values.json');
  const place = isTrial ? '' : placeFault(valuesFile);
  if (place) cannot(`${place}.`);
  const read = isTrial ? {ok: true as const} : readSaved(valuesFile);
  if (!read.ok) return cannot(`The saved values cannot be read, and they are not written over. Move this file away, then start again: ${valuesFile}`);
  // one screen for one file of values
  const lock = join(folder, 'screen.lock');
  if (!isTrial && !takeLock(lock)) cannot('This set-up is open in another pane.');

  const results = join(folder, 'result.json');
  const names = Object.fromEntries(def.steps.flatMap((s) => (s.field ? [[s.field.id, s.field.env ?? `SETUP_${s.field.id.toUpperCase()}`]] : [])));
  const write = (): void => { if (!isTrial) saveWhole(results, setup.result()); };
  let leave: (code: number) => void = () => {};
  const ended = new Promise<number>((r) => { leave = r; });
  const ports: Ports = isTrial ? standIns(def, () => {}, () => leave(0)) : {
    save: (s) => { const no = saveWhole(valuesFile, s); if (!no) queueMicrotask(write); return no; },
    check: (c, values) => runCheck(c, values, {cwd, names}),
    open: (url) => openUrl(script, def.id, url),
    copy: (text) => copyText(text),
    envFault,
    envAdd: (path, pairs) => envAdd(path, def.title, pairs, new Date()),
    hand: () => { leave(HAND_OVER); return null; },
    end: () => leave(0),
    valuesFile,
  };
  const setup = new Setup(isTrial ? {...def, note: 'TRIAL: nothing opens and nothing is saved'} : def, ports, 'saved' in read ? read.saved : undefined);

  const e = /^(\d{1,2}):([a-z]+):(\d{1,3})?$/.exec(how);
  if (e) setup.ran({step: Number(e[1]), state: e[2] ?? '', code: e[3] ? Number(e[3]) : null});

  const out = process.stdout;
  let open = false;
  const restore = (): void => {
    if (!open) return;
    open = false;
    try { process.stdin.setRawMode(false); } catch { /* the terminal is gone */ }
    // marks of a paste off, the colours as before, the cursor back, the screen of before
    try { out.write('\u001b[?2004l\u001b[0m\u001b[?25h\u001b[?1049l'); } catch { /* the same */ }
  };
  const close = (code: number): never => {
    restore();
    stopChecks();
    if (!isTrial) rmSync(lock, {force: true});
    process.exit(code);
  };
  // a fault is told with no text of its own: it can hold a value
  const crash = (): void => { try { setup.stop(); write(); } catch { /* the last result stays */ } close(70); };
  process.on('uncaughtException', crash);
  process.on('unhandledRejection', crash);
  for (const s of ['SIGHUP', 'SIGTERM', 'SIGINT'] as const) process.on(s, () => { setup.stop(); });
  process.stdin.on('end', () => { setup.stop(); });
  process.stdin.on('error', () => { setup.stop(); });
  out.on('error', () => { setup.stop(); });

  write();
  // a screen of its own, so that nothing of it stays in the scrollback; a fixed title; the marks of a paste
  open = true;
  out.write('\u001b[?1049h\u001b[H\u001b]0;guided set-up\u0007\u001b[?2004h');
  process.stdin.setEncoding('utf8');
  process.stdin.setRawMode(true);
  const app = render(<App setup={setup} />, {exitOnCtrlC: false, patchConsole: false, incrementalRendering: false, maxFps: 60});

  const reader = new InputReader((e) => setup.feed(e));
  let ready = false;
  let quiet = setTimeout(() => { ready = true; }, QUIET_MS);
  let wait: NodeJS.Timeout | undefined;
  process.stdin.on('data', (chunk: string) => {
    if (!ready) {
      if (chunk.includes('\u0003')) { setup.stop(); return; }
      clearTimeout(quiet);
      quiet = setTimeout(() => { ready = true; }, QUIET_MS);
      return;
    }
    clearTimeout(wait);
    reader.feed(chunk, performance.now());
    if (reader.waits) wait = setTimeout(() => reader.flush(), PART_MS);
  });
  const code = await ended;
  app.unmount();
  write();
  close(code);
}

/** The lock holds the number of its program; one whose program is gone is taken over. */
function takeLock(path: string): boolean {
  for (let k = 0; k < 2; k++) {
    try { const fd = openSync(path, 'wx', 0o600); writeFileSync(fd, `${process.pid}\n`); closeSync(fd); return true; } catch { /* it is there */ }
    try {
      const pid = Number(readFileSync(path, 'utf8'));
      if (pid > 0) { process.kill(pid, 0); return false; }
    } catch (e) { if ((e as NodeJS.ErrnoException).code === 'EPERM') return false; }
    rmSync(path, {force: true});
  }
  return false;
}
