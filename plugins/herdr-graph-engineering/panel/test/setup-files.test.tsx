// The files and programs of a guided set-up (src/setup/files.ts, programs.ts), in a scratch folder: the file of
// the values, the env file of a project, the checks, the browser and the clipboard. All values are invented.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, statSync, symlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {envAdd, envFault, envValue, placeFault, readSaved, saveWhole} from '../src/setup/files.js';
import {copyText, openUrl, runCheck} from '../src/setup/programs.js';
import {SECRET} from './setup-fixture.js';

const T = realpathSync(mkdtempSync(join(tmpdir(), 'setup-files-')));
after(() => rmSync(T, {recursive: true, force: true}));
const dir = (name: string): string => { const d = join(T, name); mkdirSync(d, {recursive: true}); return d; };
const mode = (f: string): number => statSync(f).mode & 0o777;
const git = (d: string, ...a: string[]): void => { execFileSync('git', ['-C', d, '-c', 'user.name=t', '-c', 'user.email=t@t', ...a], {stdio: 'ignore'}); };
const repo = (name: string, ignore = '.env*\n'): string => { const d = dir(name); git(d, 'init', '-q', '-b', 'main'); writeFileSync(join(d, '.gitignore'), ignore); return d; };
const NOW = new Date('2026-12-26T12:00:00');

test('the values: written whole, for the user alone, and read again', () => {
  const f = join(T, 'state', 'deep', 'values.json');
  assert.equal(saveWhole(f, {v: 1, values: {a: 'x'}, points: {}, answers: {}}), '');
  assert.equal(mode(f), 0o600);
  assert.equal(mode(join(T, 'state', 'deep')), 0o700);
  const got = readSaved(f);
  assert.ok(got.ok);
  assert.equal(got.saved?.values['a'], 'x');
  assert.deepEqual(readdirSync(join(T, 'state', 'deep')), ['values.json']);
});
test('the values: a write that fails leaves the old file as it was, and says why with no value', () => {
  const d = dir('ro');
  const f = join(d, 'values.json');
  saveWhole(f, {v: 1, values: {a: 'old'}, points: {}, answers: {}});
  mkdirSync(`${f}.tmp`);
  const why = saveWhole(f, {v: 1, values: {a: SECRET}, points: {}, answers: {}});
  assert.notEqual(why, '');
  assert.ok(!why.includes(SECRET));
  assert.match(readFileSync(f, 'utf8'), /old/);
});
test('the values: a file that cannot be read is never written over', () => {
  const f = join(dir('broken'), 'values.json');
  assert.deepEqual(readSaved(f), {ok: true});
  writeFileSync(f, '{"values": ');
  assert.equal(readSaved(f).ok, false);
  writeFileSync(f, '{"v": 1, "values": {"a": 4}, "points": {}, "answers": {}}');
  assert.equal(readSaved(f).ok, false);
});
test('the place of the values: never inside a repository, also not through a link or a folder that is not there yet', () => {
  const r = repo('repo-place');
  assert.match(placeFault(join(r, 'values.json')), /in a repository/);
  assert.match(placeFault(join(r, 'a', 'b', 'values.json')), /in a repository/);
  symlinkSync(r, join(T, 'link'));
  assert.match(placeFault(join(T, 'link', 'new', 'values.json')), /in a repository/);
  const bare = dir('bare.git');
  git(bare, 'init', '-q', '--bare');
  assert.match(placeFault(join(bare, 'values.json')), /in a repository/);
  assert.equal(placeFault(join(T, 'plain', 'values.json')), '');
});

test('the env file: a new file', () => {
  const f = join(repo('env-new'), '.env.production');
  assert.equal(envFault(f), '');
  const got = envAdd(f, 'Example Chat set-up', [['EXAMPLE_ID', '123'], ['EXAMPLE_SECRET', SECRET]], NOW);
  assert.deepEqual(got, {ok: true, say: ''});
  assert.equal(readFileSync(f, 'utf8'), `# Example Chat set-up, 2026-12-26\nEXAMPLE_ID=123\nEXAMPLE_SECRET=${SECRET}\n`);
  assert.equal(mode(f), 0o600);
});
test('the env file: a file with no line end at its end keeps each byte, and the new lines start on their own', () => {
  const f = join(repo('env-old'), '.env.production');
  writeFileSync(f, 'OLD=1', {mode: 0o600});
  assert.equal(envAdd(f, 'T', [['NEW', '2']], NOW).ok, true);
  assert.equal(readFileSync(f, 'utf8'), 'OLD=1\n# T, 2026-12-26\nNEW=2\n');
});
test('the env file: it is opened only to write, so a file that nobody may read works too', () => {
  const f = join(repo('env-wo'), '.env.production');
  writeFileSync(f, 'OLD=1\n');
  chmodSync(f, 0o200);
  assert.equal(envAdd(f, 'T', [['NEW', '2']], NOW).ok, true);
  chmodSync(f, 0o600);
  assert.equal(readFileSync(f, 'utf8'), 'OLD=1\n\n# T, 2026-12-26\nNEW=2\n');
});
test('the env file: tracked, not ignored, a link and a folder are refused, and nothing is written', () => {
  const tracked = repo('env-tracked');
  const f = join(tracked, '.env.production');
  writeFileSync(f, 'OLD=1\n');
  git(tracked, 'add', '-f', '.env.production');
  assert.match(envFault(f), /Git tracks this file/);
  const got = envAdd(f, 'T', [['NEW', SECRET]], NOW);
  assert.equal(got.ok, false);
  assert.ok(!got.say.includes(SECRET));
  assert.equal(readFileSync(f, 'utf8'), 'OLD=1\n');
  const open = join(repo('env-open', 'node_modules\n'), '.env.production');
  assert.match(envFault(open), /Git does not ignore this file/);
  const linked = repo('env-link');
  writeFileSync(join(T, 'target'), '');
  symlinkSync(join(T, 'target'), join(linked, '.env.production'));
  assert.match(envFault(join(linked, '.env.production')), /a link/);
  assert.match(envFault(linked), /not a file/);
  assert.match(envFault(join(T, 'no-such-folder', '.env')), /no folder/);
});
test('the env file: the variables of Git in the environment change nothing', () => {
  const other = repo('env-other');
  const f = join(repo('env-gitdir', 'x\n'), '.env.production');
  process.env['GIT_DIR'] = join(other, '.git');
  process.env['GIT_WORK_TREE'] = other;
  try { assert.match(envFault(f), /does not ignore/); } finally { delete process.env['GIT_DIR']; delete process.env['GIT_WORK_TREE']; }
});
test('the env file: a mode that lets others read is said', () => {
  const f = join(repo('env-mode'), '.env.production');
  writeFileSync(f, '');
  chmodSync(f, 0o644);
  const got = envAdd(f, 'T', [['A', '1']], NOW);
  assert.equal(got.ok, true);
  assert.match(got.say, /Other users of this computer can read this file \(mode 644\)/);
  assert.equal(mode(f), 0o644);
});
test('the env file: how a value is written', () => {
  assert.equal(envValue('abc-1.2/x=='), 'abc-1.2/x==');
  assert.equal(envValue('a b#c$d'), "'a b#c$d'");
  assert.equal(envValue('a\nb'), "'a\nb'");
  assert.equal(envValue("it's"), '"it\'s"');
  assert.equal(envValue("it's $x"), null);
  const f = join(repo('env-odd'), '.env.production');
  const got = envAdd(f, 'T', [['ODD', "it's $x"]], NOW);
  assert.equal(got.ok, false);
  assert.match(got.say, /ODD/);
  assert.ok(!got.say.includes('$x'));
  assert.equal(existsSync(f), false);
});

const tool = (name: string, text: string): string => { const f = join(dir('bin'), name); writeFileSync(f, text); chmodSync(f, 0o755); return f; };
const check = (run: string[], more: Partial<Parameters<typeof runCheck>[0]> = {}): ReturnType<typeof runCheck> =>
  runCheck({run, give: 'stdin', seconds: 10, uses: ['k'], busy: ''}, {k: SECRET}, {cwd: T, names: {k: 'EXAMPLE_K'}, ...more} as never);
test('a check: the values by its standard input, never as arguments or in its environment', async () => {
  const f = tool('c1', `#!/bin/sh\nread -r l\nenv >"${T}/c1.env"\necho "$0 $*" >"${T}/c1.args"\necho "$l" >"${T}/c1.in"\necho noise\necho '{"ok": false, "say": "No.", "step": "Bot"}'\n`);
  assert.deepEqual(await check([f, 'a b']), {ok: false, say: 'No.', step: 'Bot'});
  assert.equal(readFileSync(join(T, 'c1.in'), 'utf8').trim(), JSON.stringify({k: SECRET}));
  assert.ok(!readFileSync(join(T, 'c1.env'), 'utf8').includes(SECRET));
  assert.ok(!readFileSync(join(T, 'c1.args'), 'utf8').includes(SECRET));
});
test('a check: the values by its environment, with the names of the definition', async () => {
  const f = tool('c2', `#!/bin/sh\n[ "$EXAMPLE_K" = "${SECRET}" ] && echo '{"ok": true, "say": "Good."}'\n`);
  assert.deepEqual(await runCheck({run: [f], give: 'env', seconds: 10, uses: ['k'], busy: ''}, {k: SECRET}, {cwd: T, names: {k: 'EXAMPLE_K'}}), {ok: true, say: 'Good.'});
  assert.equal(process.env['EXAMPLE_K'], undefined);
});
test('a check: a fault, no answer, no program and a long wait give a sentence, and no output of it', async () => {
  const say = async (name: string, text: string, seconds = 10): Promise<string> => {
    const a = await runCheck({run: [tool(name, text)], give: 'stdin', seconds, uses: [], busy: ''}, {}, {cwd: T, names: {}});
    assert.equal(a.ok, false);
    return a.say;
  };
  assert.match(await say('c3', `#!/bin/sh\necho "${SECRET}" >&2\necho "${SECRET}"\nexit 3\n`), /^The check gave no answer that can be read \(exit code 3\)\./);
  assert.match(await say('c4', '#!/bin/sh\necho \'{"ok": true, "say": "x"}\'\nexit 1\n'), /exit code 1/);
  assert.match((await check(['/no/such/program'])).say, /could not start/);
  const t = Date.now();
  assert.match(await say('c5', '#!/bin/sh\nsleep 20 & sleep 20\n', 1), /no answer in 1 second/);
  assert.ok(Date.now() - t < 5000);
});
test('a check has no terminal: a program in it cannot ask for a password', async () => {
  const f = tool('c6', '#!/bin/sh\nif (: </dev/tty) 2>/dev/null; then echo \'{"ok": false, "say": "tty"}\'; else echo \'{"ok": true, "say": "none"}\'; fi\n');
  assert.equal((await check([f])).say, 'none');
});
test('the clipboard: the text by the standard input; nothing there: false', async () => {
  const b = dir('clip');
  writeFileSync(join(b, 'wl-copy'), `#!/bin/sh\necho "$#" >"${T}/clip.args"\ncat >"${T}/clip.txt"\n`);
  chmodSync(join(b, 'wl-copy'), 0o755);
  const env = {PATH: `${b}:/usr/bin:/bin`, HERDR_GRAPH_TEST_RUN: '1'};
  assert.equal(await copyText('Example Shop', env, ['no-such-clipboard', 'wl-copy']), true);
  assert.equal(readFileSync(join(T, 'clip.txt'), 'utf8'), 'Example Shop');
  assert.equal(readFileSync(join(T, 'clip.args'), 'utf8').trim(), '0');
  assert.equal(await copyText('x', env, ['no-such-clipboard']), false);
});
test('a check whose child left its group: the sentence comes at the time limit all the same', async () => {
  const f = tool('c7', "#!/usr/bin/env node\nrequire('child_process').spawn('sleep', ['6'], {detached: true, stdio: ['ignore', 'inherit', 'ignore']});\nsetTimeout(() => {}, 6000);\n");
  const t = Date.now();
  const a = await runCheck({run: [f], give: 'stdin', seconds: 1, uses: [], busy: ''}, {}, {cwd: T, names: {}});
  assert.match(a.say, /no answer in 1 second\./);
  assert.ok(Date.now() - t < 4000);
});
test('an address that did not open: the reason of the script, also when it comes by the standard error', async () => {
  const f = tool('open1', '#!/bin/bash\ncat >/dev/null\necho "a warning" >&2\necho "NOT OPENED: your setting forbids it" >&2\nexit 6\n');
  assert.equal(await openUrl(f, 'example-chat', 'https://chat.example.test/'), 'your setting forbids it');
  assert.equal(await openUrl(tool('open2', '#!/bin/bash\necho "line 7: a fault" >&2\nexit 1\n'), 'example-chat', 'https://chat.example.test/'), 'no browser was found');
  assert.equal(await openUrl(tool('open3', '#!/bin/bash\necho "a warning" >&2\n'), 'example-chat', 'https://chat.example.test/'), '');
});
