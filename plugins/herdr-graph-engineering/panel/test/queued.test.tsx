// A queued lane (state queued, lane.sh new --queued): the panel keeps it, shows
// it under QUEUED and says what it waits for, as the bash panel does.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {SECTION_ORDER, SECTION_TITLE} from '../src/model/derive.js';
import {buildRows} from '../src/model/rows.js';
import {parseView} from '../src/source/parse-view.js';

const ENTRY = {
  view_version: 1, lane: 'export-csv', repo: '/r/app', root: '/r/app', pattern_name: 'solo', section: 'queued',
  branch: 'feat/export-csv', idea: 'export button', nodes: [{node: 'impl', status: 'waiting'}],
  start: {after: 'merged:auth', text: 'starts after lane auth merges', brief: '/tmp/brief.md', error: ''},
};

test('a queued lane is parsed with its start condition', () => {
  const {lanes, skipped} = parseView(JSON.stringify([ENTRY]));
  assert.equal(skipped, 0, 'the queued section is known');
  assert.equal(lanes[0]?.section, 'queued');
  assert.equal(lanes[0]?.start?.text, 'starts after lane auth merges');
  assert.equal(lanes[0]?.start?.after, 'merged:auth');
});

test('QUEUED is a section, after LANDABLE', () => {
  assert.ok(SECTION_ORDER.indexOf('queued') === SECTION_ORDER.indexOf('landable') + 1);
  assert.equal(SECTION_TITLE.queued, 'QUEUED');
});

test('the queued lane shows what it waits for, folded or not', () => {
  const {lanes} = parseView(JSON.stringify([ENTRY, {...ENTRY, lane: 'broken', start: {...ENTRY.start, error: 'herdr worktree create: refused'}}]));
  const snap = {lanes, needs: [], writtenAt: '2026-12-01T00:00:00Z', now: '2026-12-01T00:00:00Z'};
  for (const flipped of [new Set<string>(), new Set(lanes.map((l) => `${l.root}#${l.lane}`))]) {
    const rows = buildRows(snap, {flipped, allClosed: false, filter: '', width: 80});
    const header = rows.find((r) => r.kind === 'header');
    assert.ok(header && header.kind === 'header' && header.title === 'QUEUED' && header.count === 2);
    const texts = rows.map((r) => ('text' in r ? r.text : '')).join('\n');
    assert.match(texts, /queued: starts after lane auth merges/);
    assert.match(texts, /its start failed: herdr worktree create: refused/);
  }
});
