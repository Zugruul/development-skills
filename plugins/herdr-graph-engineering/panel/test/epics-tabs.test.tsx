// The third top tab: its line at each width, the ` key and the clicks, what is saved across a
// restart (the screen and the folds, kept by the save of each other key), and the order of the
// NEEDS YOU items on the card. Every name is invented (test/epics-fixture.ts).
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {laneKey} from '../src/model/derive.js';
import {lineText} from '../src/model/lines.js';
import {cardLines} from '../src/model/next-move-cells.js';
import {moves} from '../src/model/next-move.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {segAt, topTabLine} from '../src/model/standup-summary-cells.js';
import type {Lane, OrchestratorNeed, ViewSnapshot} from '../src/model/types.js';
import {TODAY} from '../src/model/look.js';
import {realEffects} from '../src/source/effects.js';
import {readEpicsFolds, readScreen, readStandupFolds, writeDismissedAlert, writeEpicsFolds, writeGraphView, writeLook, writeMapLayout, writeNeedsOpen, writeScreen, writeStandupFolds} from '../src/source/ui-state.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL, update, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {closedRefs, epic, GARDEN, lane, LANES, lanesOf, NOW, question, ref, SNAP, snapOf} from './epics-fixture.js';

const root = mkdtempSync(join(tmpdir(), 'panel-epics-tabs-'));
after(() => rmSync(root, {recursive: true, force: true}));
const NO_EPICS: ViewSnapshot = (({epics: _epics, ...rest}) => rest)(SNAP);
const ctxOf = (state: PanelState, snap: ViewSnapshot = SNAP, columns = 110) =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: 44, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap: ViewSnapshot = SNAP, columns = 110) => update(state, intent, ctxOf(state, snap, columns));
const on = (screen: PanelState['screen']): PanelState => ({...INITIAL, screen});

// ---- the tab line ----

test('the tab line: three names from 22 columns; under it the active name and the first letters; no epics: as before', () => {
  assert.equal(lineText(topTabLine('epics', undefined, 60, true)), 'control│▌epics│standup  ` switches');
  assert.equal(lineText(topTabLine('epics', undefined, 22, true)), 'control│▌epics│standup');
  assert.equal(lineText(topTabLine('epics', undefined, 21, true)), 'c│▌epics│s');
  assert.equal(lineText(topTabLine('control', undefined, 21, true)), '▌control│e│s');
  assert.equal(lineText(topTabLine('standup', undefined, 12, true)), 'c│e│▌standup');
  for (const w of [12, 18, 60]) assert.equal(lineText(topTabLine('control', undefined, w)), lineText(topTabLine('control', undefined, w, false)));
  assert.equal(lineText(topTabLine('standup', undefined, 18)), 'control│▌standup');
});

test('the ` key: control, epics, standup, control; with no epics only two screens', () => {
  let state = INITIAL;
  const seen = [];
  for (let i = 0; i < 3; i += 1) {
    const [next, effect] = act(state, {type: 'screen', screen: 'toggle'});
    assert.deepEqual(effect, {type: 'saveScreen', screen: next.screen});
    seen.push(next.screen);
    state = next;
  }
  assert.deepEqual(seen, ['epics', 'standup', 'control']);
  assert.equal(act(INITIAL, {type: 'screen', screen: 'toggle'}, NO_EPICS)[0].screen, 'standup');
  assert.equal(act(on('standup'), {type: 'screen', screen: 'toggle'}, NO_EPICS)[0].screen, 'control');
});

test('a click on each tab shows that screen, also in the short form', () => {
  for (const columns of [110, 23]) {
    for (const from of ['control', 'epics', 'standup'] as const) {
      const line = topTabLine(from, undefined, columns - 2, true);
      for (const to of ['control', 'epics', 'standup'] as const) {
        const col = Array.from({length: lineText(line).length}, (_, c) => c).find((c) => segAt(line, c)?.screen === to);
        assert.notEqual(col, undefined, `${to} at ${columns}`);
        const [next] = act(on(from), {type: 'click', line: 0, col: col as number}, SNAP, columns);
        assert.equal(next.screen, to);
      }
    }
  }
});

test('the last epic goes away: the control screen is drawn and acts, and epics stays the saved screen', () => {
  const state = on('epics');
  assert.equal(ctxOf(state, NO_EPICS).epicsTab, false);
  const [next, effect] = act(state, {type: 'move', delta: 1}, NO_EPICS);
  assert.equal(next.screen, 'control');
  assert.notEqual(next.cursorId, null, 'the cursor of control moved');
  assert.equal(effect, null, 'nothing is saved');
});

// ---- what is saved ----

test('the saved screen and the saved folds: the save of each other key keeps both', () => {
  const path = join(root, 'a', 'panel-ui.json');
  const folds = ['-e:beds', '+done'];
  const others: Record<string, () => void> = {
    view: () => writeGraphView(path, 'time'), layout: () => writeMapLayout(path, 'tall'), needs: () => writeNeedsOpen(path, true), look: () => writeLook(path, TODAY),
    alert: () => writeDismissedAlert(path, {key: 'gh-facts', of: 'x'}), standup: () => writeStandupFolds(path, ['d']),
  };
  writeScreen(path, 'epics');
  writeEpicsFolds(path, folds);
  assert.equal(readScreen(path), 'epics');
  for (const [name, save] of Object.entries(others)) {
    save();
    assert.equal(readScreen(path), 'epics', name);
    assert.deepEqual([...readEpicsFolds(path)], folds, name);
  }
  writeEpicsFolds(path, []);
  assert.deepEqual([...readStandupFolds(path)], ['d'], 'and the save of the folds keeps the other keys');
  assert.equal(JSON.parse(readFileSync(path, 'utf8')).screen, 'epics');
});

test('at most 100 folds are kept, the newest; a broken value is none', () => {
  const path = join(root, 'b', 'panel-ui.json');
  writeEpicsFolds(path, Array.from({length: 130}, (_, i) => `-e:${i}`));
  const kept = [...readEpicsFolds(path)];
  assert.equal(kept.length, 100);
  assert.equal(kept.at(-1), '-e:129');
  assert.equal(readEpicsFolds(join(root, 'none.json')).size, 0);
});

test('the save effects: the epics screen says nothing, a fold is written', async () => {
  const env = {XDG_STATE_HOME: join(root, 'state')};
  const fx = realEffects({scriptsDir: '/none', sessionDir: '/none', env});
  assert.deepEqual(await fx.run({type: 'saveScreen', screen: 'epics'}), {ok: true, message: ''});
  assert.deepEqual(await fx.run({type: 'saveEpicsFold', folds: ['-e:beds']}), {ok: true, message: ''});
  const path = join(root, 'state', 'herdr-graph', 'panel-ui.json');
  assert.equal(readScreen(path), 'epics');
  assert.deepEqual([...readEpicsFolds(path)], ['-e:beds']);
});

// ---- the order on the card ----

const ask = (name: string, id: number, extra: Partial<Lane> = {}): Lane => lane(name, 'needs', {questions: [question(id)], ...extra});
const NEED: OrchestratorNeed = {session: 'head', id: 1, title: 'Buy seeds', text: 'Buy seeds', prompts: []};
const ALERT: OrchestratorNeed = {session: '(panel)', id: 2, title: 'Old facts', text: 'Old facts', prompts: [], alert: {key: 'k', of: 'o'}};
const ASKS = [ask('x-one', 1), ask('y-one', 2), ask('loose', 3), ask('x-two', 4), ask('y-urgent', 5, {priority: 'emergency'}), lane('z-ready', 'landable', {prs: []})];
const ORDER = {epics: [epic('x', 'Xylem', [ref('x-one', 'needs'), ref('x-two', 'needs')]), epic('y', 'Yarrow', [ref('y-one', 'needs'), ref('y-urgent', 'needs'), ...closedRefs(1, 'y')])], none: [ref('loose', 'needs')]};
const order = (snap: ViewSnapshot): (string | undefined)[] => moves(snap, '').filter((m) => m.tier === 1).map((m) => m.lane?.lane ?? m.need?.title);

test('the card: the orchestrator, the emergency, then epic by epic, no epic, the panel alerts', () => {
  assert.deepEqual(order(snapOf(ORDER, ASKS, {needs: [ALERT, NEED]})), ['Buy seeds', 'y-urgent', 'x-one', 'x-two', 'y-one', 'loose', 'Old facts']);
});

test('the card with no epics: the order of before, also for an emergency', () => {
  const before = ['Buy seeds', 'x-one', 'y-one', 'loose', 'x-two', 'y-urgent', 'Old facts'];
  assert.deepEqual(order({...NO_EPICS, lanes: ASKS, needs: [ALERT, NEED]}), before);
  assert.deepEqual(order(snapOf({none: [ref('loose', 'needs')]}, ASKS, {needs: [ALERT, NEED]})), before);
});

test('the failed, landable and done items keep their place after the items that need you', () => {
  const tiers = moves(snapOf(ORDER, ASKS, {needs: [ALERT, NEED]}), '').map((m) => m.tier);
  assert.deepEqual(tiers, [...tiers].sort());
});

test('the card names the epic after the task; a narrow card cuts the epic, never the kind', () => {
  const head = (width: number, snap: ViewSnapshot): string => {
    const ms = moves(snap, '');
    return lineText(cardLines({moves: ms, index: 0, buttons: [], now: NOW, filter: '', working: []}, width, 4)[0] as never);
  };
  assert.match(head(108, SNAP), /NEEDS YOU {2}paint-fence · New fence · question · 1h/);
  assert.match(head(108, NO_EPICS), /NEEDS YOU {2}paint-fence · question · 1h/);
  const long = snapOf({epics: [epic('a', 'An epic with a very long name of many words', [ref('paint-fence', 'needs')])]});
  assert.match(head(76, long), /paint-fence · An epi.*… · question · 1h/);
  assert.match(head(40, long), /paint-fence/);
});

test('a closed task with the name of an open one gives it no epic on the card, and no place', () => {
  const twins = [ask('x-one', 1), ask('pick', 2), lane('pick', 'closed', {closed: '2026-03-01T00:00:00Z'})];
  const was = epic('b', 'Berries', [ref('pick', 'closed'), ref('x-one', 'needs')]);
  const named = (snap: ViewSnapshot): string[] => moves(snap, '').map((m) => `${m.name}/${m.epic ?? ''}`);
  assert.deepEqual(named(snapOf({epics: [epic('a', 'Apples', [ref('pick', 'needs')]), was]}, twins)), ['pick/Apples', 'x-one/Berries']);
  assert.deepEqual(named(snapOf({epics: [epic('c', 'Cherries', [ref('pick', 'closed')]), was], none: [ref('pick', 'needs')]}, twins)), ['x-one/Berries', 'pick/']);
});

test('the list of control is the same with and without epics: its rows and their order', () => {
  for (const needsOpen of [false, true]) {
    for (const lanes of [LANES, ASKS]) {
      const state: PanelState = {...INITIAL, needsOpen};
      const s = lanes === ASKS ? ORDER : GARDEN;
      const plain = {...NO_EPICS, lanes, needs: [ALERT, NEED]};
      assert.deepEqual(ctxOf(state, snapOf(s, lanes, {needs: [ALERT, NEED]})).rows, ctxOf(state, plain).rows);
    }
  }
  assert.equal(laneKey(ASKS[0] as Lane), '/r/garden#x-one');
});
