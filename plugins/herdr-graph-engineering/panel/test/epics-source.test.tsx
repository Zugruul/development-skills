// source/epics-source.ts: when the panel runs `epic.sh show --json`, its limits, what a failed run
// leaves on the screen; and the epics in the snapshot of LiveSource. epic.sh is a small stand-in in
// a temporary folder that counts its runs; the one real run is of this plugin's own script, on an
// empty state folder. Every name is invented.
import assert from 'node:assert/strict';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {after, test} from 'node:test';
import {EpicsSource, type EpicsSourceOptions} from '../src/source/epics-source.js';
import {LiveSource} from '../src/source/live-source.js';
import {runGroup} from '../src/source/proc.js';
import {epic, group, ref, showText} from './epics-fixture.js';

const root = mkdtempSync(join(tmpdir(), 'panel-epics-source-'));
after(() => rmSync(root, {recursive: true, force: true}));
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const ONE = showText({epics: [epic('a', 'Apples', [ref('pick', 'working')])]});
const TWO = showText({epics: [epic('a', 'Apples', [ref('pick', 'needs')])]});

let n = 0;
/** A folder with a lane folder, the state of the epics and a stand-in epic.sh that runs `body` after it noted its run. */
function setup(body: string, opt: Partial<EpicsSourceOptions> = {}) {
  const dir = join(root, `t${(n += 1)}`);
  const lanes = join(dir, 'lanes');
  mkdirSync(join(dir, 'epics'), {recursive: true});
  mkdirSync(lanes);
  const script = join(dir, 'epic.sh');
  writeFileSync(script, `echo "$*" >>"${dir}/runs"\n${body}\n`);
  writeFileSync(join(dir, 'out.json'), ONE);
  let changes = 0;
  const source = new EpicsSource({script, epicsFile: join(dir, 'epics', 'epics.json'), ...opt}, () => { changes += 1; });
  return {
    dir, lanes, source, changes: () => changes, touch: (text: string) => writeFileSync(join(lanes, 'view-epics.json'), text),
    out: (text: string) => writeFileSync(join(dir, 'out.json'), text),
    runs: (): string[] => (existsSync(join(dir, 'runs')) ? readFileSync(join(dir, 'runs'), 'utf8').trim().split('\n') : []),
  };
}
const CAT = 'cat "$(dirname "$0")/out.json"';
async function until(ok: () => boolean, why: string, ms = 5000): Promise<void> {
  const end = Date.now() + ms;
  while (!ok()) {
    if (Date.now() > end) assert.fail(why);
    await sleep(10);
  }
}
const work = (s: EpicsSource): string | undefined => s.current()?.data?.epics[0]?.work;

test('a file of the epics starts one run of epic.sh show --json; nothing changed: no other run', async () => {
  const t = setup(CAT);
  t.touch('{}');
  assert.deepEqual(t.source.current(), {data: null, error: ''}, 'not read yet');
  t.source.setDirs([t.lanes]);
  await until(() => work(t.source) === 'working', 'the first read');
  for (let i = 0; i < 5; i += 1) t.source.check();
  await sleep(50);
  assert.deepEqual(t.runs(), ['show --json']);
  t.out(TWO);
  t.touch('{"changed": 1}');
  t.source.check();
  await until(() => work(t.source) === 'needs', 'the change');
  assert.equal(t.runs().length, 2);
  t.source.close();
});

test('epics.json alone starts a run too (a name, the order, a state)', async () => {
  const t = setup(CAT);
  writeFileSync(join(t.dir, 'epics', 'epics.json'), '{}');
  t.source.setDirs([]);
  await until(() => work(t.source) === 'working', 'the read');
  t.source.close();
});

test('an older engine: no epic.sh, or no file of the epics: nothing runs and there are no epics', async () => {
  const t = setup(CAT);
  await t.source.setDirs([t.lanes]);
  assert.equal(t.source.current(), undefined);
  t.source.refresh();
  await sleep(50);
  assert.deepEqual(t.runs(), []);
  const gone = setup(CAT, {script: join(root, 'no-such', 'epic.sh')});
  gone.touch('{}');
  await gone.source.setDirs([gone.lanes]);
  assert.equal(gone.source.current(), undefined);
  t.source.close();
  gone.source.close();
});

test('two fast changes during a run start at most one more run', async () => {
  const t = setup(`sleep 0.3; ${CAT}`);
  t.touch('1');
  t.source.setDirs([t.lanes]);
  await until(() => t.runs().length === 1, 'the first run starts');
  for (const text of ['22', '333', '4444']) { t.touch(text); t.source.check(); }
  t.source.refresh();
  await until(() => t.runs().length === 2, 'the one more run');
  await sleep(700);
  assert.equal(t.runs().length, 2);
  t.source.close();
});

test('a failed run keeps the old data and says why; the next change reads again; r reads again too', async () => {
  const t = setup(`[ -s "$(dirname "$0")/out.json" ] || { echo "no lock" >&2; exit 3; }; ${CAT}`);
  t.touch('1');
  t.source.setDirs([t.lanes]);
  await until(() => work(t.source) === 'working', 'the first read');
  t.out('');
  t.touch('22');
  t.source.check();
  await until(() => t.source.current()?.error !== '', 'the reason');
  assert.equal(t.source.current()?.error, 'epic.sh: no lock');
  assert.equal(work(t.source), 'working', 'the last good data stays');
  t.out(TWO);
  t.source.refresh();
  await until(() => work(t.source) === 'needs', 'r tries again');
  assert.equal(t.source.current()?.error, '');
  t.source.close();
});

test('the first read fails: no data, the reason', async () => {
  const t = setup('exit 4');
  t.touch('1');
  t.source.setDirs([t.lanes]);
  await until(() => t.source.current()?.error !== '', 'the reason');
  assert.deepEqual(t.source.current(), {data: null, error: 'epic.sh: exit 4'});
  t.source.close();
});

test('the limits: a run that takes too long, too much output and no JSON keep the old data', async () => {
  const why = async (body: string, opt: Partial<EpicsSourceOptions>): Promise<string> => {
    const t = setup(`if [ "$(wc -l <"$(dirname "$0")/runs")" -gt 1 ]; then ${body}; else ${CAT}; fi`, opt);
    t.touch('1');
    t.source.setDirs([t.lanes]);
    await until(() => work(t.source) === 'working', 'the first read');
    t.source.refresh();
    await until(() => t.source.current()?.error !== '', body);
    assert.equal(work(t.source), 'working');
    t.source.close();
    return t.source.current()?.error ?? '';
  };
  assert.equal(await why('sleep 20', {timeoutMs: 1000}), 'epic.sh took more than 1 s');
  assert.equal(await why('head -c 40000 /dev/zero', {maxBytes: 20000}), 'epic.sh gave more than 20000 bytes');
  assert.match(await why('echo "{ cut"', {}), /^the answer of epic.sh cannot be read: /);
});

test('the same answer again changes nothing on the screen; after close no answer arrives', async () => {
  const t = setup(CAT);
  t.touch('1');
  t.source.setDirs([t.lanes]);
  await until(() => work(t.source) === 'working', 'the first read');
  const before = t.changes();
  const data = t.source.current();
  t.source.refresh();
  await until(() => t.runs().length === 2, 'the second run');
  await sleep(100);
  assert.equal(t.changes(), before);
  assert.equal(t.source.current(), data);
  t.source.refresh();
  t.source.close();
  await sleep(150);
  assert.equal(t.changes(), before);
});

test('every file of the epics goes away: no epics, so no tab', async () => {
  const t = setup(CAT);
  t.touch('1');
  t.source.setDirs([t.lanes]);
  await until(() => work(t.source) === 'working', 'the first read');
  rmSync(join(t.lanes, 'view-epics.json'));
  await t.source.check();
  assert.equal(t.source.current(), undefined);
  t.source.close();
});

test('LiveSource: the epics are in the snapshot, a changed file reads them on its poll, and refresh reads them', async () => {
  const t = setup(CAT);
  t.source.close();
  t.touch('1');
  const live = new LiveSource({laneDirs: [t.lanes], sessionDir: join(t.dir, 'sessions'), ghStatusPath: join(t.dir, 'gh.json'), sessionToJson: async (s) => s,
    pollMs: 50, debounceMs: 10, watch: false, clockMs: 30_000, epics: {script: join(t.dir, 'epic.sh'), epicsFile: join(t.dir, 'epics', 'epics.json')}});
  const at = (): string | undefined => live.current().epics?.data?.epics[0]?.work;
  await until(() => at() === 'working', 'the first read');
  t.out(TWO);
  t.touch('22');
  await until(() => at() === 'needs', 'the change');
  t.out(ONE);
  live.refresh();
  await until(() => at() === 'working', 'r');
  live.close();
  const none = new LiveSource({laneDirs: [t.lanes], sessionDir: join(t.dir, 'sessions'), ghStatusPath: join(t.dir, 'gh.json'), sessionToJson: async (s) => s,
    pollMs: 50, debounceMs: 10, watch: false, clockMs: 30_000});
  assert.equal('epics' in none.current(), false);
  none.close();
});

test('the real epic.sh show --json passes the panel parser', async (ctx) => {
  // through the node_modules link to the real plugin folder: the gate runs the tests in a copy of panel/
  const scripts = fileURLToPath(new URL('../../scripts/', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`));
  if ((await runGroup('bash', ['-c', 'command -v jq yq git'], {timeoutMs: 5000})).code !== 0) { ctx.skip('needs jq, yq and git'); return; }
  const home = join(root, 'home');
  const repo = join(root, 'orchard');
  mkdirSync(join(home, 'state', 'herdr-graph', 'epics'), {recursive: true});
  await runGroup('git', ['init', '-q', repo], {timeoutMs: 5000});
  const env = {...process.env, HOME: home, XDG_STATE_HOME: join(home, 'state'), XDG_CONFIG_HOME: join(home, 'config'), HERDR_ENV: ''};
  writeFileSync(join(home, 'state', 'herdr-graph', 'repos'), `${repo}\n`);
  mkdirSync(join(repo, '.git', 'herdr-graph'), {recursive: true});
  const file = {initiatives: [{id: 'green', name: 'A green garden', state: 'open'}], epics: [{id: 'a', name: 'Apples', done: 'The basket is full.', initiative: 'green', state: 'open'}]};
  writeFileSync(join(home, 'state', 'herdr-graph', 'epics', 'epics.yaml'), JSON.stringify(file));
  writeFileSync(join(home, 'state', 'herdr-graph', 'epics', 'epics.json'), JSON.stringify(file));
  const g = group('a', 'a', [ref('pick', 'done', {root: undefined, repo: undefined}), ref('wash', 'closed', {root: undefined, repo: undefined})]);
  writeFileSync(join(repo, '.git', 'herdr-graph', 'view-epics.json'), JSON.stringify({view_version: 1, root: repo, repo: 'orchard', epics: [g]}));
  const source = new EpicsSource({script: join(scripts, 'epic.sh'), epicsFile: join(home, 'state', 'herdr-graph', 'epics', 'epics.json'), env}, () => undefined);
  source.setDirs([join(repo, '.git', 'herdr-graph')]);
  await until(() => source.current()?.data !== null || source.current()?.error !== '', 'an answer', 10_000);
  assert.equal(source.current()?.error, '');
  const d = source.current()?.data;
  assert.deepEqual(d?.initiatives, [{id: 'green', name: 'A green garden'}]);
  assert.deepEqual([d?.epics[0]?.name, d?.epics[0]?.done, d?.epics[0]?.known], ['Apples', 'The basket is full.', true]);
  assert.deepEqual([d?.epics[0]?.closed, d?.epics[0]?.total], [1, 2], 'a done task that is not closed is not in the count');
  source.close();
});
