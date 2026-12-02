// The real effects: each one runs its command with a stub herdr and stub scripts that
// record their calls; a slow stub (2 s) never delays a key's frame.
import assert from 'node:assert/strict';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import type {Lane} from '../src/model/types.js';
import {laneKey} from '../src/model/derive.js';
import {DISMISS_REASON, realEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';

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
// herdr: fails when the file "herdr-fail" exists, sleeps HERDR_SLEEP seconds first
stub(join(bin, 'herdr'), 'herdr', `[ -z "\${HERDR_SLEEP:-}" ] || sleep "$HERDR_SLEEP"\n[ ! -f "${root}/herdr-fail" ]`);
stub(join(bin, 'browser'), 'browser');
stub(join(scripts, 'lane.sh'), 'lane.sh');
stub(join(scripts, 'session.sh'), 'session.sh');
stub(join(scripts, 'engine.sh'), 'engine.sh', `[ ! -f "${root}/backoff" ] || { echo "BACKOFF until 2026-12-01T06:00:00Z"; exit 4; }`);
stub(join(scripts, 'ghfacts.sh'), 'ghfacts.sh', `[ ! -f "${root}/ghfacts-fail" ] || { echo "no state folder"; exit 1; }\necho REQUESTED`);
// notify.sh: a click prints notify-out and exits notify-rc; --retry types the waiting prompt and drops its mark
stub(join(scripts, 'notify.sh'), 'notify.sh', [
  'case " $* " in',
  `  *" --retry "*) rm -f "${sessions}/graph.prompt.json"; echo "typed /reload-plugins in graph"; exit 0 ;;`,
  'esac',
  `cat "${root}/notify-out" 2>/dev/null; exit "$(cat "${root}/notify-rc" 2>/dev/null || echo 0)"`,
].join('\n'));

const env = {...process.env, PATH: `${bin}:${process.env['PATH'] ?? ''}`, GRAPH_BROWSER: join(bin, 'browser')};
const fx = realEffects({scriptsDir: scripts, sessionDir: sessions, env, retryMs: 30});

const lane = (name: string): Lane => {
  const l = FIXTURE.lanes.find((x) => x.lane === name);
  if (!l) throw new Error(`no lane ${name}`);
  return l;
};
const reset = (): void => {
  writeFileSync(calls, '');
  for (const f of ['herdr-fail', 'backoff', 'ghfacts-fail', 'notify-out', 'notify-rc']) rmSync(join(root, f), {force: true});
};
const recorded = (): string[] => readFileSync(calls, 'utf8').split('\n').filter((l) => l !== '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
async function until(cond: () => boolean, ms = 3000): Promise<void> {
  for (const end = Date.now() + ms; !cond(); ) {
    if (Date.now() > end) throw new Error('timed out');
    await sleep(10);
  }
}

test('focus: herdr agent focus on the blocked agent, else a message and no call', async () => {
  reset();
  assert.equal(await fx.run({type: 'focusAgent', lane: lane('checkout-retry')}), 'focused claude-checkout-retry-impl');
  assert.deepEqual(recorded(), ['herdr agent focus claude-checkout-retry-impl']);
  reset();
  assert.equal(await fx.run({type: 'focusAgent', lane: lane('old-a')}), 'no live agent in old-a');
  assert.deepEqual(recorded(), []);
  writeFileSync(join(root, 'herdr-fail'), '');
  assert.equal(await fx.run({type: 'focusAgent', lane: lane('checkout-retry')}), 'could not focus claude-checkout-retry-impl');
});

test('open URL: the browser (GRAPH_BROWSER) runs detached', async () => {
  reset();
  const url = 'https://github.com/example/app/pull/795';
  assert.equal(await fx.run({type: 'openUrl', url}), `opened ${url}`);
  await until(() => recorded().length > 0);
  assert.deepEqual(recorded(), [`browser ${url}`]);
});

test('answer: herdr agent prompt to the orchestrator, as the answer popup sends it', async () => {
  reset();
  const l = lane('checkout-retry');
  assert.equal(await fx.run({type: 'sendAnswer', lane: l, text: 'retry'}), 'answer sent to graph for checkout-retry');
  assert.deepEqual(recorded(), [`herdr agent prompt graph Answer for lane checkout-retry, to: "${l.question}" -- retry`]);
  reset();
  assert.equal(await fx.run({type: 'sendAnswer', lane: {...l, owner: ''}, text: 'retry'}), 'no orchestrator owns checkout-retry; answer in its chat');
  assert.deepEqual(recorded(), []);
  writeFileSync(join(root, 'herdr-fail'), '');
  assert.equal(await fx.run({type: 'sendAnswer', lane: l, text: 'retry'}), 'could not reach graph; answer in its chat');
});

test('type prompt: notify.sh prompt types it without Enter; the footer gets its last line', async () => {
  reset();
  writeFileSync(join(root, 'notify-out'), 'typed /reload-plugins in graph (press Enter there)\n');
  const msg = await fx.run({type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'});
  assert.equal(msg, 'typed /reload-plugins in graph (press Enter there)');
  assert.deepEqual(recorded(), ['notify.sh prompt --session graph --id 1 --index 0']);
});

test('type prompt: a busy orchestrator waits; the retry poll types it later and reports it', async () => {
  reset();
  const later: string[] = [];
  const stop = fx.listen?.((m) => later.push(m));
  writeFileSync(join(root, 'notify-out'), 'waiting: the orchestrator is busy\n');
  writeFileSync(join(root, 'notify-rc'), '1');
  writeFileSync(join(sessions, 'graph.prompt.json'), '{}');
  const msg = await fx.run({type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'});
  assert.equal(msg, 'waiting: the orchestrator is busy');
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
  assert.equal(await fx.run({type: 'closeLane', lane: lane('old-a')}), 'cleared old-a');
  assert.deepEqual(recorded(), ['lane.sh clear --repo /work/example-app --lane old-a']);
  reset();
  assert.equal(await fx.run({type: 'closeLane', lane: lane('sync-timeouts')}), 'asked graph to clean up sync-timeouts');
  assert.match(recorded()[0] ?? '', /^herdr agent prompt graph Clean up lane sync-timeouts \(\/work\/example-app\): .*engine\.sh close --lane sync-timeouts --repo \/work\/example-app --yes/);
  reset();
  assert.equal(await fx.run({type: 'closeLane', lane: {...lane('sync-timeouts'), owner: ''}}), 'no orchestrator owns sync-timeouts; close it in its chat');
  assert.deepEqual(recorded(), []);
});

test('refresh: only ghfacts.sh request (the loop fetches and ticks), never engine.sh, in under 1 s', async () => {
  reset();
  const t0 = Date.now();
  assert.equal(await fx.run({type: 'refresh'}), 'refresh requested; the loop fetches within 5 s');
  assert.ok(Date.now() - t0 < 1000, 'it returns at once');
  assert.deepEqual(recorded(), ['ghfacts.sh request'], 'no engine.sh call, so no tick');
  writeFileSync(join(root, 'ghfacts-fail'), '');
  assert.match(await fx.run({type: 'refresh'}), /could not request a refresh/);
});

test('a slow effect (2 s) does not delay the next key past 33 ms', async () => {
  reset();
  const slow = realEffects({scriptsDir: scripts, sessionDir: sessions, env: {...env, HERDR_SLEEP: '2'}});
  const app = render(<App source={new MockSource(FIXTURE)} effects={slow} size={{columns: 70, rows: 30}} mouse={false} />);
  app.stdin.write('n');
  await sleep(20);
  app.stdin.write('f'); // focus: herdr sleeps 2 s
  await sleep(20);
  const before = app.lastFrame();
  const t0 = performance.now();
  app.stdin.write('j');
  while (app.lastFrame() === before && performance.now() - t0 < 500) await new Promise((r) => setImmediate(r));
  const ms = performance.now() - t0;
  assert.ok(ms <= 33, `the key's frame came after ${ms.toFixed(1)} ms`);
  await until(() => recorded().includes('herdr agent focus claude-checkout-retry-impl'));
  await until(() => /focused claude-checkout-retry-impl/.test(app.lastFrame() ?? ''), 5000);
  app.unmount();
});

test('Enter on a prompt row asks to type that prompt of that needs entry', async () => {
  const seen: unknown[] = [];
  const app = render(<App source={new MockSource(FIXTURE)} effects={{run: async () => 'ok'}} size={{columns: 70, rows: 30}} mouse={false}
    initial={{cursorId: 'Ograph:1:0'}} onEffect={(e) => seen.push(e)} />);
  app.stdin.write('\r');
  await sleep(10);
  assert.deepEqual(seen, [{type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'}]);
  app.unmount();
});

test('dismiss: session.sh del for an orchestrator entry; lane.sh withdraw for a lane question, in the background', async () => {
  reset();
  const orch = await fx.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 1}, title: 'Reload the plugins'});
  assert.equal(orch, 'dismissed "Reload the plugins"');
  assert.deepEqual(recorded(), ['session.sh del --session graph --list needs --id 1']);
  reset();
  const l = lane('checkout-retry');
  const q = await fx.run({type: 'dismiss', target: {kind: 'question', key: laneKey(l), id: 1}, lane: l, title: 'Retry or fail?'});
  assert.equal(q, `question 1 of checkout-retry withdrawn: ${DISMISS_REASON}`);
  await until(() => recorded().length > 0);
  assert.deepEqual(recorded(), [`lane.sh withdraw --repo /work/example-app --lane checkout-retry --id 1 --reason ${DISMISS_REASON}`]);
});
