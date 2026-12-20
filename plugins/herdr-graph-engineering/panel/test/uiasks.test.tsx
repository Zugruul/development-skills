// A ui-design hub decision a lane waits on (view.json ui_asks, src/uiasks.sh) under NEEDS YOU: one title per
// card with [open], its only action beside [x]; [open] (and Enter) opens that lane's own hub page. The
// browser opener is a stub in every test here (GRAPH_BROWSER): no real browser opens.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout} from '../src/model/layout.js';
import {moves, moveTitleRow, type Move} from '../src/model/next-move.js';
import {openRequests} from '../src/model/requests.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {itemButtons} from '../src/model/targets.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type PanelState} from '../src/state/hit.js';
import {livePane} from './live-pane.js';

const INITIAL: PanelState = {...INITIAL_FOLDED, needsOpen: true};
const base = (name: string): Lane => FIXTURE.lanes.find((l) => l.lane === name) as Lane;
const alpha: Lane = {...base('checkout-retry'), lane: 'envvars', section: 'needs', questions: [], asks: [], question: '', question_live: false,
  ui_asks: [{id: 'envvars-placement', title: 'Where do env vars go?', url: 'http://127.0.0.1:4747', created: 1796000000}]};
const beta: Lane = {...base('checkout-retry'), lane: 'header', root: '/work/other-app', section: 'needs', questions: [], asks: [], question: '', question_live: false,
  ui_asks: [{id: 'header-layout', title: 'Header layout', url: 'http://127.0.0.1:4748', created: 1796000100}]};
const SNAP: ViewSnapshot = {...FIXTURE, needs: [], lanes: [alpha, beta]};

function ctxFor(snap: ViewSnapshot, state: PanelState): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: 78});
  return {rows, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(80, 40, state.mode), needs: snap.needs, now: snap.now};
}
const titles = (rows: readonly Row[]) => rows.filter((r): r is Extract<Row, {kind: 'title'}> => r.kind === 'title');

test('view.json ui_asks reach the lane; one without an http url is dropped', () => {
  const raw = {view_version: 1, lane: 'envvars', root: '/r', repo: '/r', section: 'needs', pattern_name: 'solo',
    ui_asks: [{id: 'envvars-placement', title: 'T', url: 'http://127.0.0.1:4747', created: 1}, {id: 'bad', title: 'B', url: 'file:///etc/hosts', created: 2}]};
  const v = parseView(JSON.stringify([raw]));
  const lane = 'lanes' in v ? v.lanes[0] : undefined;
  assert.deepEqual(lane?.ui_asks, [{id: 'envvars-placement', title: 'T', url: 'http://127.0.0.1:4747', created: 1}]);
});

// the engine's own files: ui-asks.sh writes the record, src/uiasks.sh reads it for the next view (tests/section-textasks.sh runs the engine)
test('[dismiss] of a live ask, the whole way: the view\'s gen reaches ui-asks.sh, the ask leaves the next view, and a new gen shows', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-live-dismiss-'));
  try {
    const scriptsDir = resolve('..', 'scripts');
    const env = {...process.env, XDG_STATE_HOME: dir};
    const view = (gen: string): ViewSnapshot => {
      const hidden = JSON.parse(execFileSync('bash', ['-c', '. "$1/src/common.sh"; . "$1/src/uiasks.sh"; live_dismissed_json', '_', scriptsDir], {env, encoding: 'utf8'})) as string[];
      const asks = [{node: 'impl', agent: 'claude-x', text: 'Which port?', gen}].filter((a) => !hidden.includes(['/r', 'envvars', a.node, a.agent, a.gen].join('\t')));
      const v = parseView(JSON.stringify([{view_version: 1, lane: 'envvars', root: '/r', repo: '/r', section: 'needs', pattern_name: 'solo', asks}]));
      return {...SNAP, lanes: 'lanes' in v ? v.lanes : []};
    };
    const first = view('c12.5');
    const lane = first.lanes[0] as Lane;
    const ask = openRequests(lane)[0];
    assert.deepEqual(ask?.ref, {kind: 'live', node: 'impl', agent: 'claude-x', gen: 'c12.5'});
    const row = moveTitleRow(moves(first, '')[0] as Move);
    assert.ok(row && row.dismiss.kind === 'live');
    const done = await realEffects({scriptsDir, sessionDir: dir, env}).run({type: 'dismiss', target: row.dismiss, lane, title: row.title});
    assert.equal(done.ok, true, done.message);
    assert.equal(openRequests(view('c12.5').lanes[0] as Lane).length, 0, 'the dismissed ask is gone');
    assert.equal(openRequests(view('c12.6').lanes[0] as Lane).length, 1, 'the next ask shows');
    const bare = parseView(JSON.stringify([{view_version: 1, lane: 'envvars', root: '/r', repo: '/r', section: 'needs', pattern_name: 'solo', asks: [{node: 'impl', agent: 'x', text: 'T', gen: ''}]}]));
    assert.ok('lanes' in bare && !('gen' in (bare.lanes[0]?.asks?.[0] ?? {})), 'an empty gen is left out');
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('each lane gets its own NEEDS YOU item, named by its card, with [open] to its own hub and [x]', () => {
  const ctx = ctxFor(SNAP, INITIAL);
  const ui = titles(ctx.rows).filter((r) => r.ref?.kind === 'ui');
  assert.deepEqual(ui.map((r) => [r.key, r.title, r.open]), [
    [laneKey(alpha), 'UI decision: Where do env vars go?', 'http://127.0.0.1:4747/decision/envvars-placement'],
    [laneKey(beta), 'UI decision: Header layout', 'http://127.0.0.1:4748/decision/header-layout'],
  ]);
  for (const r of ui) assert.deepEqual(itemButtons(r, new Map(), new Map()).map((b) => b.text), ['[open]', '[x]']);
  const cards = moves(SNAP, '').filter((m) => m.kind === 'ui');
  assert.equal(cards.length, 2, 'the next move card offers both');
});

test('[open], Enter and the card all open that lane\'s hub URL; [x] dismisses through ui-asks.sh', () => {
  const ctx = ctxFor(SNAP, INITIAL);
  const row = titles(ctx.rows).find((r) => r.key === laneKey(beta) && r.ref?.kind === 'ui');
  assert.ok(row);
  const at = {...INITIAL, cursorId: row.id};
  assert.deepEqual(update(at, {type: 'start'}, ctx)[1], {type: 'openUrl', url: 'http://127.0.0.1:4748/decision/header-layout'});
  assert.deepEqual(update(at, {type: 'activate'}, ctx)[1], {type: 'openUrl', url: 'http://127.0.0.1:4748/decision/header-layout'});
  const [, x] = update(at, {type: 'close'}, ctx);
  assert.equal(x?.type, 'dismiss');
  assert.deepEqual(x?.type === 'dismiss' ? x.target : null, {kind: 'ui', key: laneKey(beta), id: 'header-layout', created: 1796000100});
});

test('effects: [open] calls the (stub) opener with the hub URL; [x] runs ui-asks.sh dismiss', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-uiasks-'));
  try {
    const log = join(dir, 'opened.txt');
    const browser = join(dir, 'browser');
    writeFileSync(browser, `#!/bin/sh\nprintf '%s\\n' "$@" >> '${log}'\n`);
    chmodSync(browser, 0o755);
    writeFileSync(join(dir, 'ui-asks.sh'), `printf '%s\\n' "$@" > '${join(dir, 'dismiss.txt')}'\necho DISMISSED\n`);
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, ...livePane(dir), GRAPH_BROWSER: browser}});
    const opened = await fx.run({type: 'openUrl', url: 'http://127.0.0.1:4748'});
    assert.equal(opened.ok, true, opened.message);
    for (let i = 0; i < 50 && !readSafe(log); i += 1) await new Promise((r) => setTimeout(r, 20));
    assert.equal(readSafe(log), 'http://127.0.0.1:4748\n');
    const done = await fx.run({type: 'dismiss', target: {kind: 'ui', key: laneKey(beta), id: 'header-layout', created: 1796000100}, lane: beta, title: 'UI decision: Header layout'});
    assert.equal(done.ok, true, done.message);
    assert.equal(readSafe(join(dir, 'dismiss.txt')), ['dismiss', '--repo', '/work/other-app', '--lane', 'header', '--id', 'header-layout', '--created', '1796000100', ''].join('\n'));
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

function readSafe(p: string): string {
  try { return readFileSync(p, 'utf8'); } catch { return ''; }
}
