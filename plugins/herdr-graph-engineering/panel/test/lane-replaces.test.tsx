// A lane that replaces another one (view.json replaces, replaced_by): one line under the replaced lane, in its
// section, folded or not, with the new lane's state, NEEDS YOU mark and pull requests. The new lane keeps its
// own row in its own section, so no question is lost and every count stays the number of lanes.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, type Row} from '../src/model/rows.js';
import type {Lane, PullRequest, Section} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';
import {RowView} from '../src/ui/RowView.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const pr: PullRequest = {number: 3870, url: 'https://github.com/example/app/pull/3870', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null};
const mk = (name: string, section: Section, extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, section, base_section: section, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, closed: null, ...extra,
});
const rowsOf = (lanes: Lane[], extra: {filter?: string} = {}): Row[] =>
  buildRows({...FIXTURE, needs: [], lanes}, {flipped: new Set(), allClosed: false, filter: '', width: 100, ...extra});
const headAt = (rows: Row[], name: string): number => rows.findIndex((r) => r.kind === 'lane' && r.lane.lane === name);
const texts = (rows: Row[]): string[] => rows.flatMap((r) => ('text' in r && typeof r.text === 'string' ? [r.text] : []));
const count = (rows: Row[], section: Section): number | undefined => {
  const h = rows.find((r) => r.kind === 'header' && r.section === section);
  return h?.kind === 'header' ? h.count : undefined;
};

for (const section of ['landable', 'working', 'needs'] as const) {
  test(`the replacing lane is the first line under a replaced lane in ${section}`, () => {
    const rows = rowsOf([
      mk('conv', section, {replaced_by: ['conv-new']}), mk('other', section),
      mk('conv-new', 'needs', {base_section: 'landable', replaces: 'conv', prs: [pr]}),
    ]);
    const under = rows[headAt(rows, 'conv') + 1];
    assert.ok(under?.kind === 'last');
    assert.equal(under.text, '↳ replaced by conv-new · landable · NEEDS YOU · #3870');
    assert.match(render(<RowView row={under} selected={false} width={100} />).lastFrame() ?? '', /│ ↳ replaced by conv-new/);
    // its own row stays, once, under NEEDS YOU; each header counts its own lanes only
    assert.equal(rows.filter((r) => r.kind === 'lane' && r.lane.lane === 'conv-new').length, 1);
    assert.equal(count(rows, 'needs'), section === 'needs' ? 3 : 1);
    if (section !== 'needs') assert.equal(count(rows, section), 2);
    assert.equal(new Set(rows.map((r) => r.id)).size, rows.length);
  });
}

test('a folded replaced lane still shows the line, and a filter on its name too', () => {
  const lanes = [mk('conv', 'landable', {replaced_by: ['redo']}), mk('redo', 'working', {replaces: 'conv'})];
  const rows = rowsOf(lanes, {filter: 'conv'});
  assert.deepEqual(rows.map((r) => r.kind), ['header', 'lane', 'last']);
  assert.deepEqual(texts(rows), ['↳ replaced by redo · working']);
});

test('the replaced lane closed or gone: the new lane is a normal lane', () => {
  const redo = mk('redo', 'landable', {replaces: 'conv'});
  assert.ok(!texts(rowsOf([redo])).some((t) => t.includes('replaced by')));
  assert.ok(!texts(rowsOf([mk('conv', 'closed'), redo])).some((t) => t.includes('replaced by')));
});

test('the same name in another repository is not the replacing lane', () => {
  const rows = rowsOf([mk('conv', 'landable', {replaced_by: ['redo']}), mk('redo', 'needs', {root: '/other'})]);
  assert.ok(!texts(rows).some((t) => t.includes('NEEDS YOU')));
});

test('the view fields are read', () => {
  const raw = {view_version: 1, lane: 'a', root: '/r', section: 'working'};
  const lanes = parseView(JSON.stringify([{...raw, replaced_by: ['b', 3]}, {...raw, lane: 'b', replaces: 'a'}, {...raw, lane: 'c'}])).lanes;
  assert.deepEqual(lanes.map((l) => [l.replaced_by, l.replaces]), [[['b'], undefined], [undefined, 'a'], [undefined, undefined]]);
});
