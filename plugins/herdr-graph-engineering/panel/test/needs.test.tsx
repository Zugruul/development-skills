// NEEDS YOU entries: a short title line with [x] at its right end; a click on [x]
// dismisses the entry (an orchestrator entry is removed, a lane question withdrawn).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey, shortTitle} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {PANE_LINK} from '../src/model/markdown.js';
import {DISMISS_MARK, FOCUS_MARK} from '../src/model/row-model.js';
import {buildRows, isSelectable, laneHeadPrs, type Row} from '../src/model/rows.js';
import {itemButtons} from '../src/model/targets.js';
import {laneHeadStart} from '../src/model/targets-cells.js';
import type {Lane, ViewSnapshot} from '../src/model/types.js';
import {mouseIntents} from '../src/input/mouse.js';
import {mockEffects, DISMISS_REASON} from '../src/source/effects.js';
import {sessionNeeds} from '../src/source/live-source.js';
import {MockSource} from '../src/source/view-source.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type Effect} from '../src/state/hit.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;
import {panelLayout, splitWidth} from '../src/model/layout.js';
import {App} from '../src/ui/App.js';

const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');

/** The fixture with titles: one orchestrator entry with a title, one without; lane questions with text. */
const TITLED: ViewSnapshot = {
  ...FIXTURE,
  needs: [
    {session: 'graph', id: 1, title: 'Reload the plugins', text: 'PR 671 and 674 merged. Run /reload-plugins so the new version runs in every pane.', prompts: ['/reload-plugins']},
    {session: 'graph', id: 2, text: 'An old entry written before titles existed, a long paragraph that goes on', prompts: []},
  ],
  lanes: FIXTURE.lanes.map((l) => (l.lane !== 'checkout-retry' ? l : {
    ...l,
    question_live: false,
    questions: [
      {id: 1, node: 'impl', kind: 'agent', asked_at: null, title: 'Retry or fail on 409?', text: l.question},
      {id: 2, node: '', kind: 'close', asked_at: null, title: 'Close lane?', text: 'Close lane checkout-retry?'},
    ],
  })),
};

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 60};
const titles = (rows: readonly Row[]): Extract<Row, {kind: 'title'}>[] => rows.filter((r): r is Extract<Row, {kind: 'title'}> => r.kind === 'title');

test('shortTitle: the given title, else the first 5 words of the first line', () => {
  assert.equal(shortTitle('Reload the plugins', 'whatever'), 'Reload the plugins');
  assert.equal(shortTitle('', 'Retry the capture with the same key or fail\nmore'), 'Retry the capture with the…');
  assert.equal(shortTitle(undefined, 'Staging or production?'), 'Staging or production?');
});

test('each NEEDS YOU entry starts with a title row that can be dismissed', () => {
  const t = titles(buildRows(TITLED, OPT));
  assert.deepEqual(t.map((r) => r.title), ['Reload the plugins', 'An old entry written before…', 'Retry or fail on 409?']);
  assert.deepEqual(t.map((r) => r.dismiss), [
    {kind: 'orch', session: 'graph', id: 1},
    {kind: 'orch', session: 'graph', id: 2},
    {kind: 'question', key: laneKey(TITLED.lanes[0] as Lane), id: 1},
  ]);
  assert.ok(t.every(isSelectable), 'a title row is a cursor stop');
});

test('the detail stays below the title: the orchestrator text and the question text', () => {
  const rows = buildRows(TITLED, OPT);
  const at = rows.findIndex((r) => r.kind === 'title' && r.title === 'Reload the plugins');
  assert.match(JSON.stringify(rows[at + 1]), /PR 671 and 674 merged/);
  assert.ok(rows.some((r) => r.kind === 'question' && r.text.includes('payment gateway')));
});

test('old entries without a title still render, with a title from their text', () => {
  const t = titles(buildRows(FIXTURE, OPT));
  assert.deepEqual(t.map((r) => r.title), ['Reload the plugins so the…', 'The payment gateway returns 409…']);
});

for (const columns of [40, 70, 130]) {
  test(`at ${columns} columns the title line ends with [x] at the right edge of the list`, () => {
    const app = render(<App initial={{needsOpen: true}} source={new MockSource(TITLED)} effects={mockEffects} size={{columns, rows: 40}} mouse={false} />);
    const all = strip(app.lastFrame()).split('\n');
    // the list under the next move card (its dashed rule): the card shows the first title too
    const lines = all.slice(all.findIndex((l) => /^ ╌+$/.test(l)) + 1);
    const {list} = splitWidth(columns);
    // [start] sits left of [x], and [focus] left of [start] when the item's agent is blocked: at 40
    // columns the titles are cut, never a button
    for (const title of columns < 70 ? ['Reload the', 'Retry or fa'] : ['Reload the plugins', 'Retry or fail on 409?']) {
      const line = lines.find((l) => l.includes(title));
      assert.ok(line, `a line shows "${title}"`);
      assert.equal(line.indexOf('[x]'), 1 + list - 3, `"${line}": [x] ends at column ${1 + list}`);
    }
    app.unmount();
  });
}

test('a very narrow list cuts the title, never the [x]', () => {
  const rows = buildRows(TITLED, {...OPT, width: 16});
  const t = titles(rows)[0];
  assert.ok(t && t.text.length <= 16 - 4, `"${t?.text}" leaves room for " [x]"`);
  assert.match(t?.text ?? '', /…$/);
});

// update(): a click on the [x] cell of a title row dismisses that entry (a click's column counts from the list's first cell)
function ctxFor(width = 60): Context {
  const rows = buildRows(TITLED, {...OPT, width});
  return {rows, lanes: new Map(TITLED.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 40, listWidth: width, detail: null}};
}
function clickOn(title: string, col: (width: number) => number, width = 60): Effect | null {
  const ctx = ctxFor(width);
  const line = ctx.rows.findIndex((r) => r.kind === 'title' && r.title === title);
  return update(INITIAL, {type: 'click', line, col: col(width)}, ctx)[1];
}

test('a click on [x] of an orchestrator entry asks to remove it', () => {
  const e = clickOn('Reload the plugins', (w) => w - 2);
  assert.deepEqual(e && e.type === 'dismiss' ? e.target : null, {kind: 'orch', session: 'graph', id: 1});
});

test('a click on [x] of a lane question asks to withdraw it', () => {
  const e = clickOn('Retry or fail on 409?', (w) => w - 3);
  assert.equal(e?.type, 'dismiss');
  assert.equal(e?.type === 'dismiss' && e.target.kind === 'question' ? e.target.id : 0, 1);
  assert.equal(e?.type === 'dismiss' ? e.lane?.lane : '', 'checkout-retry');
});

test('a click on the title text only selects it', () => {
  assert.equal(clickOn('Reload the plugins', () => 2), null);
});

test('x on a selected title row dismisses it too', () => {
  const ctx = ctxFor();
  const id = ctx.rows.find((r) => r.kind === 'title' && r.title === 'Reload the plugins')?.id ?? null;
  const [, e] = update({...INITIAL, cursorId: id}, {type: 'close'}, ctx);
  assert.equal(e?.type, 'dismiss');
});

test('the mouse report carries the column, from the list\'s first cell (screen column 2)', () => {
  assert.deepEqual(mouseIntents('\x1b[<0;57;3M', 1), [{type: 'click', line: 2, col: 55}]);
});

// panel actions stay mocked here (the real ones are panel-ink PR 3): the mock names the path it would run
test('the dismiss effect is mocked: it names session.sh del or lane.sh withdraw with the reason', async () => {
  assert.match((await mockEffects.run({type: 'dismiss', target: {kind: 'orch', session: 'graph', id: 3}, title: 'Reload'})).message,
    /^mock: session\.sh del --session graph --list needs --id 3$/);
  const lane = TITLED.lanes[0] as Lane;
  assert.match((await mockEffects.run({type: 'dismiss', target: {kind: 'question', key: laneKey(lane), id: 1}, lane, title: 'Retry'})).message,
    /mock: lane\.sh withdraw --lane checkout-retry --id 1 --reason "dismissed by the user in the panel"/);
  assert.equal(DISMISS_REASON, 'dismissed by the user in the panel');
});

// the keys: up/down (and j/k) move into, through and out of the NEEDS YOU items
function walk(from: string | null, keys: readonly string[]): string[] {
  let state = {...INITIAL, cursorId: from};
  const seen: string[] = [];
  for (const k of keys) {
    const intent = k === 'up' ? {type: 'move' as const, delta: -1} : {type: 'move' as const, delta: 1};
    state = update(state, intent, ctxFor())[0];
    const row = ctxFor().rows.find((r) => r.id === state.cursorId);
    seen.push(row ? `${row.kind}:${row.kind === 'title' ? row.title : row.kind === 'lane' ? row.lane.lane : row.kind === 'prompt' ? row.text : row.id}` : 'none');
  }
  return seen;
}

test('keys: from the first lane below NEEDS YOU, up walks every NEEDS YOU item to the top, down walks back', () => {
  const below = ctxFor().rows.find((r) => r.kind === 'lane' && r.lane.section !== 'needs')?.id ?? null;
  const up = walk(below, Array(30).fill('up'));
  for (const item of ['title:Reload the plugins', 'prompt:/reload-plugins', 'title:An old entry written before…', 'lane:checkout-retry', 'title:Retry or fail on 409?', 'lane:flaky-login-test']) {
    assert.ok(up.includes(item), `up reaches ${item}: ${up.join(' > ')}`);
  }
  assert.equal(up.at(-1), 'title:Reload the plugins', 'the first item stays the top');
  const down = walk('O graph:1'.replace(' ', ''), Array(30).fill('down'));
  assert.ok(down.includes('lane:flaky-login-test') && down.some((s) => s.startsWith('lane:') && !['lane:checkout-retry', 'lane:flaky-login-test'].includes(s)),
    `down leaves NEEDS YOU into the next section: ${down.join(' > ')}`);
});

test('keys: with nothing selected, the first down selects the first NEEDS YOU item', () => {
  assert.deepEqual(walk(null, ['down']), ['title:Reload the plugins']);
});

test('keys: j and k are the same moves as the arrows', async () => {
  const {keyToIntent} = await import('../src/input/keys.js');
  assert.deepEqual(keyToIntent('j', {} as never, 'list'), {type: 'move', delta: 1});
  assert.deepEqual(keyToIntent('k', {} as never, 'list'), {type: 'move', delta: -1});
});

test('Enter acts on the selected NEEDS YOU item', () => {
  const ctx = ctxFor();
  const at = (title: string): string | null => ctx.rows.find((r) => r.kind === 'title' && r.title === title)?.id ?? null;
  // an orchestrator title types its first prompt; without one it says how to dismiss it
  assert.deepEqual(update({...INITIAL, cursorId: at('Reload the plugins')}, {type: 'activate'}, ctx)[1], {type: 'typePrompt', session: 'graph', entry: 1, index: 0, text: '/reload-plugins'});
  assert.match(update({...INITIAL, cursorId: at('An old entry written before…')}, {type: 'activate'}, ctx)[0].message, /x dismisses it/);
  // a lane question opens the answer popup
  assert.equal(update({...INITIAL, cursorId: at('Retry or fail on 409?')}, {type: 'activate'}, ctx)[0].popup?.kind, 'answer');
});

test('mounted: down then Enter on the first NEEDS YOU item runs its action', async () => {
  const seen: Effect[] = [];
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(TITLED)} effects={mockEffects} size={{columns: 70, rows: 40}} mouse={false} onEffect={(e) => seen.push(e)} />);
  app.stdin.write('\x1b[B');
  await tick();
  app.stdin.write('\r');
  await tick();
  assert.deepEqual(seen.map((e) => e.type), ['typePrompt']);
  app.unmount();
});

test('sessionNeeds keeps the title of an entry', () => {
  assert.deepEqual(sessionNeeds('graph', JSON.stringify({needs: [{id: 9, text: 'an item of an older release: no reason'}]})), [], 'the orchestrator decides it');
  const needs = sessionNeeds('graph', JSON.stringify({needs: [{id: 1, person: 'access', title: 'Reload', text: 't'}, {id: 2, person: 'access', text: 'old'}]}));
  assert.deepEqual(needs.map((n) => n.title ?? null), ['Reload', null]);
});

// A grouped need (session.sh add --group: a lane's action items) is ONE NEEDS YOU entry, folded by
// default; unfolded, the report once and one short line per item, each with its own [send].
const GROUPED: ViewSnapshot = {
  ...FIXTURE,
  needs: [{session: 'graph', id: 9, title: '3 action items from lane multi-server', group: true, lane: 'multi-server',
    text: 'Action items of lane multi-server: send one to act on it, or dismiss them. Report: /r/report.md',
    prompts: ['new-lane: Start P1 (action item of lane multi-server)', 'other: Pick the approach (action item of lane multi-server)', 'handoff-doc: Write the handoff (action item of lane multi-server)']}],
};
function groupCtx(flipped: ReadonlySet<string>): Context {
  const rows = buildRows(GROUPED, {...OPT, flipped});
  return {rows, lanes: new Map(GROUPED.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 40, listWidth: 60, detail: null}};
}

test('a grouped need is one folded NEEDS YOU entry: its title and nothing more', () => {
  const rows = buildRows(GROUPED, OPT);
  const t = titles(rows).filter((r) => r.dismiss.kind === 'orch');
  assert.deepEqual(t.map((r) => r.title), ['3 action items from lane multi-server']);
  assert.match(t[0]?.text ?? '', /▸ 3 action items/);
  assert.equal(t[0]?.prompt, undefined, 'no [send] on the group title');
  assert.equal(rows.filter((r) => r.kind === 'prompt').length, 0, 'folded: no item line');
});

test('Enter unfolds the group: the report once, then one line per item with its own [send]', () => {
  const ctx = groupCtx(new Set());
  const [s] = update({...INITIAL, cursorId: 'Ograph:9'}, {type: 'activate'}, ctx);
  assert.ok(s.flipped.has('Ggraph:9'));
  const rows = buildRows(GROUPED, {...OPT, flipped: s.flipped});
  const prompts = rows.filter((r): r is Extract<Row, {kind: 'prompt'}> => r.kind === 'prompt');
  assert.deepEqual(prompts.map((p) => p.send), [true, true, true]);
  assert.equal(rows.filter((r) => r.kind === 'orch' && r.text.includes('/r/report.md')).length, 1, 'the report path once');
  assert.match(titles(rows)[0]?.text ?? '', /▾ 3 action items/);
  // a click on a line's [send] types that item's prompt at once
  const open = groupCtx(s.flipped);
  const line = open.rows.findIndex((r) => r.kind === 'prompt' && r.index === 1);
  const [, e] = update(s, {type: 'click', line, col: 7}, open);
  assert.deepEqual(e, {type: 'typePrompt', session: 'graph', entry: 9, index: 1, text: 'other: Pick the approach (action item of lane multi-server)'});
});

test('mounted: an unfolded group draws [send] on each item line', async () => {
  const app = render(<App source={new MockSource(GROUPED)} effects={mockEffects} size={{columns: 80, rows: 40}} mouse={false} initial={{needsOpen: true, flipped: new Set(['Ggraph:9'])}} />);
  await tick();
  const frame = strip(app.lastFrame());
  assert.equal((frame.match(/▶ \[send\]/g) ?? []).length, 3);
  app.unmount();
});

test('sessionNeeds keeps the group flag', () => {
  const needs = sessionNeeds('graph', JSON.stringify({needs: [{id: 1, person: 'access', text: 't', group: true, prompts: ['a']}, {id: 2, person: 'access', text: 'u'}]}));
  assert.deepEqual(needs.map((n) => n.group ?? false), [true, false]);
});

// The [x] of a NEEDS YOU item opened VS Code (a user report): the panel's row buttons act in the
// list and in the detail, and no click on a list row opens a link or a path but a PR number.
const PATHS = 'Pick 1 of 10 Copilot mockups. Files: /home/u/work/mock/option-01.png and /home/u/work/README.md. Hub: http://127.0.0.1:4748/hub/session/abc then reply';
const WITH_PATHS: ViewSnapshot = {...TITLED, lanes: TITLED.lanes.map((l) => (l.lane !== 'checkout-retry' ? l : {
  ...l, question: PATHS, questions: [{id: 1, node: 'impl', kind: 'agent', asked_at: null, title: 'Pick 1 of 10 Copilot mockups', text: PATHS}]}))};

function layoutCtx(columns: number, mode: 'list' | 'detail'): Context {
  const layout = panelLayout(columns, 40, mode);
  const rows = buildRows(WITH_PATHS, {...OPT, width: layout.listWidth});
  return {rows, lanes: new Map(WITH_PATHS.lanes.map((l) => [laneKey(l), l])), listHeight: 40, detail: NO_EXTENT, popup: NO_EXTENT, layout, columns};
}
const laneState = (ctx: Context, mode: 'list' | 'detail') =>
  ({...INITIAL, mode, cursorId: ctx.rows.find((r) => r.kind === 'lane' && r.lane.lane === 'checkout-retry')?.id ?? null});

test('in the detail, [x] of a NEEDS YOU item withdraws it and [start] starts it, as in the list', () => {
  for (const mode of ['list', 'detail'] as const) {
    const ctx = layoutCtx(130, mode);
    const w = ctx.layout.listWidth;
    const line = ctx.rows.findIndex((r) => r.kind === 'title' && r.title.startsWith('Pick 1'));
    assert.ok(line >= 0 && line < ctx.layout.listRows);
    const state = laneState(ctx, mode);
    for (const col of [w - 3, w - 2, w - 1]) {
      const e = update(state, {type: 'click', line, col}, ctx)[1];
      assert.equal(e?.type, 'dismiss', `${mode}: [x] at column ${col}`);
      assert.equal(e?.type === 'dismiss' && e.target.kind === 'question' ? e.target.id : 0, 1);
    }
    for (const col of [w - 11, w - 5]) {
      assert.equal(update(state, {type: 'click', line, col}, ctx)[1]?.type, 'startItem', `${mode}: [start] at column ${col}`);
    }
  }
});

/** The columns of a title row's [focus] (left of [start] and [x]) and the pane it switches to. */
function focusCols(row: Row | undefined, width: number, state: PanelStateOpen): {from: number; to: number; url: string} | null {
  if (row?.kind !== 'title' || !row.pane) return null;
  const start = itemButtons(row, state.pending, state.outcomes).find((b) => b.intent.type === 'start')?.text.length ?? 0;
  const to = width - DISMISS_MARK.length - 1 - start - 1;
  return {from: to - FOCUS_MARK.length, to, url: PANE_LINK + row.pane};
}

test('no click on a list row opens a link or a path (only a PR number opens its pull request, also on a lane head), in the list and the detail', () => {
  for (const columns of [80, 130]) {
    for (const mode of ['list', 'detail'] as const) {
      const ctx = layoutCtx(columns, mode);
      for (const state of [INITIAL, laneState(ctx, mode)]) {
        for (let line = 0; line < Math.min(ctx.rows.length, ctx.layout.listRows); line++) {
          const row = ctx.rows[line];
          if (row?.kind === 'pr') continue;
          const w = ctx.layout.listWidth;
          const heads = row?.kind === 'lane' ? laneHeadPrs(row.lane, w, false, laneHeadStart(row.lane, w, state.pending, state.outcomes)?.text).prs : [];
          const focus = focusCols(row, w, state);
          for (let col = 0; col < w; col++) {
            const e = update(state, {type: 'click', line, col}, ctx)[1];
            const own = heads.find((p) => col >= p.from && col < p.to);
            if (own) { assert.deepEqual(e, {type: 'openUrl', url: own.url}); continue; }
            // [focus] of an item that points at a pane switches Herdr to that pane: it opens no link and no path
            if (focus && col >= focus.from && col < focus.to) { assert.deepEqual(e, {type: 'openUrl', url: focus.url}); continue; }
            assert.notEqual(e?.type, 'openUrl', `${columns} ${mode} line ${line} (${ctx.rows[line]?.kind}) col ${col}: ${JSON.stringify(e)}`);
          }
        }
      }
    }
  }
});
