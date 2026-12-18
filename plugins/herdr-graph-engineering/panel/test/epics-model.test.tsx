// model/epics.ts: the groups, the items and the texts of the epics screen, one test per rule of the
// data; and the lines of model/epics-cells.ts at 48 and 110 columns, with golden files
// (UPDATE_GOLDENS=1 writes them again). Every name is invented (test/epics-fixture.ts).
import assert from 'node:assert/strict';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {epicCursorIndex, epicsScreen, isFolded, nextStep, noEpics, parseEpics, setFold, type EpicEntry, type EpicsRead, type EpicsView} from '../src/model/epics.js';
import {epicsLines} from '../src/model/epics-cells.js';
import {lineText} from '../src/model/lines.js';
import type {Lane} from '../src/model/types.js';
import {closedRefs, epic, GARDEN, initiative, lane, LANES, lanesOf, NOW, read, ref, showText, type Show} from './epics-fixture.js';

const NONE: ReadonlySet<string> = new Set();
const view = (s: Show | EpicsRead, opt: {folds?: ReadonlySet<string>; filter?: string; lanes?: readonly Lane[]} = {}): EpicsView =>
  epicsScreen('data' in s ? (s as EpicsRead) : read(s as Show), lanesOf(opt.lanes ?? LANES), opt.folds ?? NONE, opt.filter ?? '', NOW);
const name = (e: EpicEntry): string => {
  switch (e.kind) {
    case 'head': return `# ${e.text}`;
    case 'note': return `"${e.text}`;
    case 'epic': return `${e.folded ? '>' : 'v'} ${e.epic.name}`;
    case 'task': return `- ${e.name}`;
    case 'pr': return `  ${e.label}`;
    case 'none': return `${e.folded ? '>' : 'v'} No epic`;
    case 'done': return `${e.folded ? '>' : 'v'} Done ${e.count}`;
    case 'closed': return `x ${e.epic.name}`;
  }
};
const names = (v: EpicsView): string[] => v.groups.flatMap((g) => g.map(name));
const text = (s: Show | EpicsRead, width = 108, opt: Parameters<typeof view>[1] = {}): string[] => epicsLines(view(s, opt), width, -1, NOW).lines.map((l) => lineText(l).trimEnd());
const lineOf = (lines: readonly string[], part: string): string => lines.find((l) => l.includes(part)) ?? assert.fail(`no line with ${part} in\n${lines.join('\n')}`);

test('parse: the output of epic.sh; another version or no object is refused, unknown fields are left out', () => {
  const d = parseEpics(showText(GARDEN));
  assert.equal(d.epics.length, 7);
  assert.deepEqual(d.epics[1]?.open, {needs: 1, working: 1, landable: 0, queued: 0, quiet: 0});
  assert.equal(d.none.lanes[0]?.lane, 'sweep-yard');
  assert.throws(() => parseEpics('{"view_version": 2, "epics": []}'), /version 2/);
  assert.throws(() => parseEpics('no json'));
  assert.throws(() => parseEpics('[]'));
  assert.equal(parseEpics(showText({epics: [epic('a', 'Tab\there\nand a line', [])]})).epics[0]?.name, 'Tab here and a line', 'a name is one line');
});

test('the groups: initiatives in the order of the user, no initiative, parked, no epic, done', () => {
  assert.deepEqual(names(view(GARDEN)), [
    '# A green garden', 'v Raised beds', '- fill-beds', 'v New fence', '- paint-fence', '- post-holes',
    '# Tools that last', '> Sharp shears',
    '# No initiative', 'v A pond', '- dig-pond',
    '# Parked', 'v Hedge maze', '- draw-maze',
    'v No epic', '- sweep-yard',
    '> Done 1',
  ]);
});

test('a change of state does not move an epic', () => {
  const order = (first: string, second: string): string[] => names(view({epics: [epic('a', 'Apples', [ref('pick', first)]), epic('b', 'Berries', [ref('wash', second)])]}));
  assert.deepEqual(order('working', 'queued'), order('queued', 'needs'));
});

test('closeable: folded by default; open, it shows its "done when" sentence, or that none is set', () => {
  const s: Show = {epics: [epic('a', 'Apples', closedRefs(2, 'pick'), {done: 'The basket is full.'}), epic('b', 'Berries', closedRefs(1, 'wash'))]};
  assert.deepEqual(names(view(s)), ['# No initiative', '> Apples', '> Berries']);
  const open = setFold(setFold(NONE, 'e:a', false, true), 'e:b', false, true);
  assert.deepEqual(names(view(s, {folds: open})), ['# No initiative', 'v Apples', '"done when: The basket is full.', 'v Berries', '"done when: not set']);
  assert.match(lineOf(text(s), 'Apples'), /closeable\s+██████████ 2\/2\s+check "done when"/);
  const noText: Show = {epics: [epic('a', 'Apples', closedRefs(2, 'pick'), {work_text: ''})]};
  assert.match(lineOf(text(noText), 'Apples'), /closeable\s+██████████ 2\/2/, 'the same word when the data has no text');
});

test('an epic with no task is 0/0 and quiet, with no next step; an unknown initiative counts as none', () => {
  const s: Show = {initiatives: [initiative('green', 'A green garden')], epics: [epic('a', 'Apples', []), epic('b', 'Berries', [ref('wash', 'working')], {initiative: 'gone'})]};
  assert.deepEqual(names(view(s)), ['# No initiative', 'v Apples', 'v Berries', '- wash']);
  assert.match(lineOf(text(s), 'Apples'), /quiet\s+░░░░░░░░░░ 0\/0$/);
});

test('a parked epic: the word parked, no next step, its !n and its tasks stay', () => {
  const s: Show = {epics: [epic('a', 'Apples', [ref('pick', 'needs')], {state: 'parked'})]};
  assert.match(lineOf(text(s), 'Apples'), /Apples !1\s+parked\s+░░░░░░░░░░ 0\/1$/);
  assert.deepEqual(names(view(s)), ['# Parked', 'v Apples', '- pick']);
});

test('an id that no epic has: the id, then "unknown epic", and its tasks', () => {
  const s: Show = {epics: [epic('lost-id', 'lost-id', [ref('pick', 'working')], {known: false})]};
  assert.match(lineOf(text(s), 'lost-id'), /lost-id {2}unknown epic\s+working/);
  assert.ok(names(view(s)).includes('- pick'));
});

test('a warning shows once on top; a repository that is not counted yet is named', () => {
  const lines = text({...GARDEN, warning: 'The list of epics is gone.', missing: ['/r/attic', '/r/cellar']});
  assert.equal(lines.filter((l) => l.includes('The list of epics is gone.')).length, 1);
  assert.equal(lines[0], 'The list of epics is gone.');
  assert.equal(lines[1], 'not counted yet: attic, cellar');
});

test('a closed epic with an open task stays with its initiative, whenever it was closed; without one it is in Done for 14 days', () => {
  const closed = (lanes: Record<string, unknown>[], at: string): Show => ({initiatives: [initiative('green', 'A green garden', {state: 'closed'})], epics: [epic('a', 'Apples', lanes, {initiative: 'green', state: 'closed', closed_at: at})]});
  const open = closed([ref('pick', 'needs'), ...closedRefs(1, 'wash')], '2026-02-28T12:00:00Z');
  assert.deepEqual(names(view(open)), ['# A green garden', 'v Apples', '- pick']);
  assert.match(lineOf(text(open), 'Apples'), /Apples !1\s+closed\s+█████░░░░░ 1\/2\s+answer pick/);
  assert.deepEqual(names(view(closed(closedRefs(2, 'wash'), '2026-02-28T12:00:00Z'))), [], 'closed 20 days ago, no open task: it does not show');
  assert.deepEqual(names(view(closed(closedRefs(2, 'wash'), ''))), [], 'no close date: it does not show');
  assert.deepEqual(names(view(closed(closedRefs(2, 'wash'), '2026-03-17T12:00:00Z'))), ['> Done 1'], 'closed 3 days ago: in Done, and the closed initiative has no heading');
});

test('closed epics with an open task come after the open ones of the initiative', () => {
  const s: Show = {epics: [epic('a', 'Apples', [ref('pick', 'working')]), epic('b', 'Berries', [ref('wash', 'working')], {state: 'closed', closed_at: '2026-03-01T00:00:00Z'})]};
  assert.deepEqual(names(view(s)), ['# No initiative', 'v Apples', '- pick', 'v Berries', '- wash']);
});

test('Done open: each closed epic with its count and its close date', () => {
  const folds = setFold(NONE, 'done', false, true);
  assert.ok(names(view(GARDEN, {folds})).includes('x Stone path'));
  assert.match(lineOf(text(GARDEN, 108, {folds}), 'Stone path'), /✓ Stone path\s+2\/2\s+closed 2026-03-17$/);
  assert.match(lineOf(text(GARDEN, 46, {folds}), 'Stone path'), /✓ Stone path\s+2\/2 2026-03-17$/);
  assert.match(lineOf(text(GARDEN), '▸ Done'), /Done\s+1 epic · 14 days$/);
});

test('no epic: the count of open tasks, no fraction', () => {
  assert.equal(lineOf(text(GARDEN), 'No epic').trimEnd(), ' ▾ No epic  1 open');
  assert.ok(!names(view({epics: [epic('a', 'Apples', [])]})).includes('v No epic'), 'none open: no group');
});

test('the next step: the first open task with the state of the epic', () => {
  const step = (lanes: Record<string, unknown>[], extra = {}): string => nextStep(read({epics: [epic('a', 'A', lanes, extra)]}).data?.epics[0] as never);
  assert.equal(step([ref('one', 'working'), ref('two', 'needs'), ref('three', 'needs')]), 'answer two');
  assert.equal(step([ref('one', 'queued'), ref('two', 'reviewing')]), 'two runs');
  assert.equal(step([ref('one', 'landable')]), 'land one');
  assert.equal(step([ref('one', 'queued')]), 'one is queued');
  assert.equal(step(closedRefs(1, 'one')), 'check "done when"');
  assert.equal(step([ref('one', 'done')]), '');
  assert.equal(step([ref('one', 'needs')], {state: 'parked'}), '');
});

test('a task that is done and not closed is not in the count', () => {
  assert.match(lineOf(text({epics: [epic('a', 'Apples', [ref('pick', 'done'), ...closedRefs(1, 'wash')])]}), 'Apples'), /1\/2/);
});

test('a task row: state, age and step from the lane; with no lane in the snapshot the section of the output and no age', () => {
  const lines = text(GARDEN, 108, {lanes: LANES.filter((l) => l.lane !== 'fill-beds')});
  assert.match(lineOf(lines, '! paint-fence'), /needs you\s+1h 30m\s+pick$/, 'the step of a task that asks is the step that asks');
  assert.match(lineOf(lines, '● post-holes'), /working\s+1h 30m\s+dig$/);
  assert.match(lineOf(lines, '● fill-beds'), /reviewing$/);
  assert.match(lineOf(lines, '○ dig-pond'), /queued\s+1h 30m$/);
});

test('a folded epic keeps its !n, its count and its next step, and hides its tasks', () => {
  const folds = setFold(NONE, 'e:fence', true, false);
  assert.ok(!names(view(GARDEN, {folds})).includes('- paint-fence'));
  assert.match(lineOf(text(GARDEN, 108, {folds}), 'New fence'), /▸ New fence !1 ↔2\s+needs you\s+█████░░░░░ 2\/4\s+answer paint-fence/);
});

test('a long name is cut before the marks, at each width', () => {
  const s: Show = {epics: [epic('a', 'A name that is much longer than any column of this screen can hold', [ref('x', 'needs'), ref('y', 'working', {root: '/r/shed', repo: 'shed'})])]};
  for (const w of [46, 108]) {
    const l = lineOf(text(s, w), 'A name');
    assert.match(l, /… !1 ↔2\s+needs you/);
    assert.ok(l.length <= w, `${l.length} <= ${w}`);
  }
});

test('the folds: a fold of the user holds when the default changes; the default is not stored', () => {
  const folded = setFold(NONE, 'e:a', true, false);
  assert.equal(isFolded(folded, 'e:a', false), true);
  assert.equal(isFolded(folded, 'e:a', true), true, 'it became closeable: still folded');
  assert.equal(setFold(folded, 'e:a', false, false).size, 0);
  assert.equal(isFolded(setFold(NONE, 'done', false, true), 'done', true), false);
});

test('the filter finds initiatives, epics and tasks; a match in a folded epic shows, and the folds stay', () => {
  const folds = setFold(NONE, 'e:fence', true, false);
  assert.deepEqual(names(view(GARDEN, {filter: 'POST', folds})), ['# A green garden', 'v New fence', '- post-holes']);
  assert.deepEqual(names(view(GARDEN, {filter: 'tools'})), ['# Tools that last', '> Sharp shears']);
  assert.deepEqual(names(view(GARDEN, {filter: 'raised'})), ['# A green garden', 'v Raised beds', '- fill-beds']);
  assert.deepEqual(names(view(GARDEN, {filter: 'stone'})), ['v Done 1', 'x Stone path']);
  assert.deepEqual(names(view(GARDEN, {filter: 'sweep'})), ['v No epic', '- sweep-yard']);
  assert.deepEqual([...folds], [...setFold(NONE, 'e:fence', true, false)]);
});

test('an empty screen: one text for each case, no item', () => {
  const only = (r: Show | EpicsRead, filter = ''): string[] => {
    const v = view(r, {filter});
    assert.equal(v.items.length, 0);
    return epicsLines(v, 108, -1, NOW).lines.map(lineText);
  };
  assert.deepEqual(only({data: null, error: ''}), ['reading the epics …']);
  assert.deepEqual(only({data: null, error: 'epic.sh took more than 10 s'}), ['epic.sh took more than 10 s', 'r tries again']);
  assert.deepEqual(only({initiatives: [initiative('green', 'A green garden')]}), ['No epic to show. Make one in the chat.'], 'an initiative with no epic');
  assert.deepEqual(only(GARDEN, 'zzz'), ['No match for "zzz". Esc clears the filter.']);
});

test('a failed read with old data: the reason once on top, the old list under it', () => {
  const lines = text({data: read(GARDEN).data, error: 'epic.sh: exit 1'});
  assert.equal(lines[0], 'epics not read: epic.sh: exit 1 · r tries again');
  assert.ok(lines.some((l) => l.includes('Raised beds')));
});

test('no epics: only with no epic and no initiative at all; a closed or a parked one counts, a lost list is not known', () => {
  assert.equal(noEpics(undefined), true, 'no file of the epics yet');
  assert.equal(noEpics(read({none: [ref('x', 'working')]})), true);
  assert.equal(noEpics({data: null, error: ''}), false, 'not read yet');
  assert.equal(noEpics({data: null, error: 'exit 1'}), false);
  assert.equal(noEpics(read({warning: 'gone'})), false);
  assert.equal(noEpics(read({initiatives: [initiative('a', 'A')]})), false);
  for (const state of ['closed', 'parked']) assert.equal(noEpics(read({epics: [epic('a', 'A', [], {state})]})), false, state);
  assert.equal(noEpics(read(GARDEN)), false);
});

test('the cursor: its item, else the epic of its task, else the nearest row; the first row at the start', () => {
  const items = view(GARDEN).items;
  const at = items.findIndex((i) => i.id.endsWith('#paint-fence'));
  const c = {id: items[at]?.id ?? '', group: 'e:fence', at};
  assert.equal(epicCursorIndex(items, null), 0);
  assert.equal(epicCursorIndex(items, c), at);
  assert.equal(epicCursorIndex(items.filter((i) => i.id !== c.id), c), items.findIndex((i) => i.id === 'e:fence'));
  assert.equal(epicCursorIndex(items.slice(0, 2), c), 1);
  assert.equal(epicCursorIndex([], c), -1);
});

test('one empty line between two epics, open or folded; none after a heading, none at the end, never two', () => {
  const s: Show = {
    initiatives: [initiative('green', 'A green garden')],
    epics: [epic('a', 'Apples', [ref('pick', 'working')], {initiative: 'green'}), epic('b', 'Berries', closedRefs(1, 'wash'), {initiative: 'green'}), epic('c', 'Cherries', closedRefs(1, 'dry'), {initiative: 'green'}), epic('d', 'Dates', [ref('sort', 'queued')])],
  };
  for (const [what, show] of [['epics', s], ['garden', GARDEN]] as const) {
    for (const folds of [NONE, setFold(setFold(NONE, 'e:a', true, false), 'e:b', false, true)]) {
      for (const width of [46, 108]) {
        const v = view(show, {folds});
        const out = epicsLines(v, width, -1, NOW);
        const lines = out.lines.map((l) => lineText(l).trim());
        const note = `${what} at ${width}:\n${lines.join('\n')}`;
        assert.notEqual(lines.at(-1), '', note);
        lines.forEach((l, i) => { if (l === '') { assert.notEqual(lines[i - 1], '', note); assert.deepEqual(out.lines[i], [], 'an empty line has no row'); } });
        v.items.forEach((item, i) => {
          if (item.kind !== 'epic') return;
          const above = lines[(out.itemLines[i] ?? 0) - 1] ?? '';
          const first = v.groups.some((g) => g[0]?.kind === 'head' && g[1] === item);
          if (first) assert.notEqual(above, '', note);
          else assert.equal(above, '', note);
        });
      }
    }
  }
});

// ---- the golden files: what the screen draws at 48 and 110 columns (the pane has 2 columns of padding) ----
const GOLDEN_DIR = fileURLToPath(new URL('../test/goldens/epics/', import.meta.url));
const QUIET: Show = {...GARDEN, epics: (GARDEN.epics ?? []).map((e) => (e['id'] === 'fence' ? epic('fence', 'New fence', [ref('paint-fence', 'landable'), ...closedRefs(2, 'fence')], {initiative: 'green'}) : e))};
const FOLDED = setFold(setFold(setFold(NONE, 'e:beds', true, false), 'none', true, false), 'done', false, true);
const CASES: Record<string, {show: Show; folds: ReadonlySet<string>; cursor: number; lanes: readonly Lane[]}> = {
  open: {show: GARDEN, folds: setFold(NONE, 'e:shears', false, true), cursor: 2, lanes: LANES},
  folded: {show: GARDEN, folds: FOLDED, cursor: 0, lanes: LANES},
  quiet: {show: QUIET, folds: NONE, cursor: 3, lanes: [...LANES.filter((l) => l.lane !== 'paint-fence'), lane('paint-fence', 'landable')]},
};
for (const [what, c] of Object.entries(CASES)) {
  for (const cols of [48, 110]) {
    test(`golden: ${what} at ${cols} columns`, () => {
      const v = epicsScreen(read(c.show), lanesOf(c.lanes), c.folds, '', NOW);
      const out = epicsLines(v, cols - 2, c.cursor, NOW);
      const got = `${out.lines.map((l) => lineText(l).trimEnd()).join('\n')}\n`;
      for (const l of out.lines) assert.ok(lineText(l).length <= cols - 2, `too wide: ${lineText(l)}`);
      const file = `${GOLDEN_DIR}${what}-${cols}.txt`;
      if (process.env['UPDATE_GOLDENS']) { mkdirSync(GOLDEN_DIR, {recursive: true}); writeFileSync(file, got); }
      assert.equal(got, readFileSync(file, 'utf8'));
    });
  }
}

// ---- the selected row: the lane list's line background (theme.selectBg), on every line of its item ----
test('the selected item: each of its lines full width on the selected row background, no other line', () => {
  const v = epicsScreen(read(GARDEN), lanesOf(LANES), setFold(NONE, 'e:shears', false, true), '', NOW);
  const widthOf = (l: readonly {text: string}[]): number => l.reduce((n, s) => n + s.text.length, 0);
  const kinds = new Set<string>();
  for (const width of [46, 108]) {
    for (const [cursor, item] of v.items.entries()) {
      const out = epicsLines(v, width, cursor, NOW);
      const [from, to] = [out.itemLines[cursor] ?? -1, out.itemLast[cursor] ?? -1];
      if (width === 46 && item.kind === 'epic') assert.ok(to > from, 'a narrow epic has its bar line');
      kinds.add(item.kind);
      out.lines.forEach((l, n) => {
        const inside = n >= from && n <= to;
        assert.equal(l.length > 0 && l.every((s) => s.bg === 'select'), inside, `${item.kind} ${cursor} line ${n}: ${lineText(l)}`);
        if (inside) assert.equal(widthOf(l), width, `full width: ${lineText(l)}`);
        if (!inside) assert.ok(l.every((s) => s.bg !== 'select'), `not selected: ${lineText(l)}`);
      });
    }
  }
  for (const k of ['epic', 'task']) assert.ok(kinds.has(k), `the fixture has a ${k} row`);
});
