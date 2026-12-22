// The short repository names of the PRs column on the epics screen: the default from the name, two
// repositories with the same one, the short name that the user set, one repository alone, a narrow pane.
// Every name is invented.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {epicsLines} from '../src/model/epics-cells.js';
import {epicsScreen} from '../src/model/epics.js';
import {lineText} from '../src/model/lines.js';
import {abbrevs, defaultAbbrev} from '../src/model/pr-abbrev.js';
import type {Lane} from '../src/model/types.js';
import {GARDEN, LANES, lanesOf, NOW, read, type Show} from './epics-fixture.js';

type Pr = Lane['prs'][number];
const pr = (number: number, repo: string, extra: Partial<Pr> = {}): Pr =>
  ({number, url: `https://github.com/${repo}/pull/${number}`, state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc', ...extra});
const withPrs = (fence: readonly Pr[], holes: readonly Pr[] = []): readonly Lane[] =>
  LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs: fence} : l.lane === 'post-holes' ? {...l, prs: holes} : l));
const screen = (lanes: readonly Lane[], show: Show = GARDEN) => epicsScreen(read(show), lanesOf(lanes), new Set(), '', NOW);
const pulls = (lanes: readonly Lane[], name: string, show: Show = GARDEN): string[] =>
  screen(lanes, show).items.flatMap((i) => (i.kind === 'task' && i.name === name ? i.pulls.map((p) => p.text) : []));
const lines = (lanes: readonly Lane[], width: number, show: Show = GARDEN): string[] => epicsLines(screen(lanes, show), width, -1, NOW).lines.map((l) => lineText(l).trimEnd());

test('the default short name: the initials of the words, without a domain part at the start or the end; 2 or 3 letters', () => {
  assert.equal(defaultAbbrev('tidy-garden'), 'tg');
  assert.equal(defaultAbbrev('br-com-acme-shop'), 'as');
  assert.equal(defaultAbbrev('io.acme.tools'), 'at');
  assert.equal(defaultAbbrev('acme_plant_tools'), 'apt');
  assert.equal(defaultAbbrev('one-two-three-four'), 'ott');
  assert.equal(defaultAbbrev('garden-shop.com'), 'gs');
  assert.equal(defaultAbbrev('garden'), 'ga');
  assert.equal(defaultAbbrev('Big.Garden'), 'bg');
  assert.equal(defaultAbbrev('com'), 'co', 'a name of one domain word keeps it');
});

test('two repositories with the same short name: the later one gets a letter more, and the screen says so', () => {
  const two = abbrevs(['acme/dev-skills', 'acme/dev-stuff']);
  assert.deepEqual([two.of.get('acme/dev-skills'), two.of.get('acme/dev-stuff')], ['ds', 'dst']);
  assert.deepEqual(two.changed, ['dst for acme/dev-stuff (ds is taken)']);
  const lanes = withPrs([pr(5, 'acme/dev-skills')], [pr(6, 'acme/dev-stuff')]);
  assert.deepEqual([pulls(lanes, 'paint-fence'), pulls(lanes, 'post-holes')], [['ds#5'], ['dst#6']]);
  assert.ok(screen(lanes).notes.includes('PR names made unique: dst for acme/dev-stuff (ds is taken)'));
  assert.deepEqual(abbrevs(['a/xy', 'b/xy']).of.get('b/xy'), 'xyy', 'the same name in two owners');
});

test('a short name of the user wins: it stays as it is, and a default that is the same gets unique', () => {
  const show: Show = {...GARDEN, abbrevs: {'dev-stuff': 'ds'}};
  const lanes = withPrs([pr(5, 'acme/dev-skills')], [pr(6, 'acme/dev-stuff')]);
  assert.deepEqual([pulls(lanes, 'paint-fence', show), pulls(lanes, 'post-holes', show)], [['dsk#5'], ['ds#6']]);
  const other: Show = {...GARDEN, abbrevs: {shed: 'tool'}};
  assert.deepEqual(pulls(withPrs([pr(1, 'acme/garden'), pr(2, 'acme/shed')]), 'paint-fence', other), ['tool#2', 'ga#1']);
  assert.deepEqual(screen(withPrs([pr(1, 'acme/garden'), pr(2, 'acme/shed')]), other).notes, [], 'nothing made unique');
});

test('one repository on the whole screen: a bare #N; two: every number has its short name, also of the own repository', () => {
  assert.deepEqual(pulls(withPrs([pr(1, 'acme/garden')], [pr(2, 'acme/garden')]), 'paint-fence'), ['#1']);
  const two = withPrs([pr(1, 'acme/garden')], [pr(2, 'acme/shed')]);
  assert.deepEqual([pulls(two, 'paint-fence'), pulls(two, 'post-holes')], [['ga#1'], ['sh#2']]);
});

test('PRs in the row of their lane; the epic row has only the count; a narrow pane keeps the open ones first and fits', () => {
  const lanes = withPrs([pr(31, 'acme/tidy-garden'), pr(43, 'acme/tidy-garden', {state: 'MERGED'}), pr(52, 'acme/tidy-garden', {isDraft: true})], [pr(7, 'acme/shed-tools')]);
  const wide = lines(lanes, 108);
  assert.match(wide.find((l) => l.includes('! paint-fence')) ?? '', /tg#31 tg#52 tg#43$/);
  assert.match(wide.find((l) => l.includes('● post-holes')) ?? '', /st#7$/);
  assert.match(wide.find((l) => l.includes('New fence')) ?? '', /4 PRs$/);
  for (const width of [46, 38, 30]) {
    const narrow = lines(lanes, width);
    const fence = narrow.find((l) => l.includes('paint-fence')) ?? '';
    assert.ok(!fence.includes('#') || /tg#31/.test(fence), `${width}: the open one first: ${fence}`);
    assert.doesNotMatch(fence, /tg#43.*tg#31/, `${width}: never merged before open`);
    for (const l of narrow) assert.ok(l.length <= width, `${width}: ${l.length}: ${l}`);
    const i = narrow.findIndex((l) => l.includes('New fence'));
    assert.match(narrow[i + 1] ?? '', /4 PRs$/, `${width}: the count under the epic`);
  }
});
