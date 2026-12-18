// The crash log: every uncaught exception and unhandled rejection of the panel (and the data pane)
// goes, with its full stack, to ~/.local/state/herdr-graph/panel-crash.log, so a monitor can send it.
// One entry: time, pid, copy version, mode, the last user action, then the stack. The file is capped
// at 256 KiB: past that it moves to panel-crash.log.1 and a new file starts.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {existsSync, mkdtempSync, readFileSync, statSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {Writable} from 'node:stream';
import {render, Text} from 'ink';
import {actionText, appendCrash, CLOSED_PANE_EXIT, CRASH_MAX, crashEntry, crashLogPath, guardClosedPane, installCrashLog, noteAction} from '../src/source/crash-log.js';

const child = process.env['CRASH_CHILD'];
if (child === 'eio' || child === 'eacces') {
  // F24: the pane closed, so the last frame Ink writes at unmount fails on the terminal. A fake
  // stdout: frames go through until the pane "closes", then every write fails with EIO (or EACCES,
  // a real error). CRASH_WRITES gets the count of writes that reached it after the close.
  installCrashLog({path: process.env['CRASH_PATH'] ?? '', version: '9.9.9', mode: 'data'});
  let closed = false;
  let after = 0;
  const out = new Writable({
    write(_chunk, _enc, cb) {
      if (!closed) { cb(); return; }
      after++;
      const code = child === 'eio' ? 'EIO' : 'EACCES';
      cb(Object.assign(new Error(`write ${code}`), {code, syscall: 'write'}));
    },
  });
  Object.assign(out, {columns: 80, rows: 24, isTTY: true});
  guardClosedPane(out);
  process.on('exit', () => { try { writeFileSync(process.env['CRASH_WRITES'] ?? '', String(after)); } catch { /* none */ } });
  const app = render(<Text>data pane</Text>, {stdout: out as unknown as NodeJS.WriteStream, patchConsole: false, exitOnCtrlC: false});
  setTimeout(() => { closed = true; app.unmount(); }, 50);
  setTimeout(() => process.exit(0), 2000);
} else if (child) {
  // the child half of the process tests: install the log, note an action, then fail as asked
  installCrashLog({path: process.env['CRASH_PATH'] ?? '', version: '9.9.9', mode: 'panel'});
  noteAction('click lane needs-x-click');
  setTimeout(() => {
    if (child === 'throw') throw new TypeError("Cannot read properties of undefined (reading 'mark')");
    void Promise.reject(new Error('a rejected promise nobody caught'));
  }, 5);
  setTimeout(() => process.exit(0), 2000);
} else {
  const dir = (): string => mkdtempSync(join(tmpdir(), 'crash-log-'));

  test('crashLogPath: XDG_STATE_HOME, else ~/.local/state, then herdr-graph/panel-crash.log', () => {
    assert.equal(crashLogPath({XDG_STATE_HOME: '/s'}, '/h'), '/s/herdr-graph/panel-crash.log');
    assert.equal(crashLogPath({}, '/h'), '/h/.local/state/herdr-graph/panel-crash.log');
  });

  test('an entry holds the time, pid, version, mode, last action and the full stack', () => {
    const err = new TypeError('boom');
    const e = crashEntry({kind: 'uncaughtException', error: err, at: '2026-12-06T21:33:00.000Z', pid: 42, version: '0.102.2', mode: 'data', action: 'click lane needs-x-click'});
    assert.match(e, /^=== 2026-12-06T21:33:00.000Z uncaughtException pid 42 version 0\.102\.2 mode data$/m);
    assert.match(e, /^last action: click lane needs-x-click$/m);
    assert.match(e, /TypeError: boom\n\s+at /, 'the stack, not only the message');
    const plain = crashEntry({kind: 'unhandledRejection', error: 'a string', at: 't', pid: 1, version: '', mode: 'panel', action: ''});
    assert.match(plain, /version \? mode panel/);
    assert.match(plain, /last action: none/);
    assert.match(plain, /a string/);
  });

  test('appendCrash appends, creates the folder, and past the cap moves the file to .1', () => {
    const path = join(dir(), 'herdr-graph', 'panel-crash.log');
    appendCrash(path, 'one\n', 20);
    appendCrash(path, 'two\n', 20);
    assert.equal(readFileSync(path, 'utf8'), 'one\ntwo\n');
    appendCrash(path, 'a longer third entry\n', 20);
    assert.equal(readFileSync(`${path}.1`, 'utf8'), 'one\ntwo\n', 'the old file moved to .1');
    assert.equal(readFileSync(path, 'utf8'), 'a longer third entry\n');
    assert.equal(CRASH_MAX, 256 * 1024);
  });

  test('appendCrash never throws (a path it cannot write)', () => {
    const file = join(dir(), 'a-file');
    writeFileSync(file, 'x');
    assert.doesNotThrow(() => appendCrash(join(file, 'under-a-file.log'), 'x\n'));
  });

  test('actionText: the intent and the lane of the cursor row', () => {
    assert.equal(actionText({type: 'click', line: 3, col: 4}, 'L/r/app#needs-x-click'), 'click lane needs-x-click');
    assert.equal(actionText({type: 'activate'}, 'L/r/app#lane-a\u001ft1'), 'activate lane lane-a');
    assert.equal(actionText({type: 'refresh'}, 'Ograph:1'), 'refresh');
    assert.equal(actionText({type: 'refresh'}, null), 'refresh');
  });

  const BUNDLE = fileURLToPath(import.meta.url);
  test('F24: a write EIO at unmount (a closed pane) exits 129, logs nothing, and no frame follows it', () => {
    const path = join(dir(), 'panel-crash.log');
    const status = join(dir(), 'status');
    const writes = join(dir(), 'writes');
    const r = spawnSync(process.execPath, [BUNDLE], {env: {...process.env, CRASH_CHILD: 'eio', CRASH_PATH: path, CRASH_WRITES: writes, HERDR_GRAPH_PANEL_STATUS: status}, encoding: 'utf8', timeout: 10_000});
    assert.equal(r.status, CLOSED_PANE_EXIT, `exit 129, a closed pane (stderr: ${r.stderr})`);
    assert.equal(CLOSED_PANE_EXIT, 129);
    assert.equal(readFileSync(status, 'utf8').trim(), '129', 'panel-ink.sh logs no crash for 129');
    assert.ok(!existsSync(path), 'no crash entry');
    assert.equal(readFileSync(writes, 'utf8'), '1', 'only the failed write: no Ink frame after it');
    assert.doesNotMatch(r.stderr, /EIO/);
  });

  test('F24: another stdout error (EACCES) is still a crash: logged, exit 1', () => {
    const path = join(dir(), 'panel-crash.log');
    const status = join(dir(), 'status');
    const r = spawnSync(process.execPath, [BUNDLE], {env: {...process.env, CRASH_CHILD: 'eacces', CRASH_PATH: path, CRASH_WRITES: join(dir(), 'w'), HERDR_GRAPH_PANEL_STATUS: status}, encoding: 'utf8', timeout: 10_000});
    assert.equal(r.status, 1, `exit 1 (stderr: ${r.stderr})`);
    assert.match(readFileSync(path, 'utf8'), /uncaughtException pid \d+ version 9\.9\.9 mode data\n[^\n]*\nError: write EACCES/);
    assert.equal(readFileSync(status, 'utf8').trim(), '1');
  });

  test('guardClosedPane: EPIPE is a closed pane too', () => {
    const out = new Writable({write(_c, _e, cb) { cb(); }});
    let code = -1;
    guardClosedPane(out, (c) => { code = c; });
    out.emit('error', Object.assign(new Error('write EPIPE'), {code: 'EPIPE'}));
    assert.equal(code, 129);
    assert.equal(out.write('frame'), true, 'later writes are dropped');
  });

  for (const how of ['throw', 'reject'] as const) {
    test(`a process with the log installed: an uncaught ${how === 'throw' ? 'exception' : 'rejection'} is logged with its stack, printed, and exits 1`, () => {
      const path = join(dir(), 'panel-crash.log');
      const status = join(dir(), 'status');
      const r = spawnSync(process.execPath, [BUNDLE], {env: {...process.env, CRASH_CHILD: how, CRASH_PATH: path, HERDR_GRAPH_PANEL_STATUS: status}, encoding: 'utf8', timeout: 10_000});
      assert.equal(r.status, 1, `exit 1 (stderr: ${r.stderr})`);
      const log = readFileSync(path, 'utf8');
      assert.match(log, how === 'throw' ? /uncaughtException pid \d+ version 9\.9\.9 mode panel/ : /unhandledRejection pid \d+ version 9\.9\.9 mode panel/);
      assert.match(log, /last action: click lane needs-x-click/);
      assert.match(log, how === 'throw' ? /TypeError: Cannot read properties of undefined \(reading 'mark'\)\n\s+at / : /Error: a rejected promise nobody caught\n\s+at /);
      assert.match(r.stderr, how === 'throw' ? /reading 'mark'/ : /nobody caught/, 'the stack still goes to stderr');
      assert.equal(readFileSync(status, 'utf8').trim(), '1', 'the exit status for panel-ink.sh');
      assert.ok(statSync(path).size < CRASH_MAX);
      assert.ok(!existsSync(`${path}.1`));
    });
  }
}
