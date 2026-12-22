// The real effects: each one runs its command with a stub herdr and stub scripts that
// record their calls; a slow stub (2 s) never delays a key's frame.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {after, test} from 'node:test';
import {OK} from './ok.js';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {Lane} from '../src/model/types.js';
import {laneKey} from '../src/model/derive.js';
import {DISMISS_REASON, mockEffects, realEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {budget} from './budget.js';
import {livePane} from './live-pane.js';

const root = mkdtempSync(join(tmpdir(), 'panel-effects-'));
after(() => rmSync(root, {recursive: true, force: true}));

const bin = join(root, 'bin');
const scripts = join(root, 'scripts');
const sessions = join(root, 'sessions');
const calls = join(root, 'calls');
for (const d of [bin, scripts, sessions]) mkdirSync(d, {recursive: true});

/** A stub that appends "<name> <args>" to the calls file, then runs `body`. */
function stub(path: string, name: string, body = ''): void {
  writeFileSync(path, `#!/usr/bin/env bash\nprintf '%s\\n' "${name} $*" >>"${calls}"\n${body}\n`);
  chmodSync(path, 0o755);
}
// herdr: fails when the file "herdr-fail" exists, sleeps HERDR_SLEEP seconds first; records the socket it was given
stub(join(bin, 'herdr'), 'herdr', [
  `[ -z "\${HERDR_SOCKET_PATH:-}" ] || printf 'socket %s\\n' "$HERDR_SOCKET_PATH" >>"${calls}"`,
  `[ -z "\${HERDR_SLEEP:-}" ] || sleep "$HERDR_SLEEP"`,
  `[ ! -f "${root}/notfound-\${3:-}" ] || { echo '{"id":"stub","error":{"code":"agent_not_found","message":"no agent"}}' >&2; exit 1; }`,
  `[ ! -f "${root}/herdr-fail" ]`,
].join('\n'));
// hx.sh: the plugin's real one (the panel's one way to run herdr: the epoch fence, then hx)
const HX_SH = fileURLToPath(new URL('../../scripts/hx.sh', import.meta.url));
const pane = livePane(scripts, HX_SH);
stub(join(bin, 'browser'), 'browser');
stub(join(scripts, 'lane.sh'), 'lane.sh');
stub(join(scripts, 'session.sh'), 'session.sh');
stub(join(scripts, 'monitor.sh'), 'monitor.sh', `[ ! -f "${root}/monitor-fail" ] || { echo "NOT WATCHING: lane watch is done, not monitoring"; exit 6; }`);
stub(join(scripts, 'engine.sh'), 'engine.sh', `[ ! -f "${root}/backoff" ] || { echo "BACKOFF until 2026-12-01T06:00:00Z"; exit 4; }`);
stub(join(scripts, 'ghfacts.sh'), 'ghfacts.sh', `[ ! -f "${root}/ghfacts-fail" ] || { echo "no state folder"; exit 1; }\necho REQUESTED`);
// notify.sh: a click prints notify-out and exits notify-rc; --retry types the waiting prompt and drops its mark
stub(join(scripts, 'notify.sh'), 'notify.sh', [
  'case " $* " in',
  `  *" --retry "*) rm -f "${sessions}/graph.prompt.json"; echo "typed /reload-plugins in graph"; exit 0 ;;`,
  'esac',
  `cat "${root}/notify-out" 2>/dev/null; exit "$(cat "${root}/notify-rc" 2>/dev/null || echo 0)"`,
].join('\n'));

const state = join(root, 'state');
const epoch = join(state, 'herdr-graph', 'epoch');
mkdirSync(join(state, 'herdr-graph'), {recursive: true});
// no Herdr selector from the shell that runs the tests: the stub herdr sees only what a test sets
const outer = Object.fromEntries(Object.entries(process.env).filter(([k]) => !['HERDR_SOCKET_PATH', 'HERDR_SESSION', 'HERDR_GRAPH_SOCKET', 'HC_SOCKET', 'HC_SESSION'].includes(k)));
const env = {...outer, PATH: `${bin}:${process.env['PATH'] ?? ''}`, GRAPH_BROWSER: join(bin, 'browser'), XDG_STATE_HOME: state, ...pane};
const fx = realEffects({scriptsDir: scripts, sessionDir: sessions, env, retryMs: 30});

const lane = (name: string): Lane => {
  const l = FIXTURE.lanes.find((x) => x.lane === name);
  if (!l) throw new Error(`no lane ${name}`);
  return l;
};
const reset = (): void => {
  writeFileSync(calls, '');
  for (const f of ['herdr-fail', 'backoff', 'ghfacts-fail', 'notify-out', 'notify-rc', 'monitor-fail', 'notfound-graph', 'notfound-graph-2']) rmSync(join(root, f), {force: true});
};
const recorded = (): string[] => readFileSync(calls, 'utf8').split('\n').filter((l) => l !== '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
async function until(cond: () => boolean, ms = 3000): Promise<void> {
  for (const end = Date.now() + ms; !cond(); ) {
    if (Date.now() > end) throw new Error('timed out');
    await sleep(10);
  }
}

const ok = (message: string) => ({ok: true, message});
const bad = (message: string) => ({ok: false, message});

test('focus: herdr agent focus on the blocked agent; ok only on exit 0', async () => {
  reset();
  assert.deepEqual(await fx.run({type: 'focusAgent', lane: lane('checkout-retry')}), ok('focused claude-checkout-retry-impl'));
  assert.deepEqual(recorded(), ['herdr agent focus claude-checkout-retry-impl']);
  reset();
  assert.deepEqual(await fx.run({type: 'focusAgent', lane: lane('old-a')}), bad('no live agent in old-a'));
  assert.deepEqual(recorded(), []);
  writeFileSync(join(root, 'herdr-fail'), '');
  assert.deepEqual(await fx.run({type: 'focusAgent', lane: lane('checkout-retry')}), bad('could not focus claude-checkout-retry-impl (exit 1)'));
});

test('pane [go to]: herdr agent focus on the pane id; no agent there → no such pane; the opener never runs', async () => {
  reset();
  assert.deepEqual(await fx.run({type: 'openUrl', url: 'herdr-pane:wKH:p2'}), ok('focused wKH:p2'));
  assert.deepEqual(recorded(), ['herdr agent focus wKH:p2']);
  reset();
  writeFileSync(join(root, 'notfound-wKH:p2'), '');
  const r = await fx.run({type: 'openUrl', url: 'herdr-pane:wKH:p2'});
  assert.equal(r.ok, false);
  assert.match(r.message, /^could not go to wKH:p2: no such pane/);
  assert.deepEqual(recorded(), ['herdr agent focus wKH:p2', 'herdr pane get wKH:p2']);
  rmSync(join(root, 'notfound-wKH:p2'), {force: true});
});

test('open URL: the opener exits 0 → done; missing → not found; exit 3 → failed; still running → done, detached', async () => {
  reset();
  const url = 'https://github.com/example/app/pull/795';
  assert.deepEqual(await fx.run({type: 'openUrl', url}), ok(`opened ${url}`));
  assert.deepEqual(recorded(), [`browser ${url}`]);
  const missing = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, GRAPH_BROWSER: join(root, 'no-such-browser')}});
  const m = await missing.run({type: 'openUrl', url});
  assert.equal(m.ok, false);
  assert.match(m.message, /could not open .*: .*no-such-browser not found; set GRAPH_BROWSER/);
  stub(join(bin, 'browser3'), 'browser3', 'exit 3');
  const three = await realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, GRAPH_BROWSER: join(bin, 'browser3')}}).run({type: 'openUrl', url});
  assert.equal(three.ok, false);
  assert.match(three.message, /exit 3/);
  stub(join(bin, 'browser-slow'), 'browser-slow', 'sleep 2');
  const slow = await realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, GRAPH_BROWSER: join(bin, 'browser-slow')}, openerWindowMs: 150}).run({type: 'openUrl', url});
  assert.deepEqual(slow, ok(`opened ${url} (the opener still runs)`));
});

test('open file URL: a FIFO or a folder is refused before the opener; a regular file opens; a remote or broken file URL is refused', async () => {
  const files = join(root, 'files');
  mkdirSync(files, {recursive: true});
  const pipe = join(files, 'pipe');
  execFileSync('mkfifo', [pipe]);
  const plain = join(files, 'report.md');
  writeFileSync(plain, '# r\n');
  reset();
  assert.deepEqual(await fx.run({type: 'openUrl', url: `file://${pipe}`}), bad(`could not open file://${pipe}: not a regular file`));
  assert.deepEqual(await fx.run({type: 'openUrl', url: `file://${files}`}), bad(`could not open file://${files}: not a regular file`));
  assert.deepEqual(await fx.run({type: 'openUrl', url: `file://${files}/gone.md`}), bad(`could not open file://${files}/gone.md: no such file`));
  assert.deepEqual(await fx.run({type: 'openUrl', url: 'file://other-host/etc/passwd'}), bad('could not open file://other-host/etc/passwd: not a local file URL'));
  assert.deepEqual(await fx.run({type: 'openUrl', url: 'file://%2Fbad%00'}), bad('could not open file://%2Fbad%00: not a local file URL'));
  assert.deepEqual(recorded(), [], 'the opener never ran');
  assert.deepEqual(await fx.run({type: 'openUrl', url: `file://${plain}`}), ok(`opened file://${plain}`));
  assert.deepEqual(recorded(), [`browser file://${plain}`]);
});

test('open ~/ path: ~ is the home folder for the check and the opener; the footer line shows no control character', async () => {
  const home = join(root, 'home');
  mkdirSync(join(home, 'reports'), {recursive: true});
  writeFileSync(join(home, 'reports', 'b.md'), '# b\n');
  const fxh = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, HOME: home}});
  reset();
  assert.deepEqual(await fxh.run({type: 'openUrl', url: '~/reports/b.md'}), ok('opened ~/reports/b.md'));
  assert.deepEqual(recorded(), [`browser ${join(home, 'reports', 'b.md')}`]);
  assert.deepEqual(await fxh.run({type: 'openUrl', url: '~/reports'}), bad('could not open ~/reports: not a regular file'));
  const odd = await fxh.run({type: 'openUrl', url: 'https://x.y/\x1b[31m\x07z'});
  assert.ok(!/[\x00-\x1f\x7f]/.test(odd.message), JSON.stringify(odd.message));
  assert.deepEqual(recorded().slice(1), ['browser https://x.y/\x1b[31m\x07z'], 'the opener gets the URL as written');
});

test('answer: herdr agent prompt to the orchestrator; a failed prompt is a failure', async () => {
  reset();
  const l = lane('checkout-retry');
  assert.deepEqual(await fx.run({type: 'sendAnswer', lane: l, ref: {kind: 'question', id: 1}, title: 'Retry or fail?', text: 'retry'}), ok('answer sent to graph for checkout-retry'));
  assert.deepEqual(recorded(), [`herdr agent prompt graph Answer for lane checkout-retry, recorded question 1 (node impl, "Retry or fail?"): retry. Record it with lane.sh answer --repo /work/example-app --lane checkout-retry --id 1 --text "<the answer>", then send it to the node's agent.`]);
  reset();
  assert.deepEqual(await fx.run({type: 'sendAnswer', lane: {...l, owner: ''}, ref: {kind: 'question', id: 1}, title: 'Retry or fail?', text: 'retry'}), bad('no orchestrator owns checkout-retry; answer in its chat'));
  assert.deepEqual(recorded(), []);
  writeFileSync(join(root, 'herdr-fail'), '');
  assert.deepEqual(await fx.run({type: 'sendAnswer', lane: l, ref: {kind: 'question', id: 1}, title: 'Retry or fail?', text: 'retry'}), bad('could not reach graph (exit 1); answer in its chat'));
});

test('type prompt: notify.sh prompt types it without Enter; the footer gets its last line', async () => {
  reset();
  writeFileSync(join(root, 'notify-out'), 'typed /reload-plugins in graph (press Enter there)\n');
  const out = await fx.run({type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'});
  assert.deepEqual(out, ok('typed /reload-plugins in graph (press Enter there)'));
  assert.deepEqual(recorded(), ['notify.sh prompt --session graph --id 1 --index 0']);
});

test('type prompt: a busy orchestrator waits; the retry poll types it later and reports it', async () => {
  reset();
  const later: string[] = [];
  const stop = fx.listen?.((m) => later.push(m));
  writeFileSync(join(root, 'notify-out'), 'waiting: the orchestrator is busy\n');
  writeFileSync(join(root, 'notify-rc'), '1');
  writeFileSync(join(sessions, 'graph.prompt.json'), '{}');
  const out = await fx.run({type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'});
  assert.deepEqual(out, bad('waiting: the orchestrator is busy'));
  await until(() => later.length > 0);
  assert.deepEqual(later, ['typed /reload-plugins in graph']);
  assert.ok(recorded().includes('notify.sh prompt --session graph --retry'));
  await sleep(100);
  const n = recorded().length;
  await sleep(100);
  assert.equal(recorded().length, n, 'the poll stops once the waiting mark is gone');
  stop?.();
});

test('close: a CLOSED lane is cleared with lane.sh; a DONE lane asks its orchestrator', async () => {
  reset();
  assert.deepEqual(await fx.run({type: 'closeLane', lane: lane('old-a')}), ok('cleared old-a'));
  assert.deepEqual(recorded(), ['lane.sh clear --repo /work/example-app --lane old-a']);
  reset();
  assert.deepEqual(await fx.run({type: 'closeLane', lane: lane('sync-timeouts')}), ok('asked graph to clean up sync-timeouts'));
  assert.match(recorded()[0] ?? '', /^herdr agent prompt graph Close lane sync-timeouts \(\/work\/example-app\): .*engine\.sh close --lane sync-timeouts --repo \/work\/example-app --yes/);
  // the panel's own confirm ([confirm?] or the confirm popup) is the user's yes: the orchestrator asks no second time
  assert.match(recorded()[0] ?? '', /confirmed it there/);
  assert.match(recorded()[0] ?? '', /Do not ask again/);
  assert.doesNotMatch(recorded()[0] ?? '', /Confirm with the user/);
  reset();
  assert.deepEqual(await fx.run({type: 'closeLane', lane: {...lane('sync-timeouts'), owner: ''}}), bad('no orchestrator owns sync-timeouts; close it in its chat'));
  assert.deepEqual(recorded(), []);
});

test('done: [move to DONE] asks the owner to run dispose.sh --yes, without a second ask; no owner says so', async () => {
  const merged: Lane = {...lane('sync-timeouts'), section: 'merged', state: 'merged'};
  reset();
  assert.deepEqual(await fx.run({type: 'doneLane', lane: merged}), ok('asked graph to mark sync-timeouts done'));
  const sent = recorded()[0] ?? '';
  assert.match(sent, /^herdr agent prompt graph Mark lane sync-timeouts \(\/work\/example-app\) done: /);
  assert.match(sent, /dispose\.sh --lane sync-timeouts --repo \/work\/example-app --yes/);
  assert.match(sent, /confirmed it there/);
  assert.match(sent, /Do not ask again/);
  reset();
  assert.deepEqual(await fx.run({type: 'doneLane', lane: {...merged, owner: ''}}), bad('no orchestrator owns sync-timeouts; mark it done in its chat'));
  assert.deepEqual(recorded(), []);
  assert.deepEqual(await mockEffects.run({type: 'doneLane', lane: merged}), ok('mock: asked graph to mark sync-timeouts done'));
});

test('a monitor lane: S runs monitor.sh stop; a close after the yes runs monitor.sh close --yes, no orchestrator', async () => {
  const mon: Lane = {...lane('sync-timeouts'), lane: 'watch', pattern_name: 'monitor', section: 'monitoring', state: 'monitoring',
    monitor: {targets: 'ci', last_check: null, findings_open: 0, stopped: false, until: {text: 'merged-or-closed', ends_at: null, left_s: null}}};
  reset();
  assert.deepEqual(await fx.run({type: 'stopMonitor', lane: mon}), ok('stopped watch: its final report, then DONE'));
  assert.deepEqual(recorded(), ['monitor.sh stop --repo /work/example-app --monitor watch']);
  reset();
  assert.deepEqual(await fx.run({type: 'closeLane', lane: mon}), ok('closed watch'));
  assert.deepEqual(recorded(), ['monitor.sh close --repo /work/example-app --monitor watch --yes']);
  reset();
  writeFileSync(join(root, 'monitor-fail'), '');
  assert.deepEqual(await fx.run({type: 'stopMonitor', lane: mon}), bad('could not stop watch: NOT WATCHING: lane watch is done, not monitoring'));
});

test('refresh: only ghfacts.sh request (the loop fetches and ticks), never engine.sh, in under 1 s', async () => {
  reset();
  const t0 = Date.now();
  assert.deepEqual(await fx.run({type: 'refresh'}), ok('refresh requested; the loop fetches within 5 s'));
  assert.ok(Date.now() - t0 < 1000, 'it returns at once');
  assert.deepEqual(recorded(), ['ghfacts.sh request'], 'no engine.sh call, so no tick');
  writeFileSync(join(root, 'ghfacts-fail'), '');
  const out = await fx.run({type: 'refresh'});
  assert.equal(out.ok, false);
  assert.match(out.message, /could not request a refresh/);
});

test('a slow effect (2 s) does not delay the next key past 33 ms', async () => {
  reset();
  const slow = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, HERDR_SLEEP: '2'}});
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(FIXTURE)} effects={slow} size={{columns: 70, rows: 30}} mouse={false} />);
  app.stdin.write('n');
  await sleep(20);
  app.stdin.write('f'); // focus: herdr sleeps 2 s
  await sleep(20);
  const before = app.lastFrame();
  const t0 = performance.now();
  app.stdin.write('j');
  while (app.lastFrame() === before && performance.now() - t0 < 500) await new Promise((r) => setImmediate(r));
  const ms = performance.now() - t0;
  assert.ok(ms <= budget(33), `the key's frame came after ${ms.toFixed(1)} ms`);
  await until(() => recorded().includes('herdr agent focus claude-checkout-retry-impl'));
  await until(() => /focused claude-checkout-retry-impl/.test(app.lastFrame() ?? ''), 5000);
  app.unmount();
});

test('Enter on a prompt row asks to type that prompt of that needs entry', async () => {
  const seen: unknown[] = [];
  const app = render(<App source={new MockSource(FIXTURE)} effects={{run: async () => OK}} size={{columns: 70, rows: 30}} mouse={false}
    initial={{needsOpen: true, cursorId: 'Ograph:1:0'}} onEffect={(e) => seen.push(e)} />);
  app.stdin.write('\r');
  await sleep(10);
  assert.deepEqual(seen, [{type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'}]);
  app.unmount();
});

test('dismiss: session.sh del for an orchestrator entry; a failed del is a failure', async () => {
  reset();
  const orch = await fx.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 1}, title: 'Reload the plugins'});
  assert.deepEqual(orch, ok('dismissed "Reload the plugins"'));
  assert.deepEqual(recorded(), ['session.sh del --session graph --list needs --id 1']);
  stub(join(scripts, 'session.sh'), 'session.sh', 'echo "no such entry" >&2; exit 1');
  const failed = await fx.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 1}, title: 'Reload the plugins'});
  assert.deepEqual(failed, bad('could not remove "Reload the plugins" (exit 1): no such entry'));
  stub(join(scripts, 'session.sh'), 'session.sh');
});

test('dismiss: lane.sh withdraw is awaited; its exit code decides, never the spawn', async () => {
  reset();
  const l = lane('checkout-retry');
  const target = {kind: 'question' as const, key: laneKey(l), id: 1};
  const q = await fx.run({type: 'dismiss', target, lane: l, title: 'Retry or fail?'});
  assert.deepEqual(q, ok(`question 1 of checkout-retry withdrawn: ${DISMISS_REASON}`));
  assert.deepEqual(recorded(), [`lane.sh withdraw --repo /work/example-app --lane checkout-retry --id 1 --reason ${DISMISS_REASON}`]);
  // a withdraw that sleeps 300 ms, then fails: the result waits for the exit and says so
  stub(join(scripts, 'lane.sh'), 'lane.sh', 'sleep 0.3; echo "question 1 is already answered"; exit 1');
  const t0 = Date.now();
  const failed = await fx.run({type: 'dismiss', target, lane: l, title: 'Retry or fail?'});
  assert.ok(Date.now() - t0 >= 280, 'the result came after the command exited');
  assert.deepEqual(failed, bad('could not withdraw question 1 (exit 1): question 1 is already answered'));
  stub(join(scripts, 'lane.sh'), 'lane.sh');
});

// D7 risk row: a state file that cannot be written says so once in the footer; the view still switches.
test('saveView: a failed write says "not kept after a restart" once, then the plain line', async () => {
  const blocked = join(root, 'state-is-a-file');
  writeFileSync(blocked, 'x');
  const d7 = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, XDG_STATE_HOME: blocked}});
  const first = await d7.run({type: 'saveView', view: 'time'});
  assert.match(first.message, /not kept after a restart/, 'the first failure says so');
  const second = await d7.run({type: 'saveView', view: 'map'});
  assert.deepEqual(second, {ok: true, message: 'graph tab: map'}, 'later failures: the plain line, no ✗');
});

// Multi-server P1 (review of #762, finding 1): every Herdr call of the panel goes through hx.sh, so
// the epoch fence holds at the moment of the key, also in a panel that was open before the epoch
// changed, and a pinned endpoint (HERDR_GRAPH_SOCKET) is the one the call uses.
test('epoch 2: an open panel runs no Herdr call and writes no panel-ui.json; each says why', async () => {
  reset();
  const ui = join(state, 'herdr-graph', 'panel-ui.json');
  rmSync(ui, {force: true});
  writeFileSync(epoch, '2\n');
  try {
    const l = lane('checkout-retry');
    const results = [
      await fx.run({type: 'focusAgent', lane: l}),
      await fx.run({type: 'sendAnswer', lane: l, ref: {kind: 'question', id: 1}, title: 'Retry or fail?', text: 'retry'}),
      await fx.run({type: 'closeLane', lane: lane('sync-timeouts')}),
      await fx.run({type: 'startItem', item: {kind: 'session-need', id: 3, session: 'graph', title: 'Reload', text: 't', since: null}, owner: 'graph', message: 'm'}),
    ];
    for (const r of results) {
      assert.equal(r.ok, false, r.message);
      assert.match(r.message, /PLUGIN TOO OLD/, r.message);
    }
    assert.deepEqual(recorded(), [], 'herdr got no call');
    const saved = await fx.run({type: 'saveView', view: 'time'});
    assert.equal(saved.ok, false);
    assert.match(saved.message, /not saved: plugin too old for the state folder/);
    const layout = await fx.run({type: 'saveLayout', layout: 'wide'});
    assert.equal(layout.ok, false);
    assert.match(layout.message, /not saved: plugin too old for the state folder/);
    assert.equal(existsSync(ui), false, 'panel-ui.json is not written');
  } finally {
    rmSync(epoch, {force: true});
  }
  // epoch 1 again (the file gone): the same panel acts
  assert.deepEqual(await fx.run({type: 'focusAgent', lane: lane('checkout-retry')}), ok('focused claude-checkout-retry-impl'));
  assert.deepEqual(await fx.run({type: 'saveView', view: 'map'}), ok('graph tab: map'));
});

test('pinned endpoint: HERDR_GRAPH_SOCKET is the socket of every panel Herdr call, over the pane socket', async () => {
  reset();
  const pinned = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, HERDR_GRAPH_SOCKET: '/run/pin.sock', HERDR_SOCKET_PATH: '/run/pane.sock'}});
  assert.deepEqual(await pinned.run({type: 'focusAgent', lane: lane('checkout-retry')}), ok('focused claude-checkout-retry-impl'));
  assert.deepEqual(recorded(), ['herdr agent focus claude-checkout-retry-impl', 'socket /run/pin.sock']);
  reset();
  const pane = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, HERDR_SOCKET_PATH: '/run/pane.sock'}});
  await pane.run({type: 'startItem', item: {kind: 'session-need', id: 3, session: 'graph', title: 'Reload', text: 't', since: null}, owner: 'graph', message: 'm'});
  assert.deepEqual(recorded(), ['herdr agent prompt graph m', 'socket /run/pane.sock']);
});

test('closed request: an orchestrator Herdr does not know is skipped, the next one gets it, one message in all; another failure sends no second', async () => {
  const req = {type: 'closedRequest', button: 'all', request: 'remove-all', targets: ['graph-2', 'graph'], message: 'Closed lanes request v1\nrequest: remove-all', what: 'remove all CLOSED lanes (3 in 1 repositories)'} as const;
  const prompts = (): string[] => recorded().filter((l) => l.startsWith('herdr agent prompt '));
  reset();
  assert.deepEqual(await fx.run(req), ok('asked graph-2 to remove all CLOSED lanes (3 in 1 repositories)'));
  assert.equal(prompts().length, 1);
  assert.ok(prompts()[0]?.startsWith('herdr agent prompt graph-2 Closed lanes request v1'));
  reset();
  writeFileSync(join(root, 'notfound-graph-2'), '');
  assert.deepEqual(await fx.run(req), ok('graph-2 is gone; asked graph to remove all CLOSED lanes (3 in 1 repositories)'));
  assert.deepEqual(prompts().map((l) => l.split(' ')[3]), ['graph-2', 'graph'], 'the gone one, then the live one: delivered once');
  reset();
  writeFileSync(join(root, 'herdr-fail'), '');
  assert.deepEqual(await fx.run(req), bad('could not reach graph-2 (exit 1); not sent again; ask in its chat'));
  assert.equal(prompts().length, 1, 'no second send after a failure that may have delivered it');
  reset();
  writeFileSync(join(root, 'notfound-graph-2'), '');
  writeFileSync(join(root, 'notfound-graph'), '');
  assert.deepEqual(await fx.run(req), bad('no live orchestrator (graph-2, graph are gone); start one, or ask in its chat'));
});

test('epics setup request: one message to the first live orchestrator', async () => {
  reset();
  assert.deepEqual(await fx.run({type: 'epicsSetup', targets: ['graph', 'graph-2'], message: 'Epics setup request v1', text: ''}), ok('asked graph to set up epics'));
  assert.deepEqual(recorded().filter((l) => l.startsWith('herdr agent prompt ')), ['herdr agent prompt graph Epics setup request v1']);
});

test('AFK off request: one message to the first live orchestrator with AFK on; no session file written by the panel', async () => {
  reset();
  assert.deepEqual(await fx.run({type: 'afkOff', targets: ['graph-2', 'graph'], message: 'AFK off request v1'}), ok('asked graph-2 to turn AFK off'));
  assert.deepEqual(recorded().filter((l) => l.startsWith('herdr agent prompt ')), ['herdr agent prompt graph-2 AFK off request v1']);
  assert.deepEqual(recorded().filter((l) => l.includes('session.sh')), [], 'the orchestrator runs afk off, never the panel');
});
