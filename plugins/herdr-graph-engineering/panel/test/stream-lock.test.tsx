// The lock of protected streams in the panel (references/data-rules.md, "The data pane"): the same table
// of cases as the scripts (tests/section-streamlocktable.sh), so the two copies of the rule agree; and what
// only the panel has: a read of a cleared file that fails, a view that cannot be read, and pause.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {freezeLanes} from '../src/model/data-view.js';
import {historyFrom, markFor} from '../src/model/stream-history.js';
import {readBoundedSync} from '../src/source/bounded-read.js';
import {clearedLane, LaneMarks} from '../src/source/lane-marks.js';
import {RepoStreams} from '../src/source/repo-streams.js';
import {DataApp} from '../src/ui/DataApp.js';
import {settle as sleep} from './budget.js';

interface CaseLane { at: 'open' | 'closed' | 'cleared'; created?: string; tags?: string[] | null; broken?: boolean | string }
interface Case { name: string; lanes: CaseLane[]; stream: string | null; class: object | string | null; locked: boolean; tags?: boolean }
const TABLE = JSON.parse(readFileSync(fileURLToPath(new URL('../../tests/fixtures/stream-lock.json', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`)), 'utf8')) as
  {words: {tags: string; no_tags: string}; broken_files: Record<string, string>; whole_files: Record<string, string>; cases: Case[]};
const TEXTS: Record<string, string> = {...TABLE.broken_files, ...TABLE.whole_files};
/** Each text of the fixture as a cleared file, with a stream older than the closed plain lane: a broken one locks, a whole one does not. */
const TEXT_CASES: Case[] = Object.keys(TEXTS).map((k) => ({
  name: `an older stream after a cleared file, ${k}`, stream: '2026-12-02T15:00:00Z', class: null, locked: k in TABLE.broken_files, tags: false,
  lanes: [{at: 'cleared', broken: k}, {at: 'closed', created: '2026-12-04T10:00:00Z', tags: null}],
}));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const yaml = (l: CaseLane): string =>
  `lane: mon\n${l.created ? `created: "${l.created}"\n` : ''}${l.tags ? `data:\n  tags:\n${l.tags.map((t) => `    - ${t}\n`).join('')}` : ''}state: closed\n`;
/** The text of a cleared file: a text of the fixture as it is (true: the first broken one), else a file of the lane. */
const textOf = (l: CaseLane): string => (l.broken ? TEXTS[l.broken === true ? Object.keys(TABLE.broken_files)[0] ?? '' : l.broken] ?? '' : yaml(l));

/** The repository of a case, as the engine and the scripts leave it: the view, the cleared files, the stream. */
function repoOf(c: Case): string {
  const common = mkdtempSync(join(tmpdir(), 'sl-'));
  const graph = join(common, 'herdr-graph');
  const cleared = join(graph, 'closed', 'cleared');
  const dir = join(graph, 'streams', 'lanes', 'mon', 's', 'st');
  mkdirSync(cleared, {recursive: true});
  mkdirSync(dir, {recursive: true});
  const view: object[] = [{view_version: 1, lane: 'other', section: 'working', created: '2026-12-01T00:00:00Z', data: null}];
  let n = 0;
  for (const l of c.lanes) {
    if (l.at === 'cleared') { n++; writeFileSync(join(cleared, n === 1 ? 'mon.yaml' : `mon.${n}.yaml`), textOf(l)); continue; }
    const data = l.tags ? {tags: l.tags} : null;
    view.push(l.broken ? {view_version: 1, lane: 'mon', section: 'not migrated', error: 'not migrated: x', nodes: []}
      : l.at === 'open' ? {view_version: 1, lane: 'mon', section: 'monitoring', created: l.created, data}
        : {view_version: 1, slim: true, lane: 'mon', section: 'closed', created: l.created, ...(data ? {data} : {})});
  }
  writeFileSync(join(graph, 'view-panel.json'), JSON.stringify(view));
  writeFileSync(join(dir, 'meta.json'), JSON.stringify({kind: 'log', title: 'hidden-title', ...(c.stream ? {created: c.stream} : {})}));
  writeFileSync(join(dir, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: 1796400000000, level: 'info', msg: 'hidden-text'})}\n`);
  if (c.class !== null) writeFileSync(join(dir, 'class.json'), typeof c.class === 'string' ? c.class : JSON.stringify(c.class));
  return common;
}
async function frameOf(common: string): Promise<string> {
  const feed = new RepoStreams(common, {watch: false, pollMs: 30, gapMs: 10});
  const r = render(<DataApp repo={common} feedFor={() => feed} select={null} initialLane="mon" size={{columns: 120, rows: 40}} onClose={() => {}} />);
  try { await sleep(150); return strip(r.lastFrame()); } finally { r.unmount(); feed.stop(); }
}

for (const c of [...TABLE.cases, ...TEXT_CASES]) {
  test(`stream lock: ${c.name}`, async () => {
    const common = repoOf(c);
    try {
      const f = await frameOf(common);
      if (c.locked) {
        assert.ok(f.includes(c.tags ? TABLE.words.tags : TABLE.words.no_tags), f);
        assert.doesNotMatch(f, /hidden/);
      } else assert.match(f, /hidden-text/);
    } finally { rmSync(common, {recursive: true, force: true}); }
  });
}

test('stream lock: a cleared file whose read fails locks the stream, and is read again at the next pass', async () => {
  const common = repoOf({name: '', lanes: [], stream: '2026-12-02T15:00:00Z', class: null, locked: true});
  const f = join(common, 'herdr-graph', 'closed', 'cleared', 'mon.yaml');
  mkdirSync(f); // a folder: the read fails, and a later change inside the file is no change of closed/cleared/
  const marks = new LaneMarks(join(common, 'herdr-graph'));
  const T = Date.parse('2026-12-02T15:00:00Z');
  try {
    marks.readNow();
    assert.deepEqual(markFor(marks.of('mon'), T), []);
    await marks.refresh();
    assert.deepEqual(markFor(marks.of('mon'), T), [], 'locked while the read fails');
    // the folder's stamp as the pane last saw it: only the read itself can tell
    const inner = marks as unknown as {clearedStamp: string};
    rmSync(f, {recursive: true});
    writeFileSync(f, yaml({at: 'cleared', created: '2026-12-01T10:00:00Z'}));
    const {statSync} = await import('node:fs');
    const s = statSync(join(common, 'herdr-graph', 'closed', 'cleared'));
    inner.clearedStamp = `${s.mtimeMs}:${s.size}:${s.ino}`;
    assert.equal(await marks.refresh(), true, 'the change is told');
    assert.equal(markFor(marks.of('mon'), T), null, 'a plain lane: no lock');
  } finally { rmSync(common, {recursive: true, force: true}); }
});

test('stream lock: the mark of a cleared file, in each form that can be read', () => {
  const read = (text: string | Buffer): object | null => {
    const dir = mkdtempSync(join(tmpdir(), 'sl-'));
    try { writeFileSync(join(dir, 'f'), text); return clearedLane(readBoundedSync(join(dir, 'f'), 1 << 20)); } finally { rmSync(dir, {recursive: true, force: true}); }
  };
  const head = 'lane: mon\ncreated: "2026-12-01T10:00:00Z"\n';
  const is = (tags: string[] | null): object => ({rank: 0, created: '2026-12-01T10:00:00Z', tags});
  const broken = {rank: 0, created: null, tags: []};
  for (const [data, tags] of [
    ['', null], ['data: null\n', null], ['data: {}\n', null], ['data:\n', null],
    ['data:\n  tags:\n    - phi\n    - baa\n', ['phi', 'baa']], ['data:\n  tags:\n  - "pii"\n', ['pii']], ['data:\n  tags: [phi, pii]\n', ['phi', 'pii']],
    ['data: {"tags": ["baa"]}\n', ['baa']], ['"data":\n  "tags": ["baa"]\n', ['baa']], ['data:\n  from:\n    - phi\n', []], ['data: words\n', []],
  ] as [string, string[] | null][]) assert.deepEqual(read(`${head}${data}state: closed\n`), is(tags), data);
  // a text that only looks like a mark
  assert.deepEqual(read(`${head}notes: |\n  data:\n    tags: [phi]\nstate: closed\n`), is(null));
  assert.deepEqual(read(`${head}data: null\ndata:\n  tags: [phi]\n`), broken, 'a key that is there twice');
  assert.deepEqual(read(`${head}idea: a\u0007b\n`), broken, 'a control character');
  assert.deepEqual(read(`${head}idea: a\ufffdb\n`), is(null), 'the replacement character itself is text');
  assert.deepEqual(read(Buffer.concat([Buffer.from(`${head}idea: a`), Buffer.from([0xf0, 0x9f, 0x98]), Buffer.from('b\n')])), broken, 'bytes that are no text');
  assert.deepEqual(read(`${head}state: clo`), broken, 'a file cut in its last line');
  // yq takes only a space as a space, and U+2028 as the end of a line
  assert.deepEqual(read(`${head}data: ~\u00a0\n`), is([]), 'a no-break space is text');
  assert.deepEqual(read(`${head}notes: |-\n  a\u2028  b\n  c\nstate: closed\n`), is(null), 'a line separator in a block text');
  assert.deepEqual(read(`${head}notes: |-\n  a\u2028b\n  c\nstate: closed\n`), broken, 'a line after a separator with no column');
  assert.deepEqual(read(`${head}# a\u2028words with no key\n`), broken, 'a separator in a comment');
});

test('stream lock: a view that cannot be read locks, until it is read', async () => {
  const common = repoOf({name: '', lanes: [{at: 'open', created: '2026-12-01T10:00:00Z', tags: null}], stream: null, class: null, locked: false});
  const f = join(common, 'herdr-graph', 'view-panel.json');
  const good = readFileSync(f, 'utf8');
  try {
    writeFileSync(f, '[{"lane": "mo');
    const marks = new LaneMarks(join(common, 'herdr-graph'));
    marks.readNow();
    assert.deepEqual(markFor(marks.of('mon'), null), []);
    writeFileSync(f, good);
    await marks.refresh();
    assert.equal(markFor(marks.of('mon'), null), null);
  } finally { rmSync(common, {recursive: true, force: true}); }
});

test('stream lock: pause freezes a pctl stream', () => {
  const rec = (ts: number): object => ({t: 'pctl', ts, wins: {'1h': {close: {p50: 1, p75: 2, p95: 3, p99: 4, n: 5}}}});
  const h = historyFrom('ops', {kind: 'pctl', title: 'ops'}, null, [rec(1000)]);
  const [frozen] = freezeLanes([{lane: 'mon', closed: false, gone: false, streams: [h], dropped: 0, updated: 1000}]);
  h.pctl.push({ts: 2000, wins: {}});
  assert.equal(frozen?.streams[0]?.pctl.length, 1);
});
