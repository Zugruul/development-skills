// The lane type with its reason in the lane detail (view.json type_why, type_words): the info tab
// shows "solo: a change in one area" and the user's words; an old lane shows the type alone.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {lineText} from '../src/model/lines.js';
import type {Lane} from '../src/model/types.js';
import {parseView} from '../src/source/parse-view.js';

const entry = (extra: object): Lane => parseView(JSON.stringify([{view_version: 1, lane: 'total', repo: '/r/app', root: '/r/app', pattern: 'solo', pattern_name: 'solo',
  section: 'working', branch: 'feat/total', idea: 'x', nodes: [], ...extra}])).lanes[0] as Lane;
const info = (l: Lane, width = 100): string[] => detailLines(l, 'info', FIXTURE.now, width).map(lineText);

test('info: the type with its reason, then the words of the user', () => {
  const t = info(entry({pattern: 'hotfix', pattern_name: 'hotfix', type_why: 'a live fault', type_words: 'urgent: land it now'}));
  const at = t.findIndex((x) => x.startsWith('type'));
  assert.equal(t[at], 'type    hotfix: a live fault');
  assert.equal(t[at + 1], 'words   urgent: land it now');
  assert.ok(info(entry({type_why: 'a change in one area'})).includes('type    solo: a change in one area'));
});

test('info: a lane without a reason, also from an older view, shows the type alone', () => {
  for (const extra of [{}, {type_why: '', type_words: ''}, {type_why: null, type_words: 7}]) {
    const t = info(entry(extra));
    assert.ok(t.includes('type    solo'), t.join('|'));
    assert.ok(!t.some((x) => x.startsWith('words')), t.join('|'));
  }
});

test('info: a long reason wraps inside the width', () => {
  for (const l of info(entry({type_why: 'a long reason '.repeat(20)}), 40)) assert.ok(l.length <= 40, l);
});
