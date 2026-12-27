// The files a question is about (view.json files, references/file-refs.md): NEEDS YOU, the detail, the
// next move card and the O key show the open buttons that fit: one file, one folder, a few files, the
// files of the answer options, many files. A click and Enter do the same; open-files.sh opens them.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {keyToIntent} from '../src/input/keys.js';
import {laneKey} from '../src/model/derive.js';
import {graphHead} from '../src/model/detail-lines.js';
import {FILES_ALL, FILES_FEW, fileButtons, toFiles, type FileRef} from '../src/model/file-refs.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {startMessage} from '../src/model/start-message.js';
import {moveButtons, moves} from '../src/model/next-move.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {targetAt} from '../src/model/targets-cells.js';
import type {Lane, LiveAsk, OrchestratorNeed, Question, ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {parseView} from '../src/source/parse-view.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL as FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {App} from '../src/ui/App.js';
import {livePane} from './live-pane.js';

const INITIAL: PanelState = {...FOLDED, needsOpen: true};
const file = (name: string, label?: string, dir = '/art'): FileRef => ({path: `${dir}/${name}`, kind: 'file', ...(label ? {label} : {})});
const folder = (path: string, label?: string): FileRef => ({path, kind: 'folder', ...(label ? {label} : {})});
const texts = (files: readonly FileRef[], options: readonly string[] = []): string[] => {
  const b = fileButtons(files, options);
  return [...b.options.map((o) => `${o.lead}|${o.button?.text ?? '-'}`), ...b.others.map((x) => x.text)];
};
const pathsOf = (files: readonly FileRef[], text: string): readonly string[] => {
  const i = fileButtons(files, []).others.find((b) => b.text === text)?.intent;
  return i?.type === 'openFiles' ? i.paths : [];
};
const many = (n: number, dir = '/art'): FileRef[] => Array.from({length: n}, (_, i) => file(`s${i + 1}.png`, undefined, dir));

const base = FIXTURE.lanes[0] as Lane;
const q = (files: readonly FileRef[], options?: readonly string[]): Question => ({id: 7, node: 'impl', kind: 'agent', asked_at: null, title: 'Which scene?', text: 'Which scene?', waits: true, ...(options ? {options} : {}), files});
const laneOf = (questions: readonly Question[], asks: readonly LiveAsk[] = []): Lane => ({...base, lane: 'scenes', section: 'needs', root: '/repo', goal: null, nodes: [], questions, asks, question: 'Which scene?', attention: []});
const NEED_TEXT = 'NEED DECISION: Do you approve these four scenes, or should I adjust the colours?';
const live = (files?: readonly FileRef[]): LiveAsk => ({node: 'draw', agent: 'claude-draw', text: NEED_TEXT, gen: 'g1', ...(files ? {files} : {})});

type FilesRow = Extract<Row, {kind: 'files'}>;
function ctxOf(snap: ViewSnapshot, width: number): (s: PanelState) => Context {
  return (s) => ({rows: buildRows(snap, {flipped: s.flipped, allClosed: false, filter: '', width}), lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])),
    listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT, layout: panelLayout(width + 2, 40, s.mode), columns: width + 2, needs: snap.needs, moves: moves(snap, ''), now: snap.now});
}
const snapOf = (lanes: readonly Lane[], needs: readonly OrchestratorNeed[] = []): ViewSnapshot => ({...FIXTURE, needs, lanes});
const filesRows = (rows: readonly Row[]): FilesRow[] => rows.filter((r): r is FilesRow => r.kind === 'files');
const shown = (rows: readonly Row[]): string[] => filesRows(rows).map((r) => [r.lead, ...r.buttons.map((b) => b.text)].filter(Boolean).join(' '));

test('one file: [open]; one folder: [open folder]; a file that may not open: its folder', () => {
  assert.deepEqual(texts([file('rain.png', 'rain')]), ['[open]']);
  assert.deepEqual(texts([folder('/art')]), ['[open folder]']);
  const blocked: FileRef = {path: '/art/run.sh', kind: 'blocked'};
  assert.deepEqual(texts([blocked]), ['[open folder]']);
  assert.deepEqual(pathsOf([blocked], '[open folder]'), ['/art'], 'never the script itself');
});

test('a few files: one button each with its label, else its name; [open folder] when they share one', () => {
  assert.equal(FILES_FEW, 4);
  assert.deepEqual(texts([file('a.png', 'rain'), file('sun.png')]), ['[open rain]', '[open sun.png]', '[open folder]']);
  assert.deepEqual(texts([file('a.png', 'rain'), file('b.png', 'sun', '/other')]), ['[open rain]', '[open sun]'], 'no shared folder');
  assert.deepEqual(texts([file('a.png', 'rain'), file('b.png', 'sun'), folder('/art')]), ['[open rain]', '[open sun]', '[open folder]'], 'the folder is not offered twice');
  assert.equal(texts(many(FILES_FEW)).length, FILES_FEW + 1);
  assert.deepEqual(texts([folder('/a/one'), folder('/b/two', 'second')]), ['[open folder one]', '[open folder second]']);
});

test('files of the answer options: one button next to each option', () => {
  const ab = [file('a.png', 'option A'), file('b.png', 'option B')];
  assert.deepEqual(texts(ab, ['Rain at night', 'Sun at noon']), ['A. Rain at night|[open option A]', 'B. Sun at noon|[open option B]'], 'by letter');
  assert.deepEqual(texts([file('a.png', 'rain'), file('b.png', 'Sun')], ['Rain', 'Sun', 'None']), ['A. Rain|[open Rain]', 'B. Sun|[open Sun]', 'C. None|-'], "by the option's own label");
  assert.deepEqual(texts(ab), ['|[open option A]', '|[open option B]'], 'an ask with no recorded options');
  assert.deepEqual(texts([...ab, file('notes.md')], ['x', 'y']).at(-1), '[open notes.md]', 'another file keeps its name beside them');
});

test('long answer options: the label file_ref keeps (its first 24 characters) finds its option', () => {
  const stored = (label: string, i: number): unknown => ({path: `/art/${i}.png`, kind: 'file', label: Array.from(label).slice(0, 24).join('').trimEnd()});
  const of = (options: readonly string[]): string[] => texts(toFiles(options.map(stored)) ?? [], options);
  const two = ['Rain over the mountains at dusk', 'Sun over the mountains at dawn'];
  assert.deepEqual(of(two), ['A. Rain over the mountains at dusk|[open Rain over the mountains…]', 'B. Sun over the mountains at dawn|[open Sun over the mountains…]']);
  const five = [...two, 'Twenty-five characters ok', 'Fog in the valley before the sun rises x', 'Wind'];
  const b = fileButtons(toFiles(five.map(stored)) ?? [], five);
  assert.deepEqual(b.options.map((o) => (o.button?.intent.type === 'openFiles' ? o.button.intent.paths[0] : null)), [0, 1, 2, 3, 4].map((i) => `/art/${i}.png`));
  assert.deepEqual(b.others, []);
  // a bracket or a wide character in the option: the shell takes it out, or counts it as one
  assert.deepEqual(of(['Use [new] colours', '🌧 rain over the whole valley']).map((x) => x.split('|')[1]), ['[open Use new colours]', '[open □ rain over the whole v…]']);
});

test('two options with the same first 24 characters: their files in order, named by letter; never a guess', () => {
  const options = ['Rain over the mountains at dusk', 'Rain over the mountains at dawn'];
  const label = 'Rain over the mountains';
  assert.deepEqual(texts([file('1.png', label), file('2.png', label)], options), ['A. Rain over the mountains at dusk|[open option A]', 'B. Rain over the mountains at dawn|[open option B]']);
  assert.deepEqual(texts([file('1.png', label)], options), ['[open]'], 'one file for two such options: not tied to either');
  assert.deepEqual(texts([file('1.png', 'option B')], options), ['A. Rain over the mountains at dusk|-', 'B. Rain over the mountains at dawn|[open option B]']);
});

test('many files: [open all] up to 12 and [open folder], never a row of buttons', () => {
  assert.equal(FILES_ALL, 12);
  assert.deepEqual(texts(many(5)), ['[open all]', '[open folder]']);
  assert.equal(pathsOf(many(5), '[open all]').length, 5);
  assert.deepEqual(texts(many(12)), ['[open all]', '[open folder]']);
  assert.deepEqual(texts(many(13)), ['[open folder]']);
  assert.deepEqual(texts([...many(3, '/w/a'), ...many(3, '/w/b')]), ['[open all]', '[open folder a]', '[open folder b]']);
  const spread = ['a', 'b', 'c', 'd', 'e'].map((d) => file('x.png', undefined, `/w/art/${d}`));
  assert.deepEqual(pathsOf(spread, '[open folder]'), ['/w/art'], 'more than 3 folders: the one that holds them');
});

test('the view: files are checked; a bad entry is dropped; an old question has none', () => {
  assert.deepEqual(toFiles([{path: '/a.png', kind: 'file', label: 'r\u001b[31m‮ain]['}, {path: 'rel.png', kind: 'file'}, {path: '/b\u0007.png', kind: 'file'}, {path: 'https://x.invalid', kind: 'file'}, {path: '/c', kind: 'odd'}, 7]),
    [{path: '/a.png', kind: 'file', label: 'r31main'}, {path: '/c', kind: 'file'}]);
  assert.equal(toFiles(undefined), undefined);
  const raw = (extra: object): string => JSON.stringify([{view_version: 1, lane: 'l', root: '/r', repo: '/r', section: 'needs', pattern_name: 'solo', ...extra}]);
  const v = parseView(raw({questions: [{id: 1, node: '', kind: 'agent', asked_at: null, text: 'q', waits: true, files: [file('a.png')]}, {id: 2, node: '', kind: 'agent', asked_at: null, text: 'old', waits: true}],
    asks: [{node: 'n', agent: 'a', text: 't', gen: 'g', files: [folder('/art')]}]}));
  const lane = 'lanes' in v ? v.lanes[0] : undefined;
  assert.deepEqual(lane?.questions[0]?.files, [file('a.png')]);
  assert.equal('files' in (lane?.questions[1] ?? {}), false);
  assert.deepEqual(lane?.asks?.[0]?.files, [folder('/art')]);
  assert.deepEqual(sessionNeeds('graph', JSON.stringify({needs: [{id: 1, person: 'access', text: 't', files: [file('a.png')]}]}))[0]?.files, [file('a.png')]);
});

test('NEEDS YOU: a question, a live ask and a session need show their buttons under the title', () => {
  const need: OrchestratorNeed = {session: 'graph', id: 3, text: 'Look at the folder', prompts: [], files: [folder('/art')]};
  const rows = ctxOf(snapOf([laneOf([q([file('a.png', 'rain'), file('b.png', 'sun')])], [live([file('c.png')])])], [need]), 100)(INITIAL).rows;
  assert.deepEqual(shown(rows), ['[open folder]', '[open rain] [open sun] [open folder]', '[open]']);
  filesRows(rows).forEach((r) => assert.ok(['title', 'choices', 'files'].includes(rows[rows.indexOf(r) - 1]?.kind ?? ''), 'right under its title'));
  assert.deepEqual(shown(ctxOf(snapOf([laneOf([{...q([]), files: undefined} as unknown as Question])]), 100)(INITIAL).rows), [], 'an old question: no row');
});

test('the symptom: a live ask shows the NEED question, and its four images have buttons', () => {
  const lane = laneOf([], [live(['rain', 'sun', 'fog', 'snow'].map((n) => file(`${n}.png`, n)))]);
  const rows = ctxOf(snapOf([lane]), 120)(INITIAL).rows;
  assert.ok(rows.some((r) => 'text' in r && r.text.includes('Do you approve these four scenes')));
  assert.deepEqual(shown(rows), ['[open rain] [open sun] [open fog] [open snow] [open folder]']);
});

test('narrow: the buttons wrap, each whole or cut to the line, none lost', () => {
  for (const width of [24, 30, 40, 60]) {
    const rows = filesRows(ctxOf(snapOf([laneOf([q(['rain', 'sun', 'fog', 'snow'].map((n) => file(`${n}.png`, n)))])]), width)(INITIAL).rows);
    assert.equal(rows.flatMap((r) => r.buttons).length, 5, `width ${width}`);
    for (const r of rows) for (const b of r.buttons) assert.ok(b.to <= width, `width ${width}: ${b.text}`);
    const opt = filesRows(ctxOf(snapOf([laneOf([q([file('a.png', 'option A'), file('b.png', 'option B')], ['A long name of the first option', 'Second'])])]), width)(INITIAL).rows);
    assert.deepEqual(opt.flatMap((r) => r.buttons.map((b) => b.text)).length, 2);
    for (const r of opt) for (const b of r.buttons) assert.ok(b.to <= width && (!r.lead || b.from > 6 + r.lead.length - 1), `width ${width}: the option and its button do not overlap`);
  }
});

test('a click on a button opens its files; one beside it does nothing', () => {
  const ctx = ctxOf(snapOf([laneOf([q([file('a.png', 'option A'), file('b.png', 'option B')], ['Rain', 'Sun'])])]), 78);
  const c = ctx(INITIAL);
  const at = c.rows.findIndex((r) => r.kind === 'files');
  const b = (c.rows[at + 1] as FilesRow).buttons[0];
  assert.ok(b);
  const [, e] = update(INITIAL, {type: 'click', line: c.layout.listTop + at + 1, col: b.from}, c);
  assert.deepEqual(e, {type: 'openFiles', paths: ['/art/b.png']});
  assert.equal(update(INITIAL, {type: 'click', line: c.layout.listTop + at + 1, col: b.to + 1}, c)[1], null);
});

test('O: one button opens at once; several open a list, Enter opens the one at the cursor', () => {
  assert.deepEqual(keyToIntent('O', {} as never, 'list'), {type: 'itemFiles'});
  const one = ctxOf(snapOf([laneOf([q([file('a.png')])])]), 78);
  const titleId = (c: Context): string => c.rows.find((r) => r.kind === 'title')?.id ?? '';
  const at = {...INITIAL, cursorId: titleId(one(INITIAL))};
  assert.deepEqual(update(at, {type: 'itemFiles'}, one(at))[1], {type: 'openFiles', paths: ['/art/a.png']});
  const few = ctxOf(snapOf([laneOf([q([file('a.png', 'rain'), file('b.png', 'sun')])])]), 78);
  let s: PanelState = {...INITIAL, cursorId: titleId(few(INITIAL))};
  s = update(s, {type: 'itemFiles'}, few(s))[0];
  assert.equal(s.popup?.kind, 'files');
  s = update(s, {type: 'move', delta: 1}, few(s))[0];
  const [closed, e] = update(s, {type: 'submit'}, few(s));
  assert.deepEqual(e, {type: 'openFiles', paths: ['/art/b.png']});
  assert.equal(closed.popup, null);
  const old = ctxOf(snapOf([laneOf([{...q([]), files: undefined} as unknown as Question])]), 78);
  const o = {...INITIAL, cursorId: titleId(old(INITIAL))};
  assert.match(update(o, {type: 'itemFiles'}, old(o))[0].message, /no files/);
});

test('NEEDS YOU folded: the next move card has the button, and several files open the list', () => {
  const inp = {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()};
  const card = (files: readonly FileRef[]) => {
    const snap = snapOf([laneOf([q(files)])]);
    const m = moves(snap, '')[0];
    assert.ok(m);
    const b = moveButtons(m, inp).find((x) => x.act === 'files');
    const s = {...INITIAL, needsOpen: false};
    return {text: b?.text, r: update(s, {type: 'card', move: m.ref, act: 'files'}, ctxOf(snap, 78)(s))};
  };
  const one = card([file('a.png')]);
  assert.equal(one.text, '[open]');
  assert.deepEqual(one.r[1], {type: 'openFiles', paths: ['/art/a.png']});
  const few = card([file('a.png'), file('b.png')]);
  assert.equal(few.text, '[open files]');
  assert.equal(few.r[0].popup?.kind, 'files');
  // O: on the folded header, and before any row is selected, the item of the card
  const ctx = ctxOf(snapOf([laneOf([q([file('a.png')])])]), 78);
  for (const cursorId of [null, 'Hneeds']) {
    const s = {...INITIAL, needsOpen: false, cursorId};
    const c = ctx(s);
    const folded = {...c, rows: c.rows.filter((r) => r.kind === 'header').map((r) => ({...r, needs: 'folded' as const}))};
    assert.deepEqual(update(s, {type: 'itemFiles'}, folded)[1], {type: 'openFiles', paths: ['/art/a.png']}, `cursor ${cursorId}`);
  }
});

test('the detail view: the buttons and each path under the question; a click opens them', () => {
  const lane = laneOf([q([file('a.png', 'rain'), file('b.png', 'sun')])]);
  const head = graphHead(lane, 60);
  const line = head.findIndex((l) => l.some((s) => s.text === '[open rain]'));
  assert.ok(line > 0);
  const text = head.map((l) => l.map((s) => s.text).join('')).join('\n');
  assert.match(text, /rain\s+\/art\/a\.png/);
  const layout = panelLayout(62, 40, 'detail');
  const d = layout.detail;
  assert.ok(d);
  const col = d.left + (head[line] ?? []).slice(0, (head[line] ?? []).findIndex((s) => s.text === '[open rain]')).reduce((n, s) => n + s.text.length, 0);
  const t = targetAt({mode: 'detail', tab: 'graph', detailScroll: 0}, {layout, lane}, d.top + 3 + graphHead(lane, d.width).findIndex((l) => l.some((s) => s.text === '[open rain]')), col);
  assert.deepEqual(t?.intent, {type: 'openFiles', paths: ['/art/a.png']});
});

test('[start] names the files and the command that shows them; an item without files says nothing of them', () => {
  const item = {kind: 'lane-question', id: 7, lane: laneOf([]), title: 't', text: 'x', since: null} as const;
  const out = startMessage({...item, files: [file('a.png', 'rain'), ...many(7)]}, FIXTURE.now);
  assert.match(out, /^file: rain \| \/art\/a\.png$/m);
  assert.match(out, /^file: 2 more$/m);
  assert.match(out, /^show files: open-files\.sh show --repo \/repo --lane scenes --id 7$/m);
  assert.doesNotMatch(startMessage(item, FIXTURE.now), /file/);
});

test('the panel draws them, also in a narrow pane', async () => {
  const lane = laneOf([q([file('a.png', 'option A'), file('b.png', 'option B')], ['Rain', 'Sun'])]);
  for (const columns of [44, 100]) {
    const app = render(<App source={new MockSource(snapOf([lane]))} effects={{run: async () => ({ok: true, message: ''})}} size={{columns, rows: 30}} initial={{needsOpen: true}} mouse={false} />);
    await new Promise((r) => setTimeout(r, 30));
    // eslint-disable-next-line no-control-regex
    const frame = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '');
    assert.match(frame, /A\. Rain +\[open option A\]/);
    assert.match(frame, /B\. Sun +\[open option B\]/);
    app.unmount();
  }
});

test('effects: open-files.sh gets each path as one argument; its refusal is the message', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-files-'));
  try {
    const log = join(dir, 'args.txt');
    const stub = (body: string): void => writeFileSync(join(dir, 'open-files.sh'), `printf '[%s]\\n' "$@" > '${log}'\n${body}\n`);
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, ...livePane(dir)}});
    stub("echo 'OPENED /art/a b;$(x).png'");
    const good = await fx.run({type: 'openFiles', paths: ['/art/a b;$(x).png']});
    assert.equal(good.ok, true, good.message);
    assert.match(good.message, /opened \/art\/a b/);
    assert.equal(readFileSync(log, 'utf8'), '[open]\n[--]\n[/art/a b;$(x).png]\n');
    stub("echo 'OPENED /art/a.png'; echo 'NOT OPENED /art/gone.png: no such file or folder'; exit 1");
    const bad = await fx.run({type: 'openFiles', paths: ['/art/a.png', '/art/gone.png']});
    assert.deepEqual(bad, {ok: false, message: 'could not open /art/gone.png: no such file or folder'});
    stub('exit 9');
    assert.equal((await fx.run({type: 'openFiles', paths: ['/art/a.png']})).ok, false);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});
