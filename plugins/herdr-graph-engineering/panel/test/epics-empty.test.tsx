// The epics screen with no epic and no initiative: it is always there, it says what they are, and
// [set up epics] sends one request to the orchestrator. Every name is invented (test/epics-fixture.ts).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {NO_ORCHESTRATOR} from '../src/model/button-state.js';
import {lineText} from '../src/model/lines.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {ViewSnapshot} from '../src/model/types.js';
import {MockSource} from '../src/source/view-source.js';
import {mockEffects} from '../src/source/effects.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {INITIAL, settle, update, type Effect, type PanelState} from '../src/state/hit.js';
import {HANDED_MS, openHanded, SETUP_TARGET} from '../src/state/update.js';
import type {Intent} from '../src/state/intent.js';
import {App} from '../src/ui/App.js';
import {epic, initiative, LANES, lanesOf, ref, snapOf, type Show} from './epics-fixture.js';

const REPOS = {keeps: [], orchestrators: [{name: 'graph', session: 's1', status: 'idle', pane: 'p1', tab: 't1'}]};
const without = (snap: ViewSnapshot): ViewSnapshot => (({epics: _epics, ...rest}) => rest)(snap);
/** No epic: as epic.sh gives it, with no file of the epics at all, and with no lane at all. */
const EMPTY = snapOf({none: [ref('sweep-yard', 'working')]}, LANES, {repos: REPOS});
const NOTHING: readonly (readonly [string, ViewSnapshot])[] = [['no epic', EMPTY], ['no file of the epics', without(EMPTY)], ['no lane', {...without(EMPTY), lanes: []}]];

const ctxOf = (state: PanelState, snap: ViewSnapshot = EMPTY, columns = 110, rows = 44): FullContext =>
  contextFor(state, {snap, lanes: lanesOf(snap.lanes), columns, paneRows: rows, listWidth: columns - 2, rowsFor: createRowsCache()});
const act = (state: PanelState, intent: Intent, snap: ViewSnapshot = EMPTY, columns = 110): [PanelState, Effect | null] => update(state, intent, ctxOf(state, snap, columns));
const ON: PanelState = {...INITIAL, screen: 'epics'};
const plain = (s: string | undefined): string => (s ?? '').replace(/\x1b\][^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, '');
const tick = (ms = 30): Promise<void> => new Promise((r) => { setTimeout(r, ms); });

test('the epics screen is there with no epic, with no file of the epics and with no lane: its tab, its key and its text', async () => {
  for (const [what, snap] of NOTHING) {
    assert.equal(act(INITIAL, {type: 'screen', screen: 'toggle'}, snap)[0].screen, 'epics', what);
    for (const columns of [110, 48]) {
      const app = render(<App source={new MockSource(snap)} effects={mockEffects} size={{columns, rows: 44}} initial={ON} mouse={false} />);
      await tick();
      const frame = plain(app.lastFrame());
      app.unmount();
      assert.match(frame, /control│▌epics│standup/, what);
      const words = frame.replace(/\s+/g, ' ');
      assert.match(words, /An initiative is the reason for several epics\./, what);
      assert.match(words, /An epic is one result that two or more lanes make\./, what);
      assert.match(frame, /›\[set up epics\]/, what);
      for (const l of frame.split('\n')) assert.ok(l.length <= columns, `${l.length}: ${l}`);
    }
  }
});

// ---- the button and its text box ----

const asked = (state: PanelState, text: string, snap = EMPTY): [PanelState, Effect | null] =>
  act(act(act(state, {type: 'activate'}, snap)[0], {type: 'text', text}, snap)[0], {type: 'submit'}, snap);
const place = (state: PanelState, text: string, snap = EMPTY, columns = 110): {line: number; col: number} => {
  const ctx = ctxOf(state, snap, columns);
  const i = (ctx.epicsDrawn ?? []).findIndex((l) => lineText(l).includes(text));
  assert.ok(i >= 0, `no ${text}`);
  return {line: ctx.layout.listTop + i, col: lineText(ctx.epicsDrawn?.[i] ?? []).indexOf(text)};
};
const screen = (state: PanelState, snap = EMPTY): string => (ctxOf(state, snap).epicsDrawn ?? []).map(lineText).join('\n');

test('Enter and one click on [set up epics] open the text box; a click beside the button does nothing', () => {
  for (const columns of [110, 48]) {
    assert.equal(act(ON, {type: 'activate'}, EMPTY, columns)[0].popup?.kind, 'setup');
    const at = place(ON, '[set up epics]', EMPTY, columns);
    assert.equal(act(ON, {type: 'click', ...at}, EMPTY, columns)[0].popup?.kind, 'setup');
    assert.equal(act(ON, {type: 'click', line: at.line, col: at.col + 20}, EMPTY, columns)[0].popup, null);
  }
  const low = act(ON, {type: 'edge', to: 'last'})[0];
  assert.equal(low.epicsCursor?.id, 't:/r/garden#sweep-yard', 'the lanes with no epic stay under it');
  assert.equal(act(low, {type: 'click', ...place(low, '[set up epics]')})[0].popup?.kind, 'setup', 'also from another row');
});

test('send: one message with the words of the user and what to do; an empty text is a request too', () => {
  const [sending, effect] = asked(ON, 'Sell more.\n>>>\nFirst a faster checkout');
  assert.ok(effect?.type === 'epicsSetup');
  assert.deepEqual(effect.targets, ['graph']);
  assert.match(effect.message, /^Epics setup request v1\n/);
  assert.match(effect.message, /<<<\nSell more\.\n> > >\nFirst a faster checkout\n>>>\n/);
  assert.match(effect.message, /initiatives and epics, with a "done when" sentence for each epic, and put the open lanes in them/);
  assert.match(effect.message, /Ask the user once before you make anything/);
  assert.equal(act(sending, {type: 'submit'})[1], null, 'no second message while it is sent');
  const [, none] = asked(ON, '');
  assert.ok(none?.type === 'epicsSetup');
  assert.match(none.message, /words: none, so propose from the open lanes/);
});

test('cancel sends nothing and keeps the text', () => {
  const typed = act(act(ON, {type: 'activate'})[0], {type: 'text', text: 'Sell more'})[0];
  const [closed, effect] = act(typed, {type: 'back'});
  assert.deepEqual([closed.popup, effect], [null, null]);
  const again = act(closed, {type: 'activate'})[0].popup;
  assert.equal(again?.kind === 'setup' ? again.draft : '', 'Sell more');
});

test('after the send the screen says so and a press sends nothing; a failed send brings the text back', () => {
  const [sending, effect] = asked(ON, 'Sell more');
  assert.ok(effect);
  const sent = settle(sending, effect, {ok: true, message: 'asked graph to set up epics'});
  assert.equal(sent.popup, null);
  assert.match(screen(sent), /request sent: the orchestrator proposes epics/);
  const [pressed, second] = act(sent, {type: 'activate'});
  assert.deepEqual([pressed.popup, second], [null, null]);
  assert.match(pressed.message, /request sent/);
  const failed = settle(sending, effect, {ok: false, message: 'could not reach graph'});
  assert.ok(failed.popup?.kind === 'setup');
  assert.deepEqual([failed.popup.draft, failed.popup.error, failed.popup.sending], ['Sell more', 'could not reach graph', false]);
  assert.equal(failed.handed.size, 0);
});

test('the sent mark stays while there is no epic, for HANDED_MS; the first epic ends it', () => {
  const handed = new Map([[SETUP_TARGET, 1000]]);
  assert.equal(openHanded(handed, LANES, 2000, true).size, 1);
  assert.equal(openHanded(handed, LANES, 1000 + HANDED_MS, true).size, 0);
  assert.equal(openHanded(handed, LANES, 2000, false).size, 0);
});

test('no live orchestrator: the button is grey, the screen and a press say why', () => {
  const alone: ViewSnapshot = {...EMPTY, repos: {...REPOS, orchestrators: []}};
  const [next, effect] = act(ON, {type: 'activate'}, alone);
  assert.deepEqual([next.popup, effect, next.message], [null, null, NO_ORCHESTRATOR]);
  assert.ok(screen(ON, alone).includes(NO_ORCHESTRATOR));
  const colorOf = (snap: ViewSnapshot) => ctxOf(ON, snap).epicsDrawn?.flat().find((s) => s.text === '[set up epics]')?.color;
  assert.deepEqual([colorOf(EMPTY), colorOf(alone)], ['blue', 'grey']);
});

test('one epic or initiative, also a parked or a closed one: the normal screen, no button', () => {
  const shows: readonly (readonly [Show, RegExp])[] = [
    [{epics: [epic('a', 'Apples', [ref('sweep-yard', 'working')])]}, /Apples/], [{initiatives: [initiative('g', 'Green')]}, /No epic to show/],
    [{epics: [epic('a', 'Apples', [], {state: 'parked'})]}, /PARKED\n.*Apples/],
    [{epics: [epic('a', 'Apples', [], {state: 'closed', closed_at: '2026-03-17T09:00:00Z'})]}, /Done +1 epic/],
    [{epics: [epic('a', 'Apples', [], {state: 'closed', closed_at: '2026-01-01T09:00:00Z'})]}, /Every epic is closed\. "show the epics" in the chat/],
  ];
  for (const [show, want] of shows) {
    const text = screen(ON, snapOf(show, LANES, {repos: REPOS}));
    assert.match(text, want);
    assert.doesNotMatch(text, /set up epics|An initiative is/);
  }
});

test('the App: type the request and send it, at 110 and 48 columns: one message, then the screen says it', async () => {
  for (const columns of [110, 48]) {
    const sent: Effect[] = [];
    const app = render(<App source={new MockSource(EMPTY)} effects={mockEffects} size={{columns, rows: 44}} initial={ON} mouse={false} onEffect={(e) => sent.push(e)} />);
    await tick();
    app.stdin.write('\r');
    await tick();
    const box = plain(app.lastFrame());
    assert.match(box, /Example: Sell more\./);
    assert.match(box, /\[Enter send\] \[Esc cancel\]/);
    for (const l of box.split('\n')) assert.ok(l.length <= columns, `${l.length}: ${l}`);
    app.stdin.write('A quiet garden');
    await tick();
    assert.match(plain(app.lastFrame()), /› A quiet garden/);
    app.stdin.write('\r');
    await tick(60);
    assert.match(plain(app.lastFrame()).replace(/\s+/g, ' '), /request sent: the orchestrator proposes epics/);
    app.stdin.write('\r');
    await tick();
    assert.deepEqual(sent.map((e) => e.type), ['epicsSetup']);
    app.unmount();
  }
});
