// The standup tab (tab 6): the badge counts the entries after the shared marker (every entry when
// none), A and B, the pinned In progress line, the entries with their [ ] or [x] box, and what a click
// on a box writes (lane.sh standup mark --id E, or unmark), with the … ✓ ✗ marks of the action bar.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {detailLines} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {lineText} from '../src/model/lines.js';
import {buildRows} from '../src/model/rows.js';
import {applyStandupShared, markWrite, pinnedLine, reconcileStandupShared, standupBadge, unsharedEntries} from '../src/model/standup.js';
import {standupLines} from '../src/model/standup-cells.js';
import {tabSegments, targetAt} from '../src/model/targets-cells.js';
import type {Lane, Standup} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {parseView} from '../src/source/parse-view.js';
import {DETAIL_TABS} from '../src/state/intent.js';
import {INITIAL, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {effectTarget, settle} from '../src/state/update.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const TIMELINE: Standup = {
  entries: [
    {id: 1, type: 'started', at: '2026-12-09T09:00:00Z', text: 'PR #12 opened: rate limit', by: 'engine', ref: 'https://github.com/o/r/pull/12'},
    {id: 2, type: 'main', at: '2026-12-09T10:00:00Z', text: 'a token bucket per client', by: 'agent', node: 'impl'},
    {id: 3, type: 'review', at: '2026-12-09T11:00:00Z', text: 'renamed the limit flag', by: 'agent', reviewer: 'alice'},
  ],
  in_progress: {at: '2026-12-09T11:30:00Z', text: 'writing the retry test'},
  shared: null,
  unshared: 3,
};
const withStandup = (s: Partial<Standup>): Lane => ({...base, standup: {...TIMELINE, ...s}});
const NOW = '2026-12-09T12:00:00Z';

function ctxFor(lane: Lane, state: PanelState, columns = 100, height = 40): Context {
  const snap = {...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === lane.lane ? lane : l))};
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: columns - 2});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: height, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, height, state.mode, 0), now: NOW};
}

test('tab 6 is standup, after observe; key 6 shows it', () => {
  assert.deepEqual(DETAIL_TABS, ['graph', 'report', 'activity', 'info', 'observe', 'standup']);
  assert.deepEqual(keyToIntent('6', {} as Key, 'list'), {type: 'tabTo', tab: 'standup'});
});

test('badge: the entries after the marker, every entry when never shared', () => {
  assert.equal(standupBadge(withStandup({})), 3);
  assert.equal(standupBadge(withStandup({shared: 1})), 2);
  assert.equal(standupBadge(withStandup({shared: 3})), 0);
  assert.equal(standupBadge({...base, standup: undefined}), 0, 'no timeline: no badge');
  const segs = tabSegments(withStandup({shared: 1}), 'graph', 140).map((s) => s.text);
  assert.equal(segs.at(-1), ' 6 standup·2 ');
  assert.equal(tabSegments(withStandup({shared: 3}), 'graph', 140).at(-1)?.text, ' 6 standup ', 'nothing new: no badge');
  // the short names fit a narrow pane like the others
  const narrow = tabSegments(withStandup({}), 'standup', 44).map((s) => s.text);
  assert.ok(narrow.includes(' 6 standup·3 '), narrow.join('|'));
  assert.ok(narrow.includes(' obs ') || narrow.includes(' 5 '), narrow.join('|'));
});

test('A and B: every entry when never shared, else the entries after the marker', () => {
  const a = unsharedEntries(withStandup({}));
  assert.equal(a.mode, 'A');
  assert.deepEqual(a.entries.map((e) => e.id), [1, 2, 3]);
  const b = unsharedEntries(withStandup({shared: 2}));
  assert.equal(b.mode, 'B');
  assert.deepEqual(b.entries.map((e) => e.id), [3]);
});

test('the tab: In progress pinned first, then the entries oldest first with type, time, text and reviewer', () => {
  const lane = withStandup({shared: 1});
  assert.equal(pinnedLine(lane), 'writing the retry test');
  const lines = standupLines(lane, NOW, 100).map(lineText);
  assert.match(lines[0] ?? '', /^In progress: writing the retry test/);
  const entries = lines.filter((l) => /^\[[ x]\]/.test(l));
  assert.equal(entries.length, 3);
  assert.match(entries[0] ?? '', /^\[x\] .*started .*PR #12 opened: rate limit/);
  assert.match(entries[1] ?? '', /^\[ \] .*main .*a token bucket per client/);
  assert.match(entries[2] ?? '', /^\[ \] .*review \(alice\) .*renamed the limit flag/);
  assert.ok(lines.some((l) => /2 not shared/.test(l)), 'the B count');
  const none = standupLines({...base, standup: undefined}, NOW, 100).map(lineText);
  assert.match(none[0] ?? '', /^In progress: -/);
  assert.ok(none.some((l) => /no standup entries yet/.test(l)));
  assert.deepEqual(detailLines(lane, 'standup', NOW, 100).map(lineText), lines, 'detailLines draws the same tab');
});

test('mark and unmark: [ ] marks it, a checked entry moves the marker back, the first unmarks', () => {
  assert.deepEqual(markWrite(withStandup({}), 2), {action: 'mark', id: 2});
  assert.deepEqual(markWrite(withStandup({shared: 3}), 3), {action: 'mark', id: 2});
  assert.deepEqual(markWrite(withStandup({shared: 3}), 2), {action: 'mark', id: 1});
  assert.deepEqual(markWrite(withStandup({shared: 2}), 1), {action: 'unmark'});
  assert.equal(markWrite(withStandup({}), 99), null);
});

test('a click on a box writes through lane.sh, with the … then ✓ mark beside it', () => {
  const lane = withStandup({shared: 1});
  const s0: PanelState = {...INITIAL, cursorId: `L${laneKey(lane)}`, mode: 'detail', tab: 'standup'};
  const ctx = ctxFor(lane, s0);
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines = standupLines(lane, NOW, d.width);
  const row = lines.findIndex((l) => lineText(l).includes('a token bucket'));
  const line = d.top + 3 + row;
  const t = targetAt(s0, {layout: ctx.layout, lane, now: NOW}, line, d.left + 1);
  assert.deepEqual(t?.intent, {type: 'standupMark', key: laneKey(lane), id: 2});
  const [s1, effect] = update(s0, {type: 'click', line, col: d.left + 1}, ctx);
  assert.deepEqual(effect && {type: effect.type, ...(effect.type === 'standupMark' ? {write: effect.write, entry: effect.entry} : {})},
    {type: 'standupMark', write: {action: 'mark', id: 2}, entry: 2});
  assert.ok(effect);
  const pending: PanelState = {...s1, pending: new Map(s1.pending).set(effectTarget(effect), effect.type)};
  assert.match(lineText(standupLines(lane, NOW, d.width, {pending: pending.pending, outcomes: pending.outcomes})[row] ?? []), /^\[ …\]/);
  const [, again] = update(pending, {type: 'click', line, col: d.left + 1}, ctx);
  assert.equal(again, null, 'one write per lane at a time');
  const done = settle(pending, effect, {ok: true, message: 'shared up to entry 2'});
  assert.match(lineText(standupLines(lane, NOW, d.width, {pending: done.pending, outcomes: done.outcomes})[row] ?? []), /^\[ ✓\]/);
  // the first entry, checked: unmark
  const first = lines.findIndex((l) => lineText(l).includes('PR #12 opened'));
  const [, un] = update(s0, {type: 'click', line: d.top + 3 + first, col: d.left + 1}, ctx);
  assert.deepEqual(un?.type === 'standupMark' ? un.write : null, {action: 'unmark'});
});

test('parse-view keeps the standup fields, and drops an entry of an unknown type', () => {
  const raw = {view_version: 1, lane: 'x', repo: 'r', root: '/r', pattern: 'pair', pattern_name: 'pair', section: 'working', nodes: [],
    standup: {entries: [{id: 1, type: 'main', at: null, text: 't'}, {id: 2, type: 'gossip', text: 'no'}], in_progress: {at: null, text: 'p'}, shared: null, unshared: 2}};
  const [l] = parseView(JSON.stringify([raw])).lanes;
  assert.deepEqual(l?.standup?.entries.map((e) => e.type), ['main']);
  assert.equal(l?.standup?.in_progress?.text, 'p');
});

// the untick bug: the view still shows the old marker until the engine writes view.json again, so a
// second click on the entry just ticked must read the panel's own record of the write, not the view
function shownCtx(lane: Lane, state: PanelState): Context {
  const snap = applyStandupShared({...FIXTURE, lanes: FIXTURE.lanes.map((l) => (l.lane === lane.lane ? lane : l))}, state.standupShared);
  return ctxFor(snap.lanes.find((l) => l.lane === lane.lane) as Lane, state);
}

test('untick: a click on the checked first entry unmarks, at once, before the engine writes the view', () => {
  const lane = withStandup({shared: null});
  const key = laneKey(lane);
  const s0: PanelState = {...INITIAL, cursorId: `L${key}`, mode: 'detail', tab: 'standup'};
  const [s1, tick] = update(s0, {type: 'standupMark', key, id: 1}, shownCtx(lane, s0));
  assert.deepEqual(tick?.type === 'standupMark' ? tick.write : null, {action: 'mark', id: 1});
  assert.ok(tick);
  const done = settle({...s1, pending: new Map(s1.pending).set(effectTarget(tick), tick.type)}, tick, {ok: true, message: 'ok'});
  // the view has not changed (no engine tick yet): the panel shows entry 1 shared and 2 left
  const shown = shownCtx(lane, done).lanes.get(key) as Lane;
  assert.equal(shown.standup?.shared, 1);
  assert.equal(standupBadge(shown), 2, 'the badge follows the click at once');
  assert.match(lineText(standupLines(shown, NOW, 100).find((l) => lineText(l).includes('PR #12')) ?? []), /^\[x/);
  // the second click on entry 1 unticks it: unmark, never mark 1 again
  const [s2, untick] = update(done, {type: 'standupMark', key, id: 1}, shownCtx(lane, done));
  assert.deepEqual(untick?.type === 'standupMark' ? untick.write : null, {action: 'unmark'});
  const after = shownCtx(lane, s2).lanes.get(key) as Lane;
  assert.equal(unsharedEntries(after).mode, 'A', 'every entry unshared again');
  assert.equal(standupBadge(after), 3);
});

test('untick: a checked later entry marks the one before it; a double click writes once', () => {
  const lane = withStandup({shared: 3});
  const key = laneKey(lane);
  const s0: PanelState = {...INITIAL, cursorId: `L${key}`, mode: 'detail', tab: 'standup'};
  const [s1, first] = update(s0, {type: 'standupMark', key, id: 3}, shownCtx(lane, s0));
  assert.deepEqual(first?.type === 'standupMark' ? first.write : null, {action: 'mark', id: 2});
  assert.ok(first);
  const running = {...s1, pending: new Map(s1.pending).set(effectTarget(first), first.type)};
  const [, second] = update(running, {type: 'standupMark', key, id: 3}, shownCtx(lane, running));
  assert.equal(second, null, 'the second click of a double click writes nothing while the first runs');
  // a failed write puts the view's marker back
  const failed = settle(running, first, {ok: false, message: 'exit 6'});
  assert.equal((shownCtx(lane, failed).lanes.get(key) as Lane).standup?.shared, 3);
});

test('the panel drops its own marker once view.json agrees', () => {
  const lane = withStandup({shared: null});
  const map = new Map([[laneKey(lane), {shared: 2, at: Date.now()}]]);
  const snap = (shared: number | null) => ({...FIXTURE, lanes: [withStandup({shared})]});
  assert.equal(reconcileStandupShared(map, snap(null)).size, 1, 'kept while the view still differs');
  assert.equal(reconcileStandupShared(map, snap(2)).size, 0, 'dropped when the view agrees');
  // a closed lane with the same name does not hold it
  const old: Lane = {...withStandup({shared: null}), section: 'closed'};
  for (const lanes of [[withStandup({shared: 2}), old], [old, withStandup({shared: 2})]]) assert.equal(reconcileStandupShared(map, {lanes}).size, 0);
});

// exclude: the user leaves an entry out of the standup (the [-] toggle); it stays, dimmed, and [+] puts it back
const withExcluded = (s: Partial<Standup>): Lane => withStandup({...s, entries: TIMELINE.entries.map((e) => (e.id === 2 ? {...e, excluded: true} : e))});

test('exclude: the badge and A/B leave an excluded entry out; the marker keeps its meaning', () => {
  assert.equal(standupBadge(withExcluded({})), 2);
  assert.deepEqual(unsharedEntries(withExcluded({})).entries.map((e) => e.id), [1, 3]);
  assert.deepEqual(unsharedEntries(withExcluded({shared: 1})).entries.map((e) => e.id), [3]);
  assert.equal(unsharedEntries(withExcluded({shared: 1})).mode, 'B');
});

test('exclude: each entry has a toggle; an excluded one is dimmed at the bottom with [+]', () => {
  const lines = standupLines(withExcluded({}), NOW, 100);
  const texts = lines.map(lineText);
  const live = texts.filter((l) => /^\[[ x]\] \[-\]/.test(l));
  assert.equal(live.length, 2, texts.join('\n'));
  const at = texts.findIndex((l) => /^\[\+\] .*a token bucket per client/.test(l));
  assert.ok(at > texts.findIndex((l) => l.includes('renamed the limit flag')), 'below the others');
  assert.ok(texts.some((l) => /excluded \(1\)/.test(l)), 'its own heading');
  const box = lines[at]?.[0];
  assert.equal(box?.exclude, 2);
  assert.ok((lines[at] ?? []).slice(1).every((s) => s.color === 'dim' || s.color === 'grey' || s.color === 'blue' || s.text.trim() === ''), 'dimmed');
});

test('exclude: a click on [-] excludes at once, [+] includes; one write per lane; a failure puts it back', () => {
  const lane = withStandup({});
  const key = laneKey(lane);
  const s0: PanelState = {...INITIAL, cursorId: `L${key}`, mode: 'detail', tab: 'standup'};
  const ctx = shownCtx(lane, s0);
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines = standupLines(lane, NOW, d.width);
  const row = lines.findIndex((l) => lineText(l).includes('a token bucket'));
  const segs = lines[row] ?? [];
  const col = d.left + lineText(segs.slice(0, segs.findIndex((g) => g.exclude !== undefined))).length;
  assert.deepEqual(targetAt(s0, {layout: ctx.layout, lane, now: NOW}, d.top + 3 + row, col)?.intent, {type: 'standupExclude', key, id: 2});
  const [s1, ex] = update(s0, {type: 'standupExclude', key, id: 2}, ctx);
  assert.deepEqual(ex && ex.type === 'standupExclude' ? {id: ex.id, exclude: ex.exclude} : null, {id: 2, exclude: true});
  assert.ok(ex);
  const running = {...s1, pending: new Map(s1.pending).set(effectTarget(ex), ex.type)};
  const shown = shownCtx(lane, running).lanes.get(key) as Lane;
  assert.equal(standupBadge(shown), 2, 'the badge follows at once');
  assert.match(lineText(standupLines(shown, NOW, d.width, {pending: running.pending}).find((l) => lineText(l).includes('a token bucket')) ?? []), /^\[\+ …\]/);
  const [, again] = update(running, {type: 'standupExclude', key, id: 2}, shownCtx(lane, running));
  assert.equal(again, null, 'one write per lane at a time');
  const back = settle(running, ex, {ok: false, message: 'exit 6'});
  assert.equal(standupBadge(shownCtx(lane, back).lanes.get(key) as Lane), 3, 'a failed write puts it back');
  const ok = settle(running, ex, {ok: true, message: 'ok'});
  const [, inc] = update(ok, {type: 'standupExclude', key, id: 2}, shownCtx(lane, ok));
  assert.deepEqual(inc && inc.type === 'standupExclude' ? inc.exclude : null, false, '[+] includes it again');
});

// share all: one click shares every entry of a lane, as the [ ] click on its newest entry does
test('share all: [share all] in the tab header while something is not shared; a click shares up to the newest entry', () => {
  const lane = withStandup({shared: 1});
  const key = laneKey(lane);
  const s0: PanelState = {...INITIAL, cursorId: `L${key}`, mode: 'detail', tab: 'standup'};
  const ctx = shownCtx(lane, s0);
  const d = ctx.layout.detail;
  assert.ok(d);
  const lines = standupLines(lane, NOW, d.width);
  const row = lines.findIndex((l) => l.some((s) => s.shareAll === true));
  assert.ok(row >= 0, lines.map(lineText).join('\n'));
  assert.match(lineText(lines[row] ?? []), /\[share all\]/);
  assert.equal(standupLines(withStandup({shared: 3}), NOW, d.width).some((l) => l.some((s) => s.shareAll === true)), false, 'nothing new: no button');
  const segs = lines[row] ?? [];
  const col = d.left + lineText(segs.slice(0, segs.findIndex((g) => g.shareAll === true))).length;
  assert.deepEqual(targetAt(s0, {layout: ctx.layout, lane, now: NOW}, d.top + 3 + row, col)?.intent, {type: 'standupShare', keys: [key]});
  const [s1, e] = update(s0, {type: 'standupShare', keys: [key]}, ctx);
  assert.deepEqual(e && e.type === 'standupShare' ? e.lanes.map((l) => l.lane) : null, [lane.lane]);
  assert.ok(e);
  // the marker shows at the newest entry at once, the badge is 0
  const running = {...s1, pending: new Map(s1.pending).set(effectTarget(e), e.type)};
  const shown = shownCtx(lane, running).lanes.get(key) as Lane;
  assert.equal(shown.standup?.shared, 3);
  assert.equal(standupBadge(shown), 0);
  const [, again] = update(running, {type: 'standupMark', key, id: 2}, shownCtx(lane, running));
  assert.equal(again, null, 'one write per lane at a time');
  const back = settle(running, e, {ok: false, message: 'exit 6'});
  assert.equal((shownCtx(lane, back).lanes.get(key) as Lane).standup?.shared, 1, 'a failed write puts the marker back');
  const [, none] = update(s0, {type: 'standupShare', keys: [laneKey(withStandup({shared: 3}))]}, shownCtx(withStandup({shared: 3}), s0));
  assert.equal(none, null, 'nothing new: no write');
});

test('share all: the marker is the newest entry; an excluded entry stays excluded', () => {
  const lane = withExcluded({});
  const key = laneKey(lane);
  const s0: PanelState = {...INITIAL, cursorId: `L${key}`, mode: 'detail', tab: 'standup'};
  const [s1] = update(s0, {type: 'standupShare', keys: [key]}, shownCtx(lane, s0));
  const shown = shownCtx(lane, s1).lanes.get(key) as Lane;
  assert.equal(shown.standup?.shared, 3);
  assert.deepEqual(shown.standup?.entries.map((x) => x.excluded === true), [false, true, false]);
});
