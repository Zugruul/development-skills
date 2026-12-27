// The screen of a guided set-up (src/setup/screen.ts): the lines for a size, with a stand-in for the rest.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {screen, textOf} from '../src/setup/screen.js';
import {Setup, type Answer, type Ports, type Saved} from '../src/setup/setup.js';
import {width} from '../src/setup/text.js';
import type {Definition} from '../src/setup/definition.js';
import {ID, SECRET, definition, step} from './setup-fixture.js';

const make = (def: Definition = definition(), answers: (Answer | Promise<Answer>)[] = [], saved?: Saved, more: Partial<Ports> = {}): Setup =>
  new Setup(def, {save: () => '', hand: () => null, check: () => answers.shift() ?? {ok: true, say: 'Good.'}, open: async () => 'no browser here', copy: async () => false, envFault: () => '', envAdd: () => ({ok: true, say: ''}), end: () => {}, valuesFile: '/state/values.json', ...more}, saved);
const draw = (s: Setup, cols = 100, rows = 40): string[] => screen(s, cols, rows).map(textOf);
const paste = (s: Setup, text: string): void => s.feed({type: 'paste', text, more: false});
const enter = (s: Setup): void => s.feed({type: 'key', key: 'enter'});
const has = (lines: string[], ...want: string[]): void => { for (const w of want) assert.ok(lines.some((l) => l.includes(w)), `${w}\n${lines.join('\n')}`); };
const none = (lines: string[], ...no: string[]): void => { for (const w of no) assert.ok(!lines.join('\n').includes(w), `${w}\n${lines.join('\n')}`); };
const fits = (s: Setup, cols: number, rows: number): string[] => {
  const lines = draw(s, cols, rows);
  assert.ok(lines.length <= rows, `${lines.length} lines in ${rows}\n${lines.join('\n')}`);
  for (const l of lines) assert.ok(width(l) <= cols, `${width(l)} cells in ${cols}: ${l}`);
  return lines;
};
const KEYS = ['↑ ↓', 'Enter', '← →', 'paste', 'Ctrl+U', 'Ctrl+C'];

test('wide: the index is beside the step; each state is a sign and a word', () => {
  const s = make(undefined, [{ok: false, say: 'Not accepted.'}]);
  paste(s, ID); enter(s); enter(s);
  paste(s, SECRET); enter(s);
  const lines = fits(s, 100, 40);
  has(lines, 'Example Chat set-up', '1 of 4 steps are done', '✓ 1 Application', '! 2 Sign-in', '3 Room', '4 Real message', 'Finish', 'Step 2 of 4: Sign-in', '! Not accepted.', ...KEYS);
  assert.match(lines.find((l) => l.includes('1 Application')) ?? '', /✓ 1 Application +done/);
  assert.match(lines.find((l) => l.includes('2 Sign-in')) ?? '', /▶ ! 2 Sign-in +correct it/);
  assert.match(lines.find((l) => l.includes('3 Room')) ?? '', /3 Room +open/);
  const beside = lines.find((l) => l.includes('✓ 1 Application')) ?? '';
  assert.ok(width(beside.slice(0, beside.indexOf('done') + 4)) < width(beside.trimEnd()), 'the step is on the same line');
});

test('saved and not checked has its own sign and word', () => {
  const s = make(undefined, [new Promise<Answer>(() => {})]);
  paste(s, ID); enter(s); enter(s);
  paste(s, SECRET); enter(s);
  const lines = draw(s);
  assert.match(lines.find((l) => l.includes('2 Sign-in')) ?? '', /• 2 Sign-in +saved/);
  has(lines, 'Example Chat is asked', 'saved: not checked yet');
});

test('a secret never shows; the number of characters shows at the paste and after the save', () => {
  const s = make(undefined, [{ok: false, say: 'No.'}]);
  s.go(1);
  has(draw(s), 'Client Secret: (paste it here)', 'Nothing pasted yet.');
  paste(s, SECRET);
  has(draw(s), '•'.repeat(32), '✓ 32 characters pasted. Not saved yet: press Enter.');
  none(draw(s), SECRET, SECRET.slice(0, 6));
  s.go(0); paste(s, ID); has(draw(s), ID, '18 characters pasted'); enter(s); s.go(1);
  paste(s, SECRET); enter(s);
  has(draw(s), 'Client Secret: (saved; a new paste replaces it)', 'Saved: 32 characters. Enter keeps the value.');
  none(draw(s), SECRET);
  paste(s, 'short'); enter(s);
  has(draw(s), 'Not accepted: 5 characters. A new paste replaces it.', 'This is a text of 5');
  none(draw(s), 'short');
});

test('narrow, 60 columns: the step is below the index', () => {
  const s = make();
  paste(s, ID); enter(s);
  const lines = fits(s, 60, 40);
  const at = (t: string): number => lines.findIndex((l) => l.includes(t));
  assert.ok(at('4 Real message') < at('Step 1 of 4: Application'));
  has(lines, ...KEYS, '▶ Next: Sign-in');
});

test('low, 60 x 20: the index, the field and the keys stay; the instructions scroll', () => {
  const s = make(definition((d) => { step(d, 2).do = Array.from({length: 12}, (_, i) => ({text: `Line ${i + 1} of a long text that needs more than one row in a narrow pane.`, copy: {label: `number ${i + 1}`, text: 'x'}})); }));
  paste(s, ID); enter(s); enter(s);
  has(fits(s, 60, 20), '1. Line 1 of a long text', 'more lines');
  for (let i = 0; i < 16; i++) {
    const lines = fits(s, 60, 20);
    has(lines, 'Client Secret:', 'Ctrl+C', '1 Application', '4 Real message', 'Step 2 of 4');
    const f = s.focused();
    has(lines, `▶ ${f?.id === 'field' ? 'Client Secret' : f?.label ?? '?'}`);
    s.feed({type: 'key', key: 'down'});
  }
  paste(s, SECRET);
  has(fits(s, 60, 20), '32 characters pasted');
});

test('low, with 12 steps: every step is still in the index with its sign and its word', () => {
  const s = make(definition((d) => { d.steps = Array.from({length: 12}, (_, i) => ({name: `Step name ${i + 1}`, do: [{text: 'Do it.'}], field: {id: `f${i + 1}`, label: 'Key'}})); }));
  paste(s, 'abc'); enter(s);
  const lines = fits(s, 60, 20);
  const all = lines.join('\n');
  for (let i = 1; i <= 12; i++) assert.match(all, new RegExp(`(^|[^0-9])${i}\\b`));
  assert.match(all, /✓/);
  assert.match(all, /done/);
  has(lines, 'Key:');
});

test('very small panes do not break', () => {
  const s = make();
  for (const [c, r] of [[20, 6], [40, 10], [84, 12], [30, 50], [1, 1]] as const) assert.ok(draw(s, c, r).length <= Math.max(r, 1));
});

test('an answer to the fix, the last page, and the env question with the full path', () => {
  const s = make(undefined, [{ok: false, say: 'The address is missing.', step: 1}]);
  paste(s, ID); enter(s); enter(s); paste(s, SECRET); enter(s);
  has(draw(s), '▶ Go to step 1: Application');
  s.go(4);
  has(draw(s), 'These steps are still open:', '2 Sign-in', '3 Room');
  const e = make(definition((d) => { d.env_file = '/project/with/a/long/path/.env.production'; d.steps.length = 1; }), [], undefined, {envAdd: () => ({ok: true, say: 'Other users of this computer can read it.'})});
  paste(e, ID); enter(e); enter(e);
  has(draw(e), 'All steps are done');
  enter(e);
  has(draw(e), '/project/with/a/long/path/.env.production', 'EXAMPLE_APP_ID', '▶ No, do not add them', 'Yes, add them');
  none(draw(e), ID);
  e.feed({type: 'key', key: 'down'}); enter(e);
  has(draw(e), 'The set-up is done', '/state/values.json', '/project/with/a/long/path/.env.production', 'Other users of this computer can read it.', '▶ Close');
  none(draw(e), ID);
});

test('names in another script keep their width', () => {
  const s = make(definition((d) => { step(d, 1).name = '应用程序'; step(d, 1).do[0].text = '打开页面「安装」并按下「保存」按钮，然后回到这里继续下一步操作，谢谢您的配合与支持。'; }));
  has(fits(s, 60, 24), '应用程序');
  fits(s, 90, 24);
});
test('a value in the wrong field: one without the form of its field never shows, also in a field that is not secret', () => {
  const s = make();
  paste(s, SECRET);
  none(draw(s), SECRET, SECRET.slice(0, 6));
  enter(s);
  has(draw(s), 'Not accepted: 32 characters.');
  none(draw(s), SECRET, SECRET.slice(0, 6));
  paste(s, ID);
  has(draw(s), ID);
});
test('the env question in a low and narrow pane: the question, the path and both choices are in view', () => {
  const s = make(definition((d) => { d.env_file = '/project/.env.production'; }));
  s.go(0); paste(s, ID); enter(s); s.go(1); paste(s, SECRET); enter(s); s.go(2); paste(s, '998877665544332211'); enter(s); s.go(3); s.feed({type: 'key', key: 'down'});
  while (s.focused()?.id !== 'check') s.feed({type: 'key', key: 'down'});
  enter(s); s.go(4); enter(s);
  for (const rows of [20, 18]) has(draw(s, 60, rows), 'Do you also want the 3 values', '/project/.env.production', '▶ No, do not add them', 'Yes, add them', 'Ctrl+C');
});
