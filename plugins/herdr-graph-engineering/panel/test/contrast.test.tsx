// The contrast of the theme, from the theme's own values: every text colour has at least 4.5:1
// (WCAG AA) on every background that rows and popups draw text on. A new colour is checked by
// itself: a key that ends in Bg is a background, every other key is a text colour.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {NO_COLOR, PANEL_BG, theme} from '../src/ui/theme.js';

const LIMIT = 4.5;
/** The least step between dim, grey and normal text, so that each still looks quieter than the next. */
const STEP = 1.25;

const channel = (v: number): number => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
const luminance = (hex: string): number => {
  const n = parseInt(hex.slice(1), 16);
  const [r, g, b] = [n >> 16, (n >> 8) & 255, n & 255].map((v) => channel(v / 255)) as [number, number, number];
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const contrast = (a: string, b: string): number => {
  const [x, y] = [luminance(a), luminance(b)];
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
};

const colours = Object.entries(theme) as ReadonlyArray<[string, string]>;
/** The filled buttons: only startFg is drawn on them (an armed or failed one fills red). */
const FILLS: ReadonlyArray<[string, string]> = [['startBg', theme.startBg as string], ['red', theme.red as string]];
const backgrounds: ReadonlyArray<[string, string]> = [['panel', PANEL_BG], ...colours.filter(([k]) => k.endsWith('Bg') && k !== 'startBg')];
const texts = colours.filter(([k]) => !k.endsWith('Bg') && k !== 'startFg');

const tooLow = (fg: ReadonlyArray<[string, string]>, bg: ReadonlyArray<[string, string]>): string[] =>
  fg.flatMap(([f, a]) => bg.map(([b, c]) => ({name: `${f} on ${b}`, ratio: contrast(a, c)})))
    .filter(({ratio}) => !(ratio >= LIMIT)).map(({name, ratio}) => `${name} ${ratio.toFixed(2)}:1`);

test('contrast: the formula gives 21:1 for black on white', () => {
  assert.equal(contrast('#000000', '#ffffff').toFixed(2), '21.00');
});

test('contrast: every text colour has 4.5:1 on the panel, the selected row and a popup', {skip: NO_COLOR}, () => {
  assert.deepEqual(tooLow(texts, backgrounds), []);
});

test('contrast: the text of a filled button has 4.5:1 on each fill', {skip: NO_COLOR}, () => {
  assert.deepEqual(tooLow([['startFg', theme.startFg as string]], FILLS), []);
});

test('contrast: dim stays quieter than grey, and grey quieter than normal text', {skip: NO_COLOR}, () => {
  for (const [name, bg] of backgrounds) {
    const [dim, grey, fg] = [theme.dim, theme.grey, theme.fg].map((c) => contrast(c as string, bg)) as [number, number, number];
    assert.ok(grey / dim >= STEP, `grey against dim on ${name}: ${(grey / dim).toFixed(2)}`);
    assert.ok(fg / grey >= STEP, `normal text against grey on ${name}: ${(fg / grey).toFixed(2)}`);
  }
});
