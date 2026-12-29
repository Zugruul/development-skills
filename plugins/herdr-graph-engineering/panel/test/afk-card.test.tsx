// The AFK card: while AFK is on (view-repos.json orchestrators[].afk), "AFK ON", then [turn off], in the right
// column of the next move card: under the counter with [‹][›] and the item's number, all right-aligned. A narrow
// pane puts it under the card on one line. [turn off] (a click, or u) asks the orchestrator to run
// /herdr-graph-engineering:afk off; the panel never writes the session file.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import type {Key} from 'ink';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {splitWidth} from '../src/model/layout.js';
import {afkOffMessage, afkTargets} from '../src/model/afk.js';
import {afkSide} from '../src/model/afk-card-cells.js';
import {cardLines, cardTargetAt} from '../src/model/next-move-cells.js';
import {moves, type CardButton} from '../src/model/next-move.js';
import type {Lane, OrchestratorNeed, Orchestrator, RepoFacts, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent, KEY_HELP} from '../src/input/keys.js';
import {parseRepos} from '../src/source/parse-view.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import {AFK_OFF_TARGET, effectTarget, HANDED_MS, openHanded, settle, type Effect} from '../src/state/update.js';

const orch = (name: string, afk: boolean, extra: Partial<Orchestrator> = {}): Orchestrator => ({name, session: name, status: 'idle', pane: `w1:${name}`, tab: '', afk, ...extra});
const repos = (...o: Orchestrator[]): RepoFacts => ({orchestrators: o, keeps: []});
const need = (id: number, title: string): OrchestratorNeed => ({session: 'graph', id, title, text: `${title} now`, prompts: []});
const WITH_NEEDS: ViewSnapshot = {...FIXTURE, needs: [need(1, 'Bump the version'), need(2, 'Plugins updated')]};
const ON: ViewSnapshot = {...WITH_NEEDS, repos: repos(orch('graph', true))};
const OFF: ViewSnapshot = {...WITH_NEEDS, repos: repos(orch('graph', false))};
const LONG = Array.from({length: 60}, (_, i) => `word${i}`).join(' ');
const withNeeds = (afk: boolean, ...needs: OrchestratorNeed[]): ViewSnapshot => ({...FIXTURE, lanes: [], needs, repos: repos(orch('graph', afk))});
const MERGED = FIXTURE.lanes.filter((l) => l.section === 'merged');
/** One item with a number (#694), and merged lanes: items with no number. */
const mixed = (afk: boolean): ViewSnapshot => ({...FIXTURE, lanes: MERGED, needs: [need(694, 'Bump the version')], repos: repos(orch('graph', afk))});
const EMPTY_ON: ViewSnapshot = {...FIXTURE, needs: [], lanes: [], repos: repos(orch('graph', true))};

function ctxFor(snap: ViewSnapshot, columns = 100, rows = 40, state: PanelState = INITIAL) {
  return contextFor(state, {snap, lanes: new Map(snap.lanes.map((l: Lane) => [laneKey(l), l])), columns, paneRows: rows,
    listWidth: splitWidth(columns).list, rowsFor: createRowsCache()});
}
const text = (snap: ViewSnapshot, columns = 100, rows = 40): string[] => ctxFor(snap, columns, rows).card.lines.map((l) => l.map((s) => s.text).join(''));

test('view-repos.json: an orchestrator keeps its afk; a missing or false one is off', () => {
  const r = parseRepos(JSON.stringify({view_version: 1, repos: [], orchestrators: [
    {name: 'graph', session: 'graph', status: 'idle', pane: 'p1', tab: 't1', afk: true},
    {name: 'graph-2', session: 'two', status: 'idle', pane: 'p2', tab: 't2'},
  ]}));
  assert.deepEqual(r?.orchestrators.map((o) => [o.name, o.afk === true]), [['graph', true], ['graph-2', false]]);
});

test('afkTargets: only the orchestrators with AFK on, the one in the panel tab first', () => {
  const r = repos(orch('graph', true), orch('graph-2', false), orch('graph-3', true, {tab: 't3'}));
  assert.deepEqual(afkTargets([], 't3', r), ['graph-3', 'graph']);
  assert.deepEqual(afkTargets([], '', repos(orch('graph', false))), []);
  assert.deepEqual(afkTargets([], '', undefined), []);
});

test('the title says how many digest lines need the user, in each place of the card', () => {
  const r = parseRepos(JSON.stringify({view_version: 1, repos: [], orchestrators: [{name: 'graph', session: 'graph', status: 'idle', pane: 'p1', tab: 't1', afk: true, digest: 3}]}));
  assert.equal(r?.orchestrators[0]?.digest, 3);
  const on: ViewSnapshot = {...WITH_NEEDS, repos: repos(orch('graph', true, {digest: 3}), orch('graph-2', false, {digest: 9}))};
  for (const [columns, rows] of [[100, 40], [100, 16], [50, 40]] as const) {
    const out = text(on, columns, rows);
    assert.ok(out.some((l) => l.includes('AFK ON · 3')), `${columns}x${rows}: ${out.join('|')}`);
    assert.ok(out.every((l) => l.length <= columns), `${columns}x${rows}: no line is too long`);
  }
  assert.ok(text(ON).every((l) => !l.includes('AFK ON ·')), 'no digest line: the title alone');
});

/** The right column of the card: its lines from the column on, trimmed; and what stands left of it. */
const COL = 13; // "1 of 4 [‹][›]"
const rightOf = (lines: readonly string[], width: number): string[] => lines.slice(0, -1).map((l) => l.slice(width - COL).trim());

test('AFK on: the counter, the number, AFK ON and [turn off] stand in one right column, all ending at the last column', () => {
  // 65 columns: the narrowest pane with the AFK lines in the column (the card is 63 wide)
  for (const columns of [65, 80, 100, 160]) {
    const width = columns - 2;
    for (const [name, needs] of [['1 Reason line', [need(694, 'Bump the version')]], ['a long Reason', [{...need(694, 'Bump the version'), text: LONG}]],
      ['also:', [need(694, 'Bump the version'), need(695, 'Plugins updated')]], ['a long Reason and also:', [{...need(694, 'Bump the version'), text: LONG}, need(695, 'Plugins updated')]]] as const) {
      const at = `${name} at ${columns}`;
      const lines = text(withNeeds(true, ...needs), columns);
      assert.ok(lines.every((l) => l.length === width), `every line has the full width (${at}): ${lines.map((l) => l.length).join(',')}`);
      assert.deepEqual(rightOf(lines, width).slice(0, 4), [`1 of ${needs.length} [‹][›]`, '#694', 'AFK ON', '[turn off]'], at);
      for (const [i, end] of ['[‹][›]', '#694', 'AFK ON', '[turn off]'].entries()) assert.ok(lines[i]?.endsWith(end), `${end} ends at the last column (${at})`);
      assert.ok(rightOf(lines, width).slice(4).every((l) => l === ''), `nothing under [turn off] in the column (${at})`);
      assert.ok(lines.slice(1, -1).every((l) => l.startsWith('▌ ') && l[width - COL - 1] === ' ' && !l.slice(2).includes('▌')), `a gap, and no second bar (${at})`);
      assert.match(lines.at(-1) ?? '', /^╌+$/, 'the rule under them');
      const left = lines.slice(1, -1).map((l) => l.slice(0, width - COL));
      assert.equal(left.filter((l) => /^▌ also: ● Plugins updated/.test(l)).length, needs.length - 1, `the also: line, whole (${at})`);
      assert.equal(left.filter((l) => /^▌ \[/.test(l)).length, 1, `the buttons, left of the column (${at})`);
      // the Reason wraps in its box: what the column hides is on the next line
      const reason = left.filter((l) => !/^▌ (\[|also:)/.test(l)).map((l) => l.slice(2).trim()).filter(Boolean).join(' ').replace('Reason: ', '');
      const whole = `${needs[0].text === LONG ? LONG : 'Bump the version now'}. You can start it or dismiss it.`;
      assert.ok(whole.startsWith(reason.replace(/…$/, '')) && reason.length > 40, `no word is lost at a wrap (${at}): ${reason}`);
    }
  }
  const title = ctxFor(withNeeds(true, need(694, 'Bump the version'))).card.lines[2]?.find((s) => s.text === 'AFK ON');
  assert.deepEqual([title?.bold, title?.color], [true, 'purple']);
});

test('an item without a number: the AFK lines move up; paging keeps the height and the column', () => {
  const snap = mixed(true);
  const first = ctxFor(snap);
  assert.ok(MERGED.length > 0, 'the fixture has a merged lane');
  const next = first.card.lines[0]?.at(-1)?.intent;
  assert.ok(next, '[›] steps');
  const [stepped] = update(INITIAL, next, first);
  const second = ctxFor(snap, 100, 40, stepped);
  const a = first.card.lines.map((l) => l.map((s) => s.text).join(''));
  const b = second.card.lines.map((l) => l.map((s) => s.text).join(''));
  assert.match(b[0] ?? '', /2 of \d+ \[‹\]\[›\]$/);
  assert.deepEqual(rightOf(a, 98).slice(1, 4), ['#694', 'AFK ON', '[turn off]']);
  assert.deepEqual(rightOf(b, 98).slice(1, 4), ['AFK ON', '[turn off]', '']);
  assert.ok(b.every((l) => l.length === 98));
  assert.equal(second.card.rows, first.card.rows, 'the same height');
});

test('the column cuts no word that shows with AFK off, and paging changes the height only where it does with AFK off', () => {
  const page = (snap: ViewSnapshot, columns: number, rows: number): {rows: number; reason: string}[] => {
    const out: {rows: number; reason: string}[] = [];
    let state = INITIAL;
    for (;;) {
      const ctx = ctxFor(snap, columns, rows, state);
      const lines = ctx.card.lines.map((l) => l.filter((s) => s.tone === 'text' || s.text === 'Reason: ').map((s) => s.text).join(''));
      out.push({rows: ctx.card.rows, reason: lines.join('').replace(/[\s…]/g, '')});
      const head = ctx.card.lines[0] ?? [];
      const [, at, of] = /(\d+) of (\d+) /.exec(head.map((s) => s.text).join('')) ?? [];
      const next = head.find((s) => s.text === '[›]')?.intent;
      if (!next || at === of) return out;
      [state] = update(state, next, ctx);
    }
  };
  for (const columns of [65, 72, 80, 90, 100, 130]) {
    for (const rows of [22, 28, 40]) {
      const on = page({...FIXTURE, repos: repos(orch('graph', true))}, columns, rows);
      const off = page({...FIXTURE, repos: repos(orch('graph', false))}, columns, rows);
      assert.ok(on.length > 3 && on.length === off.length, 'items with and without a number');
      on.forEach((x, i) => {
        assert.ok(x.reason.startsWith(off[i]?.reason ?? '?'), `item ${i + 1} at ${columns}x${rows}: ${x.reason}`);
        off.forEach((y, j) => { if (y.rows === off[i]?.rows) assert.equal(on[j]?.rows, x.rows, `items ${i + 1} and ${j + 1} at ${columns}x${rows}`); });
      });
    }
  }
});

test('the card takes a row for the AFK lines only when it has too few', () => {
  const one = (afk: boolean) => ctxFor(withNeeds(afk, need(694, 'Bump the version'))).card;
  assert.equal(one(false).rows, 4);
  assert.equal(one(true).rows, 5);
  const two = (afk: boolean) => ctxFor(withNeeds(afk, need(694, 'Bump the version'), need(695, 'Plugins updated'))).card;
  assert.equal(two(true).rows, two(false).rows, 'the also: line gives the row already');
  // wide enough for the Reason on one line
  const lanes = (afk: boolean) => ctxFor({...mixed(afk), needs: []}, 160).card;
  assert.equal(lanes(true).rows, lanes(false).rows, 'no item has a number: three lines fit in the four rows');
  for (const c of [one(true), two(true), lanes(true)]) assert.equal(c.lines.length, c.rows, 'the drawn lines are the rows');
});

test('[turn off] is clicked on its text only, at every width and height', () => {
  for (const columns of [40, 50, 64, 65, 71, 72, 80, 100, 160]) {
    for (const rows of [15, 22, 40]) {
      for (const snap of [ON, mixed(true), EMPTY_ON, withNeeds(true, need(694, 'Bump the version'))]) {
        const {lines, rows: height} = ctxFor(snap, columns, rows).card;
        assert.equal(lines.length, height);
        const hits = lines.flatMap((l, y) => [...l.map((s) => s.text).join('')].flatMap((ch, x) => (cardTargetAt(lines, y, x)?.type === 'afkOff' ? [{ch, x, y}] : [])));
        assert.equal(hits.map((h) => h.ch).join(''), '[turn off]', `${columns}x${rows}`);
        assert.ok(hits.every((h) => h.x < columns - 2), `inside the card at ${columns}x${rows}`);
      }
    }
  }
});

test('option buttons too wide for the space left of the column wrap to another row, whole, and keep their clicks', () => {
  const m = moves(withNeeds(true, need(694, 'Bump the version')), '')[0];
  assert.ok(m, 'the card has a move');
  const buttons = ['[1 keep the old layout]', '[2 take the new layout]', '[3 ask again later]'].map((t): CardButton => ({text: t, act: 'choose', option: t, bold: true}));
  const lines = cardLines({moves: [m], index: 0, buttons, now: FIXTURE.now, filter: '', working: [], side: afkSide(false)}, 63, 6);
  const drawn = lines.map((l) => l.map((s) => s.text).join(''));
  assert.ok(drawn.every((l) => l.length === 63), drawn.join('\n'));
  for (const b of buttons) {
    const y = drawn.findIndex((l) => l.includes(b.text));
    assert.ok(y > 0, `${b.text} is whole`);
    const x = drawn[y]?.indexOf(b.text) ?? 0;
    assert.ok(x + b.text.length <= 63 - COL - 1);
    assert.equal((cardTargetAt(lines, y, x + 1) as {label?: string} | null)?.label, b.text);
  }
  assert.deepEqual(rightOf(drawn, 63).slice(1, 4), ['#694', 'AFK ON', '[turn off]']);
});

test('AFK off: no AFK card, the next move card has its full width', () => {
  const lines = text(OFF);
  assert.ok(lines.every((l) => !l.includes('AFK ON') && !l.includes('[turn off]')));
  assert.match(lines[0] ?? '', /\[‹\]\[›\]$/, 'the pager at the right end of the pane');
  assert.equal(lines[0]?.length, 98);
});

test('no NEXT item: the AFK card still shows in the same place', () => {
  const lines = text(EMPTY_ON);
  assert.equal(lines.length, 2);
  assert.match(lines[0] ?? '', /^✓ nothing needs you/);
  assert.match(lines[0] ?? '', / AFK ON$/);
  assert.match(lines[1] ?? '', /^ +\[turn off\]$/);
  assert.ok(lines.every((l) => l.length === 98));
  assert.equal(ctxFor(EMPTY_ON).card.rows, 2, 'the list starts below it');
});

test('a narrow pane: the AFK card drops under the next move card, on one line, and no text is cut', () => {
  const lines = text(ON, 50);
  const at = lines.findIndex((l) => l.includes('AFK ON'));
  assert.ok(at > 0, 'under the card');
  assert.equal(lines[at]?.trimEnd(), '▌ AFK ON [turn off]');
  assert.match(lines.at(-1) ?? '', /^╌+$/, 'above the rule');
  assert.ok(lines.slice(0, at).every((l) => !l.includes('AFK')), 'nothing of it beside the card');
  assert.equal(ctxFor(ON, 50).card.rows, ctxFor(OFF, 50).card.rows + 1);
});

test('a short pane (the one-line card): the AFK card is one line at its right end', () => {
  const lines = text(ON, 100, 15);
  assert.equal(lines.length, 1);
  assert.match(lines[0] ?? '', / ▌ AFK ON \[turn off\]$/);
  assert.equal(lines[0]?.length, 98);
});

test('[turn off]: a click asks the AFK orchestrator to run afk off; the panel writes nothing itself', () => {
  const ctx = ctxFor(ON);
  const line = ctx.card.lines[3] ?? [];
  const col = line.map((s) => s.text).join('').indexOf('[turn off]');
  const intent = cardTargetAt(ctx.card.lines, 3, col + 1);
  assert.deepEqual(intent, {type: 'afkOff'});
  const [state, effect] = update(INITIAL, {type: 'click', line: ctx.card.top + 3, col: col + 1}, ctx);
  assert.equal(effect?.type, 'afkOff');
  const e = effect as Extract<Effect, {type: 'afkOff'}>;
  assert.deepEqual(e.targets, ['graph']);
  assert.match(e.message, /^AFK off request v1\n/);
  assert.match(e.message, /\/herdr-graph-engineering:afk off/);
  assert.equal(effectTarget(e), 'afk-off');
  // while it runs, a second press sends nothing
  const busy: PanelState = {...state, pending: new Map(state.pending).set('afk-off', 'afkOff')};
  const [, again] = update(busy, {type: 'afkOff'}, ctxFor(ON, 100, 40, busy));
  assert.equal(again, null);
  const done = settle(busy, e, {ok: true, message: 'asked graph to turn AFK off'});
  assert.equal(done.pending.has('afk-off'), false);
  // after it is sent, the card stays until the view says AFK is off: a second press sends nothing, the button stays grey
  assert.equal(done.handed.has(AFK_OFF_TARGET), true);
  const [told, twice] = update(done, {type: 'afkOff'}, ctxFor(ON, 100, 40, done));
  assert.equal(twice, null);
  assert.match(told.message, /turning AFK off is asked already: nothing sent again/);
  const btn = ctxFor(ON, 100, 40, done).card.lines[3]?.find((s) => s.text === '[turn off]');
  assert.equal(btn?.tone, 'off', 'the [turn off] button is grey');
  const at = done.handed.get(AFK_OFF_TARGET) ?? 0;
  assert.equal(openHanded(done.handed, [], at + 1000, false, [], true).has(AFK_OFF_TARGET), true, 'kept while AFK is on');
  assert.equal(openHanded(done.handed, [], at + 1000, false, [], false).has(AFK_OFF_TARGET), false, 'gone once the view says AFK is off');
  assert.equal(openHanded(done.handed, [], at + HANDED_MS, false, [], true).has(AFK_OFF_TARGET), false, 'gone after HANDED_MS');
});

test('u is [turn off]; with AFK off it says so and sends nothing', () => {
  assert.deepEqual(keyToIntent('u', {} as Key, 'list'), {type: 'afkOff'});
  assert.match(new Map(KEY_HELP).get('u') ?? '', /\[turn off\] of the AFK card/);
  const [, on] = update(INITIAL, {type: 'afkOff'}, ctxFor(ON));
  assert.equal(on?.type, 'afkOff');
  const [state, off] = update(INITIAL, {type: 'afkOff'}, ctxFor(OFF));
  assert.equal(off, null);
  assert.match(state.message, /AFK is off/);
});

test('afkOffMessage: the request, its time and what the orchestrator does', () => {
  const m = afkOffMessage('2026-12-19T10:00:00Z');
  assert.deepEqual(m.split('\n').slice(0, 2), ['AFK off request v1', 'at: 2026-12-19T10:00:00Z']);
  assert.match(m, /session\.sh afk off/);
  assert.match(m, /digest/);
});
