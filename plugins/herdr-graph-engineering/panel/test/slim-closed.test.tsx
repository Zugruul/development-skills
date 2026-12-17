// The slim view (view-panel.json): the panel reads CLOSED lanes as summaries and
// loads a closed lane's full record from view.json only while the user has it open.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, readFileSync, renameSync, rmSync, utimesSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import type {Effects} from '../src/source/effects.js';
import {slowNode} from '../src/model/stats.js';
import {statsLines} from '../src/model/stats-cells.js';
import {FileSource} from '../src/source/file-source.js';
import {App, WANT_REST_MS} from '../src/ui/App.js';
import {OK} from './ok.js';

const quiet: Effects = {run: async () => OK};
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const wait = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const NO_WATCH = {debounceMs: 20, pollMs: 60_000, watch: false};

const IDEA = `${'a long idea, '.repeat(30)}ENDMARK`;
const closedAt = (i: number): string => new Date(Date.UTC(2026, 10, 1) + i * 60_000).toISOString().replace('.000', '');

/** A closed lane as view.json holds it: the heavy fields too. */
function fullClosed(i: number): Record<string, unknown> {
  return {view_version: 1, lane: `old-${i}`, repo: '/r', root: '/r', pattern_name: 'pair', section: 'closed', state: 'closed', branch: `feat/old-${i}`,
    idea: IDEA, why: 'closed: done', closed: closedAt(i), lane_file: `/r/closed/old-${i}.yaml`, recent: ['2026-11-01T10:00:00Z a line'],
    prs: [{number: i, url: `https://example.invalid/pr/${i}`, state: 'MERGED', isDraft: false, reviewDecision: '', mergedAt: null}],
    nodes: [{node: 'impl', status: 'done', agent: 'impl-agent', result: 'pass', runs: [{s: '2026-11-01T10:00:00Z', e: '2026-11-01T10:20:00Z', result: 'pass'}], runs_total: 1}],
    audit: Array.from({length: 69}, (_, k) => `2026-11-01T10:00:00Z audit line ${k}`), history: 69,
    decisions: [{id: 1, at: '2026-11-01T10:00:00Z', tier: '2', class: 'merge', node: 'impl', what: 'merged', why: 'green', source: 'afk'}], decisions_total: 1};
}

/** The same lane as the engine's view-panel.json holds it (src/view.sh view_slim). */
function slimClosed(i: number): Record<string, unknown> {
  const f = fullClosed(i);
  return {view_version: 1, slim: true, lane: f['lane'], repo: '/r', root: '/r', pattern_name: 'pair', section: 'closed', state: 'closed', branch: f['branch'],
    idea: IDEA.slice(0, 200), why: f['why'], closed: f['closed'], lane_file: f['lane_file'], recent: f['recent'], prs: f['prs'],
    nodes: [{node: 'impl', status: 'done', runs: [{s: '2026-11-01T10:00:00Z', e: '2026-11-01T10:20:00Z', result: 'pass'}], runs_total: 1}]};
}

const working = {view_version: 1, lane: 'live-one', repo: '/r', root: '/r', pattern_name: 'pair', section: 'working', nodes: []};

function folder(n = 200): string {
  const dir = mkdtempSync(join(tmpdir(), 'panel-slim-test-'));
  const write = (name: string, lanes: unknown): void => {
    writeFileSync(join(dir, `${name}.tmp`), JSON.stringify(lanes));
    renameSync(join(dir, `${name}.tmp`), join(dir, name));
  };
  write('view.json', [working, ...Array.from({length: n}, (_, i) => fullClosed(i))]);
  write('view-panel.json', [working, ...Array.from({length: n}, (_, i) => slimClosed(i))]);
  return dir;
}

test('FileSource reads view-panel.json: every lane, the closed ones marked slim', () => {
  const dir = folder();
  try {
    const lanes = new FileSource([dir], NO_WATCH).current().lanes;
    assert.equal(lanes.length, 201);
    const old = lanes.find((l) => l.lane === 'old-7');
    assert.equal(old?.slim, true, 'a closed lane from view-panel.json is a summary');
    assert.equal(old?.audit, undefined, 'without its audit lines');
    assert.equal(old?.closed, closedAt(7));
    assert.equal(lanes.find((l) => l.lane === 'live-one')?.slim, undefined, 'an open lane is whole');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('a view-panel.json older than view.json by over 30 s is not read (an engine that no longer writes it)', () => {
  const dir = folder(3);
  try {
    const old = (Date.now() - 120_000) / 1000;
    utimesSync(join(dir, 'view-panel.json'), old, old);
    const lanes = new FileSource([dir], NO_WATCH).current().lanes;
    assert.equal(lanes.find((l) => l.lane === 'old-1')?.slim, undefined, 'view.json is read');
    assert.equal(lanes.find((l) => l.lane === 'old-1')?.audit?.length, 69);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('without view-panel.json, view.json is read as before', () => {
  const dir = folder(3);
  try {
    rmSync(join(dir, 'view-panel.json'));
    assert.equal(new FileSource([dir], NO_WATCH).current().lanes.find((l) => l.lane === 'old-2')?.idea, IDEA);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('want: an open closed lane gets its full record from view.json; dropped, it is a summary again', async () => {
  const dir = folder();
  try {
    const source = new FileSource([dir], NO_WATCH);
    const seen: number[] = [];
    const stop = source.subscribe((s) => seen.push(s.lanes.length));
    try {
    await source.want(['/r#old-7']);
    const lanes = source.current().lanes;
    const open = lanes.find((l) => l.lane === 'old-7');
    assert.equal(open?.slim, undefined, 'the opened lane is whole');
    assert.equal(open?.idea, IDEA);
    assert.equal(open?.audit?.length, 69);
    assert.equal(open?.decisions?.length, 1);
    assert.equal(lanes.find((l) => l.lane === 'old-8')?.slim, true, 'the others stay summaries');
    assert.equal(lanes.length, 201, 'no lane is added or lost');
    assert.ok(seen.length >= 1, 'the change is sent to the listeners');
    await source.want([]);
    assert.equal(source.current().lanes.find((l) => l.lane === 'old-7')?.slim, true, 'closed again: a summary');
    } finally { stop(); }
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('want: an open lane, a key that is not slim or a missing view.json change nothing', async () => {
  const dir = folder(3);
  try {
    const source = new FileSource([dir], NO_WATCH);
    const before = source.current();
    await source.want(['/r#live-one', '/r#nope']);
    assert.equal(source.current(), before, 'no new snapshot');
    rmSync(join(dir, 'view.json'));
    await source.want(['/r#old-1']);
    assert.equal(source.current().lanes.find((l) => l.lane === 'old-1')?.slim, true, 'the summary stays');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('the panel draws the CLOSED rows from the summaries and opens one in full', async () => {
  const dir = folder();
  const after: Array<() => void> = [];
  try {
    const source = new FileSource([dir], NO_WATCH);
    const app = render(<App source={source} effects={quiet} size={{columns: 130, rows: 40}} mouse={false} />);
    after.push(() => app.unmount());
    await wait(20);
    let frame = strip(app.lastFrame());
    assert.match(frame, /CLOSED \(200\)/, `the CLOSED header counts every closed lane:\n${frame}`);
    assert.match(frame, /▸ old-199\s+pair · r/, 'the newest closed lane is a folded row');
    assert.match(frame, /195 more/, 'the rest are behind "more"');
    assert.ok(source.current().lanes.filter((l) => l.section === 'closed').every((l) => l.slim === true), 'nothing open: every closed lane is a summary');
    // the cursor on the newest closed lane, Enter opens its detail, 4 its info tab: the full idea
    const second = new FileSource([dir], NO_WATCH);
    const open = render(<App source={second} effects={quiet} size={{columns: 130, rows: 40}} mouse={false} initial={{cursorId: 'L/r#old-199'}} />);
    after.push(() => open.unmount());
    await wait(20);
    open.stdin.write('\r');
    await wait(20);
    open.stdin.write('4');
    // the source reads the full record once the cursor rests; the read is asynchronous: at most 5 s
    await wait(WANT_REST_MS);
    for (let i = 0; i < 500 && !strip(open.lastFrame()).includes('ENDMARK'); i++) await wait(10);
    frame = strip(open.lastFrame());
    assert.match(frame, /ENDMARK/, `the info tab shows the full idea, from view.json:\n${frame}`);
    assert.equal(second.current().lanes.find((l) => l.lane === 'old-199')?.slim, undefined, 'the open lane is whole in the source');
    assert.equal(second.current().lanes.find((l) => l.lane === 'old-198')?.slim, true, 'the others stay summaries');
  } finally { for (const f of after) f(); rmSync(dir, {recursive: true, force: true}); }
});

// Review round 1: the readers over all shown lanes (the stats popup, the slow mark) give the same
// answer from the summaries as from view.json, before and after a lane is opened; the summaries
// come from the real view_slim (scripts/src/view.sh).
const VIEW_SH = fileURLToPath(new URL('../../scripts/src/view.sh', import.meta.url));
const NOW = '2026-11-02T12:00:00Z';
const at = (min: number): string => new Date(Date.UTC(2026, 10, 1, 10) + min * 60_000).toISOString().replace('.000', '');

/** view.json with closed lanes that carry checks and 10 runs of impl (5 of 1 min, then 5 of 50 min), and a running impl at 40 min. */
function statsFolder(): string {
  const dir = mkdtempSync(join(tmpdir(), 'panel-slim-stats-'));
  const runs = [...Array.from({length: 5}, (_, k) => ({s: at(k * 100), e: at(k * 100 + 1), result: 'pass'})),
    ...Array.from({length: 5}, (_, k) => ({s: at(1000 + k * 100), e: at(1000 + k * 100 + 50), result: 'pass'}))];
  const closed = (i: number, checks: unknown): Record<string, unknown> => ({...fullClosed(i),
    prs: [{number: i, url: `https://example.invalid/pr/${i}`, state: 'MERGED', isDraft: false, reviewDecision: '', mergedAt: null, checks}],
    nodes: [{node: 'impl', status: 'done', result: 'pass', runs, runs_total: 10}]});
  const passing = Array.from({length: 8}, (_, k) => ({name: `ok ${k}`, status: 'COMPLETED', conclusion: 'SUCCESS', detailsUrl: 'u'}));
  const lanes = [
    {...working, nodes: [{node: 'impl', status: 'running', started_at: new Date(Date.parse(NOW) - 40 * 60_000).toISOString().replace('.000', '')}]},
    closed(1, [{name: 'tests', status: 'COMPLETED', conclusion: 'FAILURE', detailsUrl: 'u'}, ...passing]),
    closed(2, 'fail'),
    closed(3, [{context: 'ci/x', state: 'ERROR', targetUrl: 'u'}, {context: 'ci/y', state: 'SUCCESS'}]),
    closed(4, passing),
  ];
  writeFileSync(join(dir, 'view.json'), JSON.stringify(lanes));
  writeFileSync(join(dir, 'view-panel.json'), execFileSync('bash', ['-c', 'source "$1" && view_slim "$2"', '_', VIEW_SH, join(dir, 'view.json')]));
  return dir;
}

const statsText = (s: FileSource): string => statsLines({...s.current(), now: NOW, writtenAt: NOW}, 200).map((l) => l.map((x) => x.text).join('')).join('\n');
const slowOf = (s: FileSource) => {
  const lanes = s.current().lanes;
  const live = lanes.find((l) => l.lane === 'live-one');
  const node = live?.nodes[0];
  return live && node ? slowNode(live, node, lanes, NOW) : 'no node';
};

test('the stats popup reads the same from the summaries as from view.json, before and after want', async () => {
  const dir = statsFolder();
  try {
    const slim = new FileSource([dir], NO_WATCH);
    assert.equal(slim.current().lanes.find((l) => l.lane === 'old-1')?.slim, true, 'the summaries are read');
    const d = mkdtempSync(join(tmpdir(), 'panel-slim-full-'));
    writeFileSync(join(d, 'view.json'), readFileSync(join(dir, 'view.json')));
    const full = statsText(new FileSource([d], NO_WATCH));
    rmSync(d, {recursive: true, force: true});
    assert.match(full, /failed checks\s+3/, `view.json counts 3 failed checks:\n${full}`);
    assert.equal(statsText(slim), full, 'nothing open: the same stats');
    await slim.want(['/r#old-1']);
    assert.equal(slim.current().lanes.find((l) => l.lane === 'old-1')?.slim, undefined, 'old-1 is open');
    assert.equal(statsText(slim), full, 'a lane open: the same stats');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('the slow mark of a running node is the same from the summaries as from view.json, before and after want', async () => {
  const dir = statsFolder();
  try {
    const slim = new FileSource([dir], NO_WATCH);
    const d = mkdtempSync(join(tmpdir(), 'panel-slim-full-'));
    writeFileSync(join(d, 'view.json'), readFileSync(join(dir, 'view.json')));
    const full = slowOf(new FileSource([d], NO_WATCH));
    rmSync(d, {recursive: true, force: true});
    assert.equal(full, null, 'from view.json: 40 min is not over twice the median of 10 runs');
    assert.deepEqual(slowOf(slim), full, 'nothing open: the same mark');
    await slim.want(['/r#old-2']);
    assert.deepEqual(slowOf(slim), full, 'a lane open: the same mark');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('5 quick cursor moves over CLOSED rows ask the source for one open set, not 5', async () => {
  const dir = folder();
  const after: Array<() => void> = [];
  try {
    const inner = new FileSource([dir], NO_WATCH);
    const calls: string[][] = [];
    const source = {current: () => inner.current(), subscribe: (f: Parameters<FileSource['subscribe']>[0]) => inner.subscribe(f),
      want: (keys: readonly string[]) => { calls.push([...keys]); inner.want(keys); }};
    const app = render(<App source={source} effects={quiet} size={{columns: 130, rows: 40}} mouse={false} initial={{cursorId: 'L/r#old-199'}} />);
    after.push(() => app.unmount());
    await wait(300);
    calls.length = 0;
    for (const k of ['j', 'j', 'j', 'j', 'k']) { app.stdin.write(k); await wait(10); }
    await wait(300);
    for (let i = 0; i < 500 && inner.current().lanes.find((l) => l.lane === 'old-196')?.slim; i++) await wait(10);
    assert.ok(calls.length <= 1, `at most one want after the moves, got ${calls.length}: ${JSON.stringify(calls)}`);
    assert.deepEqual(calls.at(-1), ['/r#old-196'], 'the last lane under the cursor is the one open');
    assert.equal(inner.current().lanes.find((l) => l.lane === 'old-196')?.slim, undefined, 'it is whole');
  } finally { for (const f of after) f(); rmSync(dir, {recursive: true, force: true}); }
});

test('a new facts fetch alone (the summary\'s gh) does not read the open lane\'s full record again', async () => {
  const dir = folder(3);
  try {
    const source = new FileSource([dir], NO_WATCH);
    await source.want(['/r#old-1']);
    assert.equal(source.current().lanes.find((l) => l.lane === 'old-1')?.idea, IDEA, 'open: the full idea');
    // view.json changes, but the summary only in its gh: the full record already read stays
    const lanes = JSON.parse(readFileSync(join(dir, 'view.json'), 'utf8')) as Array<Record<string, unknown>>;
    writeFileSync(join(dir, 'view.json'), JSON.stringify(lanes.map((l) => (l['lane'] === 'old-1' ? {...l, idea: 'REREAD'} : l))));
    const slim = JSON.parse(readFileSync(join(dir, 'view-panel.json'), 'utf8')) as Array<Record<string, unknown>>;
    const gh = {fetched_at: '2026-11-02T10:00:00Z', ok_at: '2026-11-02T10:00:00Z', stale_since: null, backoff_until: null, error: null};
    writeFileSync(join(dir, 'view-panel.json'), JSON.stringify(slim.map((l) => ({...l, gh}))));
    const later = (Date.now() + 5_000) / 1000;
    utimesSync(join(dir, 'view-panel.json'), later, later);
    await source.refresh();
    assert.equal(source.current().lanes.find((l) => l.lane === 'old-1')?.gh?.fetched_at, undefined, 'the open lane shows its full record');
    assert.equal(source.current().lanes.find((l) => l.lane === 'old-1')?.idea, IDEA, 'view.json is not read again');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});
