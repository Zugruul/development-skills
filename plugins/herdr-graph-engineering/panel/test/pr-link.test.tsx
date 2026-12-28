// A PR reference on a lane row: the number bold + underlined in the link colour,
// an OSC 8 hyperlink to the PR, the state word in its tone colour; the hover
// style (theme.linkHover, near white) follows mouse motion reports.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import chalk from 'chalk';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import {MOUSE_OFF, MOUSE_ON, mouseIntents} from '../src/input/mouse.js';
import {INITIAL, NO_EXTENT, update, type Context} from '../src/state/hit.js';
import {osc8, PrLink} from '../src/ui/PrLink.js';
import {theme} from '../src/ui/theme.js';

chalk.level = 3; // truecolor escapes in the fake terminal, as a real one gets them

const URL = 'https://github.com/example/app/pull/696';
const rgb = (hex: string | undefined): string => {
  const n = parseInt((hex ?? '').slice(1), 16);
  return `38;2;${(n >> 16) & 255};${(n >> 8) & 255};${n & 255}`;
};

test('osc8 wraps the text in an OSC 8 hyperlink to the URL', () => {
  assert.equal(osc8(URL, '#696'), `\x1b]8;;${URL}\x07#696\x1b]8;;\x07`);
  assert.equal(osc8('', '#696'), '#696', 'no URL: plain text');
});

test('the PR number is bold, underlined, in the blue of a draft, inside an OSC 8 link; the state words have the same colour', () => {
  const app = render(<PrLink label="#696 draft · checks fail" tone="draft" url={URL} hovered={false} />);
  const frame = app.lastFrame() ?? '';
  // Ink may put SGR codes inside the link; the link opens before #696 and closes after it
  const sgr = '(?:\\x1b\\[[0-9;]*m)*';
  const url = URL.replace(/[.\/]/g, (ch) => `\\${ch}`);
  assert.match(frame, new RegExp(`\\x1b\\]8;;${url}\\x07${sgr}#696${sgr}\\x1b\\]8;;\\x07`), `OSC 8 link around #696: ${JSON.stringify(frame)}`);
  const before = frame.slice(0, frame.indexOf('#696'));
  assert.match(before, /\x1b\[1m/, 'bold');
  assert.match(before, /\x1b\[4m/, 'underline');
  if (theme.link) assert.ok(before.includes(rgb(theme.link)), 'link colour');
  if (theme.blue) assert.ok(frame.slice(frame.indexOf('#696')).includes(rgb(theme.grey)) === false, 'the words of a draft have the blue of its number');
  assert.match(frame.replace(/\x1b\]8;;[^\x07]*\x07/g, '').replace(/\x1b\[[0-9;]*m/g, ''), /^● #696 draft · checks fail/);
  app.unmount();
});

test('hovered: the number turns near white (theme.linkHover), not inverse', () => {
  const app = render(<PrLink label="#696 open" tone="unknown" url={URL} hovered />);
  const frame = app.lastFrame() ?? '';
  if (theme.linkHover) assert.ok(frame.includes(rgb(theme.linkHover)), 'hover colour');
  assert.doesNotMatch(frame, /\x1b\[7m/, 'no inverse');
  assert.match(frame, /\x1b\[1m/);
  assert.match(frame, /\x1b\[4m/);
  app.unmount();
});

test('mouse: motion tracking is on; a motion report is a hover intent, the last one in a chunk', () => {
  assert.ok(MOUSE_ON.includes('\x1b[?1003h') && MOUSE_OFF.includes('\x1b[?1003l'));
  assert.deepEqual(mouseIntents('\x1b[<35;5;3M\x1b[<35;9;4M', 1), [{type: 'hover', line: 3, col: 7}]);
  assert.deepEqual(mouseIntents('\x1b[<0;5;3M', 1), [{type: 'click', line: 2, col: 3}], 'a click stays a click');
});

test('update: hover on a PR row sets hoverId; elsewhere clears it; the same row keeps the same state', () => {
  const width = 60;
  const rows = buildRows(FIXTURE, {width, flipped: new Set(), allClosed: false, filter: ''});
  const ctx: Context = {rows, lanes: new Map(FIXTURE.lanes.map((l) => [laneKey(l), l])), listHeight: rows.length,
    detail: NO_EXTENT, popup: NO_EXTENT, layout: {listTop: 0, listRows: rows.length, listWidth: width, detail: null}};
  const line = rows.findIndex((r) => r.kind === 'pr');
  assert.ok(line >= 0, 'the fixture has a PR row');
  const [on] = update(INITIAL, {type: 'hover', line, col: 6}, ctx);
  assert.equal(on.hoverId, rows[line]?.id);
  assert.equal(update(on, {type: 'hover', line, col: 8}, ctx)[0], on, 'no new state on the same row');
  const other = rows.findIndex((r) => r.kind !== 'pr');
  assert.equal(update(on, {type: 'hover', line: other, col: 6}, ctx)[0].hoverId, null);
  assert.equal(update(on, {type: 'hover', line, col: width + 5}, ctx)[0].hoverId, null, 'outside the list');
});
