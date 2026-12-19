// The guard of the openers (source/open-guard.ts): the panel opens a link only as the command of a live pane,
// and never more than the limit. Stub openers in PATH record each call; no real opener is in reach. The
// terminal tests run this file as the panel (PTY_OPEN) and click on a pull request with a real mouse report.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink';
import type {Lane} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {NOT_IN_HERDR, SAME_AGAIN, TOO_MANY} from '../src/source/open-guard.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {GARDEN, LANES, snapOf} from './epics-fixture.js';
import {livePane} from './live-pane.js';

const PTY = process.env['PTY_OPEN'];
const URL_712 = 'https://example.com/acme/garden/pull/712';
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

/** A folder with stub openers (and a stub ps that names `parent`), and the environment that finds only them first. */
function setup(parent = 'bash') {
  const dir = mkdtempSync(join(tmpdir(), 'panel-open-'));
  const bin = join(dir, 'bin');
  const log = join(dir, 'opened');
  mkdirSync(bin);
  const stub = (name: string, body: string): void => { writeFileSync(join(bin, name), `#!/bin/sh\n${body}\n`); chmodSync(join(bin, name), 0o755); };
  for (const o of ['xdg-open', 'open', 'wslview']) stub(o, `printf '%s\\n' "$*" >>'${log}'`);
  stub('ps', `echo ${parent}`);
  const env: NodeJS.ProcessEnv = {...process.env, PATH: `${bin}:${process.env['PATH'] ?? ''}`, XDG_STATE_HOME: join(dir, 'state')};
  for (const k of Object.keys(env)) if (k.startsWith('HERDR_') || k === 'GRAPH_BROWSER') delete env[k];
  return {dir, env, opened: (): string[] => (existsSync(log) ? readFileSync(log, 'utf8').trim().split('\n') : []), done: (): void => rmSync(dir, {recursive: true, force: true})};
}
const url = (n: number): {type: 'openUrl'; url: string} => ({type: 'openUrl', url: `https://example.com/${n}`});

if (PTY) {
  const prs = [{number: 712, url: URL_712, state: 'OPEN', isDraft: true, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc'}] as Lane['prs'];
  const snap = snapOf(GARDEN, LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs} : l)));
  render(<App source={new MockSource(snap)} effects={realEffects({scriptsDir: PTY, sessionDir: PTY})} initial={{screen: 'epics'}} />);
} else {
  test('outside Herdr nothing opens, also with the environment of a live pane copied', async () => {
    const t = setup();
    try {
      const live = livePane(t.dir);
      const run = async (env: NodeJS.ProcessEnv) => realEffects({scriptsDir: t.dir, sessionDir: t.dir, env: {...t.env, ...env}});
      const refused = {ok: false, message: NOT_IN_HERDR};
      assert.equal(NOT_IN_HERDR, 'not opened: this panel does not run in Herdr');
      assert.deepEqual(await (await run({})).run(url(1)), refused, 'no Herdr');
      assert.deepEqual(await (await run({...live, HERDR_GRAPH_PANEL_PID: String(process.ppid)})).run(url(1)), refused, 'a copied environment: the launcher had another pid');
      assert.deepEqual(await (await run({HERDR_PANE_ID: 'w1:p9'})).run(url(1)), refused, 'not started by panel-ink.sh');
      assert.deepEqual(await (await run({...live, HERDR_PANE_ID: 'w1:p1'})).run(url(1)), refused, 'the server does not know the pane');
      writeFileSync(join(t.dir, 'hx.sh'), `echo '{"result":{"process_info":{"shell_pid":${process.ppid}}}}'\n`);
      assert.deepEqual(await (await run(live)).run(url(1)), refused, 'the first process of the pane is another one');
      writeFileSync(join(t.dir, 'open-files.sh'), `xdg-open "$3"\n`);
      assert.deepEqual(await (await run({})).run({type: 'openFiles', paths: ['/art/a.png']}), refused, 'files too');
      assert.deepEqual(t.opened(), []);
    } finally { t.done(); }
  });

  test('a popup has no pane id: it opens only as a child of the Herdr server', async () => {
    for (const [parent, want] of [['/opt/herdr/bin/herdr', ['https://example.com/1']], ['zsh', []]] as const) {
      const t = setup(parent);
      try {
        const env = {...t.env, HERDR_GRAPH_PANEL_PID: String(process.pid), HERDR_PLUGIN_ENTRYPOINT_ID: 'data-popup'};
        await realEffects({scriptsDir: t.dir, sessionDir: t.dir, env}).run(url(1));
        assert.deepEqual(t.opened(), want, parent);
      } finally { t.done(); }
    }
  });

  test('the limit: ten fast clicks open at most 3 links, the same link not twice in 2 s; later clicks open again', async () => {
    const t = setup();
    try {
      let now = 0;
      const fx = realEffects({scriptsDir: t.dir, sessionDir: t.dir, env: {...t.env, ...livePane(t.dir)}, now: () => now});
      const ten = await Promise.all([0, 1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => fx.run(url(n))));
      assert.equal(ten.filter((o) => o.ok).length, 3);
      assert.equal(ten.filter((o) => o.message === TOO_MANY).length, 7);
      assert.equal(t.opened().length, 3);
      now = 10_000;
      const same = await Promise.all([1, 1, 1].map((n) => fx.run(url(n))));
      assert.deepEqual(same.map((o) => o.message).sort(), [SAME_AGAIN, SAME_AGAIN, 'opened https://example.com/1']);
      now = 12_000;
      assert.equal((await fx.run(url(1))).ok, true, '2 s later the same link opens again');
      assert.equal(t.opened().length, 5);
    } finally { t.done(); }
  });


  test('an HTML file goes to the browser command of browser-cmd.sh, as a file URL; Markdown keeps the opener', async () => {
    const t = setup();
    try {
      const page = join(t.dir, 'plan r1.html');
      const md = join(t.dir, 'plan.md');
      writeFileSync(page, '<p>plan</p>');
      writeFileSync(md, '# plan');
      // the stub prints a stub browser and the file URL; the real one picks the user's browser per platform
      writeFileSync(join(t.dir, 'browser-cmd.sh'), `printf '%s\\n' xdg-open --browser "file://$1"\n`);
      const fx = realEffects({scriptsDir: t.dir, sessionDir: t.dir, env: {...t.env, ...livePane(t.dir)}});
      assert.equal((await fx.run({type: 'openUrl', url: page, missing: 'no HTML yet'})).ok, true);
      assert.equal((await fx.run({type: 'openUrl', url: md, missing: 'no plan file'})).ok, true);
      assert.deepEqual(t.opened(), [`--browser file://${page}`, md]);
      writeFileSync(join(t.dir, 'browser-cmd.sh'), `echo 'no browser found; set HERDR_GRAPH_BROWSER' >&2; exit 1\n`);
      const none = await realEffects({scriptsDir: t.dir, sessionDir: t.dir, env: {...t.env, ...livePane(t.dir)}}).run({type: 'openUrl', url: page});
      assert.deepEqual(none, {ok: false, message: `could not open ${page}: no browser found; set HERDR_GRAPH_BROWSER`});
      assert.equal(t.opened().length, 2, 'nothing else opened');
    } finally { t.done(); }
  });
  const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
  for (const live of [false, true]) {
    test(`PTY: a click on a pull request ${live ? 'in a faked live pane opens it once' : 'outside Herdr opens nothing, and the footer says why'}`, {skip: !hasScript && 'needs script (util-linux)'}, async () => {
      const t = setup();
      // the Herdr answer names the process that asks (the panel), as the server does for a pane's first process
      writeFileSync(join(t.dir, 'hx.sh'), `echo "{\\"result\\":{\\"process_info\\":{\\"shell_pid\\":$PPID}}}"\n`);
      writeFileSync(join(t.dir, 'launch.sh'), `stty cols 110 rows 50\n${live ? 'export HERDR_GRAPH_PANEL_PID=$$\n' : ''}exec node '${fileURLToPath(import.meta.url)}'\n`);
      const child = spawn('script', ['-qfc', `bash ${join(t.dir, 'launch.sh')}`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore'], env: {...t.env, HERDR_PANE_ID: 'w1:p9', HERDR_GRAPH_PANEL_PID: String(process.pid), PTY_OPEN: t.dir}});
      let out = '';
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', (d: string) => { out += d; });
      const frame = (): string[] => {
        const s = out.replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;?<>]*[A-Za-z]/g, '').replace(/\r/g, '');
        return s.slice(Math.max(0, s.lastIndexOf('control│') - 2)).replace(/^[^ ▌c]*\n/, '').split('\n');
      };
      const until = async (re: RegExp): Promise<void> => {
        for (let i = 0; i < 100 && !re.test(frame().join('\n')); i += 1) await sleep(50);
        assert.match(frame().join('\n'), re);
      };
      const click = (line: RegExp, part: string): void => {
        const lines = frame();
        const y = lines.findIndex((l) => line.test(l));
        assert.ok(y >= 0, `no ${line} in\n${lines.join('\n')}`);
        const x = (lines[y] ?? '').indexOf(part);
        child.stdin.write(`\x1b[<0;${x + 1};${y + 1}M\x1b[<0;${x + 1};${y + 1}m`);
      };
      try {
        await until(/▸ ! paint-fence/);
        click(/▸ ! paint-fence/, '▸');
        await until(/● #712 · draft/);
        click(/#712/, '#712');
        await until(live ? /opened https:\/\/example\.com/ : /not opened: this panel does not run in Herdr/);
        assert.deepEqual(t.opened(), live ? [URL_712] : []);
      } finally {
        child.stdin.write('\x03');
        await sleep(100);
        child.kill('SIGKILL');
        t.done();
      }
    });
  }
}
