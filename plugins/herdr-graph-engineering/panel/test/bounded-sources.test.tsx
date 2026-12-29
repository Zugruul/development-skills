// PR 2 of the panel UX plan, steps 8 and 9: the reads that had no limit use readBounded
// (view.json 8 MiB, status.json 64 KiB, session files 1 MiB), a session file reaches yq only
// as a bounded snapshot on standard input (never as a path), and the opener refuses a path
// that is not a regular file before it starts.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, unlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {FIXTURE} from '../src/model/fixture.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {FileSource, VIEW_MAX} from '../src/source/file-source.js';
import {LiveSource, SESSION_MAX, STATUS_MAX, type LiveSourceOptions} from '../src/source/live-source.js';
import {yamlToJson} from '../src/source/yq.js';
import {budget} from './budget.js';
import {livePane} from './live-pane.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const folder = (): string => mkdtempSync(join(tmpdir(), 'panel-bounded-src-'));
const hasMkfifo = spawnSync('mkfifo', ['--version']).status === 0;

function put(path: string, text: string): void {
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}

async function until(source: LiveSource, ok: (s: ViewSnapshot) => boolean, ms: number, why: string): Promise<ViewSnapshot> {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (ok(source.current())) return source.current();
    await sleep(20);
  }
  throw new Error(`${why}: ${JSON.stringify({needs: source.current().needs, problems: source.current().problems, ghStale: source.current().ghStale})}`);
}

function options(root: string, extra: Partial<LiveSourceOptions>): LiveSourceOptions {
  return {
    sessionDir: join(root, 'sessions'),
    ghStatusPath: join(root, 'gh', 'status.json'),
    sessionToJson: async (text) => text, // the test's session files are JSON already
    pollMs: 50,
    debounceMs: 10,
    watch: false,
    clockMs: 30_000,
    ...extra,
  };
}

test('limits: view.json 8 MiB, status.json 64 KiB, session files 1 MiB', () => {
  assert.deepEqual([VIEW_MAX, STATUS_MAX, SESSION_MAX], [8 * 1024 ** 2, 64 * 1024, 1024 ** 2]);
});

test('a 9 MiB view.json is a file problem; the last good lanes stay', async () => {
  const dir = folder();
  try {
    put(join(dir, 'view.json'), JSON.stringify(FIXTURE.lanes));
    const source = new FileSource([dir], {debounceMs: 10, pollMs: 60_000, watch: false});
    const before = source.current().lanes.length;
    assert.ok(before > 0);
    put(join(dir, 'view.json'), JSON.stringify([{lane: 'x', section: 'working', pad: 'x'.repeat(9 * 1024 ** 2)}]));
    await source.refresh();
    const snap = source.current();
    assert.equal(snap.lanes.length, before, 'the last good lanes stay');
    assert.match((snap.problems ?? []).join('\n'), /view\.json over 8 MiB \(last good view kept\)/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a view.json that is a FIFO is refused at once; the last good lanes stay', {skip: !hasMkfifo && 'needs mkfifo'}, async () => {
  const dir = folder();
  try {
    put(join(dir, 'view.json'), JSON.stringify(FIXTURE.lanes));
    const source = new FileSource([dir], {debounceMs: 10, pollMs: 60_000, watch: false});
    unlinkSync(join(dir, 'view.json'));
    spawnSync('mkfifo', [join(dir, 'view.json')]);
    const t0 = performance.now();
    await source.refresh();
    assert.ok(performance.now() - t0 < budget(100));
    assert.equal(source.current().lanes.length, FIXTURE.lanes.length);
    assert.match((source.current().problems ?? []).join('\n'), /not a regular file/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('session files: the reader gets the text, never the path; over 1 MiB keeps the last needs and names the file', async () => {
  const root = folder();
  const sessions = join(root, 'sessions');
  try {
    mkdirSync(sessions);
    const file = join(sessions, 'orch.yaml');
    const text = JSON.stringify({needs: [{id: 3, person: 'access', text: 'pick one'}]});
    put(file, text);
    const seen: string[] = [];
    const source = new LiveSource(options(root, {laneDirs: [], sessionToJson: async (t) => { seen.push(t); return t; }}));
    await until(source, (s) => s.needs.length === 1, 1000, 'the need is read');
    assert.deepEqual(seen, [text], 'the reader got the file text');
    put(file, JSON.stringify({needs: [{id: 3, person: 'access', text: 'x'.repeat(2 * 1024 ** 2)}]}));
    await until(source, (s) => (s.problems ?? []).some((p) => p.includes('orch.yaml')), 1000, 'a 2 MiB session file is named');
    assert.match((source.current().problems ?? []).join('\n'), /session file over 1 MiB \(last needs kept\): .*orch\.yaml/);
    assert.equal(source.current().needs[0]?.text, 'pick one', 'the last needs stay');
    assert.equal(seen.length, 1, 'the reader never saw the large file');
    put(file, text.replace('pick one', 'pick two'));
    await until(source, (s) => s.needs[0]?.text === 'pick two' && !(s.problems ?? []).some((p) => p.includes('orch.yaml')), 1000, 'a good file clears the problem');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('a session file replaced by a FIFO is refused at the handle check without blocking; the last needs stay', {skip: !hasMkfifo && 'needs mkfifo'}, async () => {
  const root = folder();
  const sessions = join(root, 'sessions');
  try {
    mkdirSync(sessions);
    const file = join(sessions, 'orch.yaml');
    put(file, JSON.stringify({needs: [{id: 1, person: 'access', text: 'keep me'}]}));
    const source = new LiveSource(options(root, {laneDirs: []}));
    await until(source, (s) => s.needs.length === 1, 1000, 'the need is read');
    unlinkSync(file);
    spawnSync('mkfifo', [file]);
    // the event loop keeps running: a timer set now fires on time
    const t0 = performance.now();
    await sleep(10);
    await until(source, (s) => (s.problems ?? []).some((p) => p.includes('not a regular file')), 1000, 'the FIFO is named');
    assert.ok(performance.now() - t0 < budget(1000));
    assert.equal(source.current().needs[0]?.text, 'keep me');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('status.json over 64 KiB keeps the last stale line', async () => {
  const root = folder();
  try {
    mkdirSync(join(root, 'gh'));
    const status = join(root, 'gh', 'status.json');
    const stale = {stale_since: '2026-12-01T10:00:00Z', error: 'boom', backoff_until: '2026-12-01T10:05:00Z'};
    put(status, JSON.stringify(stale));
    const source = new LiveSource(options(root, {laneDirs: []}));
    const first = source.current().ghStale;
    assert.match(first ?? '', /boom/);
    put(status, JSON.stringify({...stale, error: 'other', pad: 'x'.repeat(70 * 1024)}));
    await sleep(200);
    assert.equal(source.current().ghStale, first, 'a status.json over the limit keeps the last line');
    source.close();
  } finally { rmSync(root, {recursive: true, force: true}); }
});

test('yq gets the session text on standard input and never a path', async () => {
  const dir = folder();
  try {
    const args = join(dir, 'args');
    const yq = join(dir, 'yq');
    writeFileSync(yq, `#!/usr/bin/env bash\nprintf '%s\\n' "$@" > '${args}'\nfor a in "$@"; do [ "$a" != - ] && [ -e "$a" ] && { echo "got a path: $a" >&2; exit 9; }; done\ninput=$(cat)\nprintf '{"echo": %s}\\n' "$(printf '%s' "$input" | wc -c)"\n`);
    chmodSync(yq, 0o755);
    const out = await yamlToJson('needs: []\n', yq);
    assert.equal(out.trim(), '{"echo": 9}', 'the 10 bytes arrived ($(cat) drops the last newline)');
    assert.deepEqual(readFileSync(args, 'utf8').trim().split('\n'), ['-o=json', '-p=yaml', '-']);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('the opener refuses a path that is not a regular file before it starts', async () => {
  const dir = folder();
  try {
    const mark = join(dir, 'opened');
    const browser = join(dir, 'browser');
    writeFileSync(browser, `#!/usr/bin/env bash\necho "$1" >> '${mark}'\n`);
    chmodSync(browser, 0o755);
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, ...livePane(dir), GRAPH_BROWSER: browser}});
    mkdirSync(join(dir, 'sub'));
    const folderOpen = await fx.run({type: 'openUrl', url: join(dir, 'sub')});
    assert.deepEqual([folderOpen.ok, folderOpen.message], [false, `could not open ${join(dir, 'sub')}: not a regular file`]);
    const gone = await fx.run({type: 'openUrl', url: join(dir, 'gone.md')});
    assert.match(gone.message, /could not open .*gone\.md: no such file/);
    if (hasMkfifo) {
      spawnSync('mkfifo', [join(dir, 'p.md')]);
      const fifo = await fx.run({type: 'openUrl', url: join(dir, 'p.md')});
      assert.equal(fifo.ok, false);
    }
    assert.equal(existsSync(mark), false, 'the opener never started');
    writeFileSync(join(dir, 'r.md'), '# r');
    const good = await fx.run({type: 'openUrl', url: join(dir, 'r.md')});
    assert.equal(good.ok, true);
    const url = await fx.run({type: 'openUrl', url: 'https://example.com/x'});
    assert.equal(url.ok, true, 'a URL goes to the opener as before');
    assert.deepEqual(readFileSync(mark, 'utf8').trim().split('\n'), [join(dir, 'r.md'), 'https://example.com/x']);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
