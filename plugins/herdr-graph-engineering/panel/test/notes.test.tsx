// The user's notes (the note skill, session.sh idea): the NOTES group is the last group, after CLOSED;
// each note is one line, collapsed by default; the selected note shows [delete]; a click on it turns
// it into a red [confirm deletion?], a click on that deletes the note, and any other action cancels.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows, isSelectable, NOTE_CONFIRM, NOTE_DELETE, noteButton, type Row} from '../src/model/rows.js';
import type {Lane, UserNote, ViewSnapshot} from '../src/model/types.js';
import {sessionNotes} from '../src/source/live-source.js';
import {effectTarget, INITIAL, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
import {mockEffects} from '../src/source/effects.js';
import {RowView} from '../src/ui/RowView.js';
import {theme} from '../src/ui/theme.js';

chalk.level = 3; // truecolor escapes in the fake terminal, as a real one gets them

const WIDTH = 70;
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const NOTES: readonly UserNote[] = [
  {session: 'graph', name: 'faster ci', at: '2026-12-06T10:00:00Z', entries: [{text: 'cache the bundle', at: '2026-12-06T10:00:00Z'}, {text: 'and node_modules', at: '2026-12-06T11:30:00Z'}]},
  {session: 'graph', name: 'dark theme', at: '2026-12-06T12:00:00Z', entries: [{text: 'try a dim palette', at: '2026-12-06T12:00:00Z'}]},
];
const SNAP: ViewSnapshot = {...FIXTURE, notes: NOTES};

function ctxFor(state: PanelState, snap: ViewSnapshot = SNAP): Context {
  const rows = buildRows(snap, {flipped: state.flipped, allClosed: state.allClosed, filter: state.filter, width: WIDTH});
  return {rows, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), listHeight: 200, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: {listTop: 0, listRows: 200, listWidth: WIDTH, detail: null}};
}
type NoteRow = Extract<Row, {kind: 'note'}>;
const noteLine = (rows: readonly Row[], name: string): number => rows.findIndex((r) => r.kind === 'note' && r.name === name);
const act = (s: PanelState, intent: Parameters<typeof update>[1]): [PanelState, Effect | null] => update(s, intent, ctxFor(s));
const click = (s: PanelState, line: number, col: number): [PanelState, Effect | null] => act(s, {type: 'click', line, col});
/** The state with the note `name` selected (one click on its line, left of any button). */
const selected = (name: string): PanelState => click(INITIAL, noteLine(ctxFor(INITIAL).rows, name), 3)[0];

test('sessionNotes reads the ideas of a session file, with their entries', () => {
  const notes = sessionNotes('graph', JSON.stringify({ideas: [{name: 'a', at: 't', entries: [{text: 'x', at: 't1'}]}, {name: ''}, {nope: 1}, {name: 'b', entries: 'bad'}]}));
  assert.deepEqual(notes, [{session: 'graph', name: 'a', at: 't', entries: [{text: 'x', at: 't1'}]}, {session: 'graph', name: 'b', entries: []}]);
  assert.deepEqual(sessionNotes('graph', JSON.stringify({needs: []})), [], 'a session without ideas has no notes');
});

test('NOTES is the last group, after CLOSED, and each note starts collapsed', () => {
  const rows = ctxFor(INITIAL).rows;
  const heads = rows.filter((r) => r.kind === 'header' || r.kind === 'noteshead').map((r) => (r.kind === 'header' ? r.title : r.kind === 'noteshead' ? 'NOTES' : ''));
  assert.equal(heads.at(-1), 'NOTES', 'NOTES is the last group');
  assert.equal(heads.at(-2), 'CLOSED', 'right after CLOSED');
  const head = rows.find((r) => r.kind === 'noteshead');
  assert.ok(head?.kind === 'noteshead' && head.count === 2, 'the header counts the notes');
  const notes = rows.filter((r): r is NoteRow => r.kind === 'note');
  assert.deepEqual(notes.map((n) => [n.name, n.folded, n.count]), [['faster ci', true, 2], ['dark theme', true, 1]]);
  assert.equal(rows.filter((r) => r.kind === 'notetext').length, 0, 'collapsed: no entry text shows');
  assert.ok(notes.every(isSelectable), 'a note is a place the cursor stops on');
  assert.equal(ctxFor(INITIAL, FIXTURE).rows.some((r) => r.kind === 'noteshead'), false, 'no note: no NOTES group');
});

test('Enter on a note unfolds it and shows its entries; Enter again folds it', () => {
  const s = selected('faster ci');
  const [open] = act(s, {type: 'activate'});
  const rows = ctxFor(open).rows;
  const texts = rows.filter((r) => r.kind === 'notetext').map((r) => (r.kind === 'notetext' ? r.text : ''));
  assert.equal(texts.length, 2, 'one line per entry');
  assert.match(texts[0] ?? '', /cache the bundle/);
  assert.match(texts[1] ?? '', /and node_modules/);
  const [closed] = act(open, {type: 'activate'});
  assert.equal(ctxFor(closed).rows.some((r) => r.kind === 'notetext'), false);
});

test('→ unfolds a note, ← folds it, Space toggles it', () => {
  const s = selected('dark theme');
  const [open] = act(s, {type: 'fold', open: true});
  assert.equal(ctxFor(open).rows.filter((r) => r.kind === 'notetext').length, 1);
  assert.equal(act(open, {type: 'fold', open: true})[0], open, '→ on an open note changes nothing');
  const [closed] = act(open, {type: 'fold', open: false});
  assert.equal(ctxFor(closed).rows.some((r) => r.kind === 'notetext'), false);
  const [toggled] = act(closed, {type: 'fold', open: null});
  assert.equal(ctxFor(toggled).rows.filter((r) => r.kind === 'notetext').length, 1);
});

test('[delete] shows only on the selected note', () => {
  const rows = ctxFor(INITIAL).rows;
  const row = rows[noteLine(rows, 'faster ci')] as Row;
  const plain = strip(render(<RowView row={row} selected={false} width={WIDTH} />).lastFrame());
  assert.ok(!plain.includes(NOTE_DELETE), 'an unselected note has no [delete]');
  assert.match(plain, /faster ci \(2\)/);
  const sel = strip(render(<RowView row={row} selected width={WIDTH} />).lastFrame());
  assert.ok(sel.includes(NOTE_DELETE), 'the selected note shows [delete]');
  assert.equal(sel.indexOf(NOTE_DELETE), noteButton(false, WIDTH).from, 'drawn where a click is tested');
  // a click where [delete] would be, on a note that is not selected, only selects it
  const line = noteLine(rows, 'dark theme');
  const [s, e] = click(INITIAL, line, noteButton(false, WIDTH).from);
  assert.equal(e, null);
  assert.equal(s.noteArmed, null, 'no confirm on a note that was not selected');
  assert.equal(ctxFor(s).rows[line]?.id, s.cursorId, 'the click selects the note');
});

test('a click on [delete] asks [confirm deletion?] in red; a click on that deletes the note', () => {
  const s = selected('faster ci');
  const line = noteLine(ctxFor(s).rows, 'faster ci');
  const [armed, e1] = click(s, line, noteButton(false, WIDTH).from + 1);
  assert.equal(e1, null, 'the first click deletes nothing');
  assert.ok(armed.noteArmed, 'the note asks to confirm');
  const row = ctxFor(armed).rows[line] as Row;
  const frame = render(<RowView row={row} selected width={WIDTH} noteArmed />).lastFrame() ?? '';
  assert.ok(strip(frame).includes(NOTE_CONFIRM), 'the button reads [confirm deletion?]');
  assert.ok(!strip(frame).includes(NOTE_DELETE));
  const red = parseInt((theme.red ?? '').slice(1), 16);
  if (theme.red) assert.ok(frame.includes(`48;2;${red >> 16};${(red >> 8) & 255};${red & 255}`), 'drawn in red (the red of the theme behind it)');
  const b = noteButton(true, WIDTH);
  assert.equal(strip(frame).indexOf(NOTE_CONFIRM), b.from, 'drawn where a click is tested');
  const [done, e2] = click(armed, line, b.from);
  assert.deepEqual(e2, {type: 'deleteNote', session: 'graph', name: 'faster ci'});
  assert.equal(done.noteArmed, null);
  assert.equal(effectTarget(e2 as Effect), 'note:graph:faster ci');
});

test('any other action cancels the confirm', () => {
  const s = selected('faster ci');
  const line = noteLine(ctxFor(s).rows, 'faster ci');
  const [armed] = click(s, line, noteButton(false, WIDTH).from);
  assert.ok(armed.noteArmed);
  const [moved, e1] = act(armed, {type: 'move', delta: 1});
  assert.equal(moved.noteArmed, null, 'a key cancels');
  assert.equal(e1, null);
  assert.notEqual(moved.cursorId, armed.cursorId, 'and then acts');
  const [esc] = act(armed, {type: 'back'});
  assert.equal(esc.noteArmed, null, 'Esc cancels');
  const [elsewhere, e2] = click(armed, line, 3);
  assert.equal(elsewhere.noteArmed, null, 'a click elsewhere on the row cancels');
  assert.equal(e2, null);
  const [other] = click(armed, noteLine(ctxFor(armed).rows, 'dark theme'), 3);
  assert.equal(other.noteArmed, null, 'a click on another row cancels');
  const [hover] = act(armed, {type: 'hover', line: 0, col: 0});
  assert.ok(hover.noteArmed, 'the mouse moving keeps it');
});

test('x on a selected note asks to confirm too; x again deletes it', () => {
  const s = selected('dark theme');
  const [armed, e1] = act(s, {type: 'close'});
  assert.equal(e1, null);
  assert.ok(armed.noteArmed);
  const [, e2] = act(armed, {type: 'close'});
  assert.deepEqual(e2, {type: 'deleteNote', session: 'graph', name: 'dark theme'});
});

test('the mock effect says the command the real panel runs', async () => {
  const out = await mockEffects.run({type: 'deleteNote', session: 'graph', name: 'faster ci'});
  assert.equal(out.message, 'mock: session.sh idea del --session graph --name "faster ci"');
});
