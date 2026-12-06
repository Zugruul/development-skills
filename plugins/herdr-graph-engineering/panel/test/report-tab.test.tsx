// The report tab with Markdown (PR 2 of the panel UX plan): the lane's report files, one at a
// time, rendered as Markdown. ‹ 1/2 › (keys , and .) steps the file; the file cursor of #730
// stays (Enter opens the selected file with the system opener). { } jump between headings,
// t opens an outline, a click on a link or a path opens it. A ReportReader reads the file
// with readBounded and re-reads it only when its stat stamp changes.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {mkdtempSync, rmSync, utimesSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import type {Key} from 'ink';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {detailLines, reportView} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText} from '../src/model/lines.js';
import type {ReportDoc} from '../src/model/report-doc.js';
import {buildRows} from '../src/model/rows.js';
import type {Lane} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {ReportReader} from '../src/source/report-reader.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/update.js';
import {App} from '../src/ui/App.js';
import {OK} from './ok.js';
import {Screen} from './vt.js';
import {budget} from './budget.js';

const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const lane = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const withRefs: Lane = {...lane('rate-limit'), nodes: lane('rate-limit').nodes.map((n, i) =>
  i === 0 ? {...n, ref: 'reports/impl.md'} : i === 1 ? {...n, ref: '/abs/tests.md'} : n)};
const IMPL = '/work/example-app/reports/impl.md';

const MD = ['# Impl report', '', 'See [the PR](https://github.com/o/r/pull/9) and /work/notes/log.md.', '',
  ...Array.from({length: 3}, (_, k) => [`## Part ${k + 1}`, '', ...Array.from({length: 12}, (_, j) => `Line ${k}.${j} of the part.`), '']).flat(),
].join('\n');
const okDoc = (path: string, text = MD, extra: Partial<{cut: boolean; size: number}> = {}): ReportDoc =>
  ({path, state: 'ok', text, cut: extra.cut ?? false, size: extra.size ?? Buffer.byteLength(text)});

function ctxFor(state: PanelState, report: ReportDoc | null, columns = 100, height = 30): Context {
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === 'rate-limit' ? withRefs : l))};
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  const layout = panelLayout(columns, height, state.mode, 0, state.zoom);
  const d = layout.detail;
  const view = d ? reportView(withRefs, d.width, state.fileCursor, report) : null;
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: height,
    detail: view && d ? {total: view.lines.length, rows: d.height - 4} : NO_EXTENT, popup: NO_EXTENT, layout, columns,
    report, headings: view?.headings ?? []};
}

const inReport: PanelState = {...INITIAL, cursorId: `L${laneKey(withRefs)}`, mode: 'detail', tab: 'report'};

test('keys: , . step the file; { } jump headings; t is the time view key, the outline in the report tab', () => {
  const k = {} as Key;
  assert.deepEqual(keyToIntent(',', k, 'list'), {type: 'reportFile', delta: -1});
  assert.deepEqual(keyToIntent('.', k, 'list'), {type: 'reportFile', delta: 1});
  assert.deepEqual(keyToIntent('{', k, 'list'), {type: 'heading', delta: -1});
  assert.deepEqual(keyToIntent('}', k, 'list'), {type: 'heading', delta: 1});
  assert.deepEqual(keyToIntent('t', k, 'list'), {type: 'timeView'}, 't is per tab: the update makes it the outline in the report tab');
});

test('the tab shows ‹ 1/2 › with the node and path, then the file as Markdown', () => {
  const lines = detailLines(withRefs, 'report', FIXTURE.now, 80, 0, {report: okDoc(IMPL)}).map(lineText);
  assert.match(lines[0] ?? '', /^‹ 1\/2 › +impl +\/work\/example-app\/reports\/impl\.md$/);
  assert.equal(lines[1], '');
  assert.equal(lines[2], 'Impl report');
  assert.ok(!lines.some((l) => l.includes('##')), 'Markdown, not source');
  const second = detailLines(withRefs, 'report', FIXTURE.now, 80, 1, {report: null}).map(lineText);
  assert.match(second[0] ?? '', /^‹ 2\/2 › +tests +\/abs\/tests\.md$/);
  assert.match(second[2] ?? '', /reading tests\.md …/, 'a file not read yet says so');
  const one: Lane = {...withRefs, nodes: withRefs.nodes.map((n, i) => (i === 1 ? {...n, ref: ''} : n))};
  assert.match(lineText(detailLines(one, 'report', FIXTURE.now, 80, 0, {report: okDoc(IMPL)})[0] ?? []), /^1\/1 +impl/, 'one file: no arrows');
});

test('a doc for another path is not shown; an error shows its reason', () => {
  const other = detailLines(withRefs, 'report', FIXTURE.now, 80, 0, {report: okDoc('/abs/tests.md')}).map(lineText);
  assert.match(other[2] ?? '', /reading impl\.md …/);
  const bad = detailLines(withRefs, 'report', FIXTURE.now, 80, 0, {report: {path: IMPL, state: 'error', reason: 'not a regular file'}}).map(lineText);
  assert.match(bad[2] ?? '', /could not read impl\.md: not a regular file/);
});

test('a cut file ends with the cut marker and its size', () => {
  const lines = detailLines(withRefs, 'report', FIXTURE.now, 80, 0, {report: okDoc(IMPL, '# t\n\nbody', {cut: true, size: 4 * 1024 ** 3})}).map(lineText);
  assert.match(lines.at(-1) ?? '', /^… cut at 256 KiB of 4\.0 GiB; Enter opens the whole file$/);
});

test('a file that is not Markdown shows as plain text', () => {
  const lines = detailLines({...withRefs, nodes: withRefs.nodes.map((n, i) => (i === 0 ? {...n, ref: 'out/gate.log'} : n))},
    'report', FIXTURE.now, 40, 0, {report: okDoc('/work/example-app/out/gate.log', '# not a heading\n  indented **raw**')}).map(lineText);
  assert.equal(lines[2], '# not a heading');
  assert.equal(lines[3], '  indented **raw**');
});

test('. and , step the file cursor (it wraps) and go to the top; ↑↓ scroll the document', () => {
  const ctx = ctxFor(inReport, okDoc(IMPL));
  const [next] = update({...inReport, detailScroll: 5}, {type: 'reportFile', delta: 1}, ctx);
  assert.deepEqual([next.fileCursor, next.detailScroll], [1, 0]);
  const [wrapped] = update(next, {type: 'reportFile', delta: 1}, ctx);
  assert.equal(wrapped.fileCursor, 0, 'past the last file: the first');
  const [prev] = update(inReport, {type: 'reportFile', delta: -1}, ctx);
  assert.equal(prev.fileCursor, 1);
  const [down] = update(inReport, {type: 'move', delta: 1}, ctx);
  assert.deepEqual([down.fileCursor, down.detailScroll], [0, 1], '↓ scrolls, the file stays');
});

test('Enter opens the selected file (the #730 keyboard path); a click on the path does too', () => {
  const ctx = ctxFor(inReport, okDoc(IMPL));
  const [, e0] = update(inReport, {type: 'activate'}, ctx);
  assert.deepEqual(e0, {type: 'openUrl', url: IMPL});
  const [, e1] = update({...inReport, fileCursor: 1}, {type: 'activate'}, ctx);
  assert.deepEqual(e1, {type: 'openUrl', url: '/abs/tests.md'});
  const d = ctx.layout.detail;
  assert.ok(d);
  const head = lineText(reportView(withRefs, d.width, 0, okDoc(IMPL)).lines[0] ?? []);
  const body = d.top + 3;
  const [, click] = update(inReport, {type: 'click', line: body, col: d.left + head.indexOf('/work')}, ctx);
  assert.deepEqual(click, {type: 'openUrl', url: IMPL});
  const [stepped] = update(inReport, {type: 'click', line: body, col: d.left + head.indexOf('›')}, ctx);
  assert.equal(stepped.fileCursor, 1, 'a click on › steps the file');
});

test('a click on a link opens its URL; on an absolute path, that file', () => {
  const ctx = ctxFor(inReport, okDoc(IMPL));
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines = reportView(withRefs, d.width, 0, okDoc(IMPL)).lines.map(lineText);
  const at = lines.findIndex((l) => l.includes('the PR'));
  const [, url] = update(inReport, {type: 'click', line: d.top + 3 + at, col: d.left + (lines[at] ?? '').indexOf('the PR') + 1}, ctx);
  assert.deepEqual(url, {type: 'openUrl', url: 'https://github.com/o/r/pull/9'});
  const [, path] = update(inReport, {type: 'click', line: d.top + 3 + at, col: d.left + (lines[at] ?? '').indexOf('/work/notes') + 2}, ctx);
  assert.deepEqual(path, {type: 'openUrl', url: '/work/notes/log.md'});
  const [, none] = update(inReport, {type: 'click', line: d.top + 3 + at, col: d.left}, ctx);
  assert.equal(none, null, 'plain text opens nothing');
});

test('{ } jump to the previous and next heading', () => {
  const ctx = ctxFor(inReport, okDoc(IMPL), 100, 12);
  const heads = ctx.headings ?? [];
  assert.deepEqual(heads.map((h) => h.text), ['Impl report', 'Part 1', 'Part 2', 'Part 3']);
  const [n0] = update(inReport, {type: 'heading', delta: 1}, ctx);
  assert.equal(n0.detailScroll, heads[0]?.line, 'from the top: the title, under the file line');
  const [n1] = update(n0, {type: 'heading', delta: 1}, ctx);
  assert.equal(n1.detailScroll, heads[1]?.line);
  const [n2] = update(n1, {type: 'heading', delta: 1}, ctx);
  assert.equal(n2.detailScroll, heads[2]?.line);
  const [p1] = update(n2, {type: 'heading', delta: -1}, ctx);
  assert.equal(p1.detailScroll, heads[1]?.line);
  const [top] = update(inReport, {type: 'heading', delta: -1}, ctx);
  assert.equal(top.message, 'no heading above');
});

test('t opens the outline at the current heading; ↓ Enter jumps; Esc closes', () => {
  const ctx = ctxFor(inReport, okDoc(IMPL), 100, 12);
  const heads = ctx.headings ?? [];
  const [open] = update({...inReport, detailScroll: heads[1]?.line ?? 0}, {type: 'outline'}, ctx);
  assert.equal(open.popup?.kind, 'outline');
  assert.equal(open.popup?.kind === 'outline' ? open.popup.cursor : -1, 1);
  const [down] = update(open, {type: 'move', delta: 1}, ctx);
  const [jumped] = update(down, {type: 'submit'}, ctx);
  assert.deepEqual([jumped.popup, jumped.detailScroll], [null, heads[2]?.line]);
  const [byKey] = update({...inReport, detailScroll: heads[1]?.line ?? 0}, {type: 'timeView'}, ctx);
  assert.deepEqual([byKey.popup?.kind, byKey.tab], ['outline', 'report'], 't in the report tab opens the outline, not the time view');
  const [closed] = update(open, {type: 'back'}, ctx);
  assert.equal(closed.popup, null);
  const [none] = update(inReport, {type: 'outline'}, ctxFor(inReport, okDoc(IMPL, 'no headings here')));
  assert.equal(none.message, 'no heading in this file');
});

test('outside the report tab , . { } t say where they act', () => {
  const s = {...inReport, tab: 'graph' as const};
  for (const i of [{type: 'reportFile', delta: 1}, {type: 'heading', delta: 1}, {type: 'outline'}] as const) {
    const [next, e] = update(s, i, ctxFor(s, null));
    assert.equal(e, null);
    assert.match(next.message, /report tab/);
  }
});

// ---- the reader: bounded, stat-gated ----

test('ReportReader: reads the wanted file; re-reads only when its stamp changes; refuses a FIFO', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-report-'));
  try {
    const path = join(dir, 'r.md');
    writeFileSync(path, '# one');
    const reader = new ReportReader();
    let emits = 0;
    reader.subscribe(() => { emits += 1; });
    reader.want(path);
    assert.equal(reader.current()?.state, 'reading');
    await reader.settled();
    const first = reader.current();
    assert.ok(first?.state === 'ok' && first.text === '# one');
    reader.check();
    await reader.settled();
    assert.equal(reader.current(), first, 'same stamp: no read, the same doc');
    writeFileSync(path, '# two, longer');
    utimesSync(path, new Date(), new Date(Date.now() + 5000));
    reader.check();
    await reader.settled();
    const second = reader.current();
    assert.ok(second?.state === 'ok' && second.text === '# two, longer', 'a changed stamp re-reads');
    assert.ok(emits >= 3);
    if (spawnSync('mkfifo', [join(dir, 'p.md')]).status === 0) {
      const t0 = performance.now();
      reader.want(join(dir, 'p.md'));
      await reader.settled();
      assert.ok(performance.now() - t0 < budget(100));
      assert.deepEqual(reader.current(), {path: join(dir, 'p.md'), state: 'error', reason: 'not a regular file'});
    }
    reader.want(null);
    assert.equal(reader.current(), null);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

// ---- mounted and on a real terminal ----

test('mounted: key 2 shows the selected report rendered; . shows the next file', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-report-app-'));
  try {
    const a = join(dir, 'a.md');
    const b = join(dir, 'b.md');
    writeFileSync(a, '# Alpha plan\n\n## TL;DR\n\nShip it.');
    writeFileSync(b, '# Beta report\n\n- one\n- two');
    const l: Lane = {...withRefs, nodes: withRefs.nodes.map((n, i) => (i === 0 ? {...n, ref: a} : i === 1 ? {...n, ref: b} : n))};
    const snap = {...FIXTURE, lanes: [l], needs: []};
    const app = render(<App source={new MockSource(snap)} effects={{run: async () => OK}} size={{columns: 80, rows: 30}} mouse={false}
      initial={{cursorId: `L${laneKey(l)}`}} />);
    app.stdin.write('2');
    for (let k = 0; k < 50 && !strip(app.lastFrame()).includes('Ship it.'); k++) await sleep(10);
    const f1 = strip(app.lastFrame());
    assert.match(f1, /‹ 1\/2 ›/);
    assert.match(f1, /Alpha plan/);
    assert.match(f1, /▎ Ship it\./, 'the TL;DR section has its bar');
    app.stdin.write('.');
    for (let k = 0; k < 50 && !strip(app.lastFrame()).includes('Beta report'); k++) await sleep(10);
    const f2 = strip(app.lastFrame());
    assert.match(f2, /‹ 2\/2 ›/);
    assert.match(f2, /• one/);
    app.unmount();
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;

test('PTY: the report tab draws the Markdown in place, no line twice, no full-screen clear after the first frame', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const COLS = 70;
  const ROWS = 24;
  const dir = mkdtempSync(join(tmpdir(), 'panel-report-pty-'));
  const md = join(dir, 'plan.md');
  writeFileSync(md, ['# Report plan', '', '## TL;DR', '', 'One line summary.', '', '## Steps', '',
    ...Array.from({length: 40}, (_, i) => `${i + 1}. step number ${i + 1}`)].join('\n'));
  const view = {...withRefs, lane: 'report-lane', root: dir, nodes: withRefs.nodes.map((n, i) => (i === 0 ? {...n, ref: 'plan.md'} : {...n, ref: ''}))};
  writeFileSync(join(dir, 'view.json'), JSON.stringify([view]));
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec node ${BUNDLE} --view-dir ${dir} --poll-ms 250`, '/dev/null'],
    {stdio: ['pipe', 'pipe', 'ignore'], env: {...process.env, XDG_STATE_HOME: join(dir, 'state')}});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  try {
    await sleep(1500);
    child.stdin.write('j'); // select the lane
    await sleep(200);
    child.stdin.write('2');
    await sleep(600);
    const from = out.length;
    for (const k of ['j', 'j', '}', '{', 'G', 'g']) { child.stdin.write(k); await sleep(150); }
    await sleep(300);
    assert.equal(out.slice(from).split('\x1b[2J').length - 1, 0, 'no full-screen clear while reading');
    const screen = new Screen(ROWS, COLS);
    screen.write(out);
    const lines = screen.lines();
    const text = lines.join('\n');
    assert.match(text, /‹|1\/1/, `the file line shows:\n${text}`);
    assert.match(text, /Report plan/, `the title shows:\n${text}`);
    const seen = new Map<string, number>();
    for (const l of lines.map((x) => x.trim()).filter((x) => /step number|Report plan|TL;DR/.test(x))) seen.set(l, (seen.get(l) ?? 0) + 1);
    for (const [l, n] of seen) assert.equal(n, 1, `"${l}" shows ${n} times:\n${text}`);
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(dir, {recursive: true, force: true});
  }
});
