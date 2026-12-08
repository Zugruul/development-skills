// The report tab's Markdown (PR 2 of the panel UX plan): an own parser (D1), a port of the
// removed doctext.sh rules. Text is cleaned before layout; every element renders to Line[]
// so the existing scroll and LinesView work unchanged.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {lineText, type Line} from '../src/model/lines.js';
import {cleanText, MAX_DOC_LINES, parseMarkdown} from '../src/model/markdown.js';
import {renderMarkdown} from '../src/model/markdown-cells.js';

const text = (lines: readonly Line[]): string[] => lines.map(lineText);
const segOf = (lines: readonly Line[], word: string) => lines.flat().find((s) => s.text.includes(word));

const DOC = [
  '# Panel plan',
  '',
  'Intro with **bold**, *italic*, `code` and a [link](https://example.com/x) and https://example.org/y.',
  '',
  '## TL;DR',
  '',
  'Short summary.',
  '',
  '## Steps',
  '',
  '1. first step',
  '2. second step that is long enough to wrap at forty columns for sure',
  '   - nested bullet',
  '- [ ] open task',
  '- [x] done task',
  '',
  '> a quote',
  '',
  '```bash',
  'echo   "spaces kept"',
  '```',
  '',
  '```mermaid',
  'graph TD; a-->b',
  '```',
  '',
  '| Id | Question |',
  '| --- | --- |',
  '| D1 | Markdown parser |',
  '',
  '---',
  '',
  '### Small heading',
  'See /mnt/data/report.md for more.',
].join('\n');

test('every element at 100 columns', () => {
  const r = renderMarkdown(DOC, 100);
  const t = text(r.lines);
  // # title inverse and bold
  const title = r.lines[0]?.find((s) => s.text.includes('Panel plan'));
  assert.ok(title?.inverse && title.bold, 'the # title is inverse and bold');
  // ## bold cyan with a thin rule under it
  const steps = t.findIndex((l) => l.includes('Steps'));
  const h2 = r.lines[steps]?.find((s) => s.text.includes('Steps'));
  assert.ok(h2?.bold && h2.color === 'cyan', 'a ## heading is bold cyan');
  assert.match(t[steps + 1] ?? '', /^─+$/, 'a thin rule under a ## heading');
  // ### bold
  assert.ok(segOf(r.lines, 'Small heading')?.bold);
  // inline
  assert.ok(segOf(r.lines, 'bold')?.bold, '**bold**');
  assert.equal(segOf(r.lines, 'italic')?.color, 'dim', '*italic* is dim');
  assert.equal(segOf(r.lines, 'code')?.color, 'amber', '`code` is amber');
  const link = segOf(r.lines, 'link');
  assert.deepEqual([link?.color, link?.open], ['blue', 'https://example.com/x'], 'a link is blue and opens its URL');
  assert.equal(segOf(r.lines, 'example.org')?.open, 'https://example.org/y', 'a bare URL opens, without its last dot');
  assert.equal(segOf(r.lines, '/mnt/data/report.md')?.open, '/mnt/data/report.md', 'an absolute file path opens');
  assert.ok(!t.join('\n').includes('**') && !t.join('\n').includes('](') , 'no Markdown syntax is left');
  // lists: numbers kept, bullets, nesting by 2 columns, task boxes
  assert.ok(t.some((l) => /^1\. first step$/.test(l)));
  assert.ok(t.some((l) => /^ {2}• nested bullet$/.test(l)), t.join('\n'));
  assert.ok(t.some((l) => /^☐ open task$/.test(l)) && t.some((l) => /^☑ done task$/.test(l)));
  // quote
  assert.ok(t.some((l) => /^│ a quote$/.test(l)));
  // code fence: framed, spaces kept
  assert.ok(t.some((l) => /^┌─ bash ─*┐$/.test(l)), t.join('\n'));
  assert.ok(t.some((l) => l.startsWith('│ echo   "spaces kept"') && l.endsWith('│')));
  assert.ok(t.some((l) => /^└─+┘$/.test(l)));
  // mermaid: drawn as boxes (PR 3), the source one key away
  assert.ok(t.some((l) => /mermaid.*v: source/.test(l)) && t.some((l) => /│ a │/.test(l)) && t.some((l) => l.includes('▼')), t.join('\n'));
  // table with box lines
  assert.ok(t.some((l) => /^┌─+┬─+┐$/.test(l)) && t.some((l) => /^│ Id +│ Question +│$/.test(l)) && t.some((l) => /^│ D1 +│ Markdown parser │$/.test(l)), t.join('\n'));
  // --- as a dim rule
  assert.ok(r.lines.some((l) => l.length === 1 && /^─+$/.test(l[0]?.text ?? '') && l[0]?.color === 'dim'));
  // headings for { } and the outline
  assert.deepEqual(r.headings.map((h) => [h.level, h.text]), [[1, 'Panel plan'], [2, 'TL;DR'], [2, 'Steps'], [3, 'Small heading']]);
  assert.equal(t[r.headings[2]?.line ?? -1], 'Steps');
  // no line wider than the width
  assert.ok(t.every((l) => l.length <= 100));
});

test('every element at 40 columns: wraps, hanging indents, a wide table becomes header: value blocks', () => {
  const wide = `${DOC}\n\n| Id | A long question header | Recommended option |\n| --- | --- | --- |\n| D1 | Markdown parser for the report tab | Own parser in TypeScript |`;
  const r = renderMarkdown(wide, 40);
  const t = text(r.lines);
  assert.ok(t.every((l) => l.length <= 40), t.filter((l) => l.length > 40).join('\n'));
  const at = t.findIndex((l) => l.startsWith('2. second step'));
  assert.ok(at >= 0 && (t[at + 1] ?? '').startsWith('   '), 'a wrapped list item hangs under its text');
  assert.ok(t.some((l) => /^Id: D1$/.test(l)) && t.some((l) => /^A long question header: Markdown/.test(l)), t.join('\n'));
});

test('plan sections TL;DR, Decisions and Risks get a coloured left bar', () => {
  const r = renderMarkdown('## TL;DR\n\nShort.\n\n## Decisions\n\nD1.\n\n## Other\n\nPlain.\n\n## Risks\n\nR1.', 60);
  const t = text(r.lines);
  for (const w of ['TL;DR', 'Short.', 'D1.', 'R1.']) assert.ok(t.some((l) => l.startsWith('▎ ') && l.includes(w)), `${w} has the bar:\n${t.join('\n')}`);
  assert.ok(t.some((l) => l === 'Plain.'), 'other sections have no bar');
});

test('cleaning: control, direction and zero-width characters go; a wide character is one □', () => {
  assert.equal(cleanText('a\x1b[31mb\x07c'), 'a[31mbc');
  assert.equal(cleanText('x‮y⁦z‏w'), 'xyzw');
  assert.equal(cleanText('a​b⁠c﻿d'), 'abcd');
  assert.equal(cleanText('漢字 😀!'), '□□ □!');
  assert.equal(cleanText('tab\there\r\nnext'), 'tab    here\nnext');
  const r = renderMarkdown('# t\x1b]8;;evil\x07\n\n漢字😀', 20);
  assert.ok(text(r.lines).every((l) => !/[\x00-\x1f\x7f]/.test(l)), 'no control character reaches a line');
});

test('unknown constructs show as plain text, never dropped', () => {
  const t = text(renderMarkdown('<details>\n<summary>x</summary>\n</details>', 60).lines).join('\n');
  assert.match(t, /<details>/);
  assert.match(t, /<summary>x<\/summary>/);
});

test(`at most ${MAX_DOC_LINES} lines, then a marker`, () => {
  const many = Array.from({length: 6000}, (_, i) => `- item ${i}`).join('\n');
  const r = renderMarkdown(many, 60);
  assert.equal(r.lines.length, MAX_DOC_LINES + 1);
  assert.match(lineText(r.lines.at(-1) ?? []), /… 1000 more lines of the file; Enter opens the whole file/);
});

test('a relative link opens beside the report file', () => {
  const r = renderMarkdown('[other](other.md) and [web](https://x.y/z)', 60, {dir: '/work/reports'});
  assert.equal(segOf(r.lines, 'other')?.open, '/work/reports/other.md');
});

test('a link keeps its destination as written: Unicode, decomposed and wide names; only the shown text is cleaned', () => {
  const r = renderMarkdown('[report](./报告.md) [cafe](/tmp/cafe\u0301.md) [web](https://example.com/página/報告)', 80, {dir: '/work/reports'});
  assert.equal(segOf(r.lines, 'report')?.open, '/work/reports/报告.md');
  assert.equal(segOf(r.lines, 'cafe')?.open, '/tmp/cafe\u0301.md');
  assert.equal(segOf(r.lines, 'web')?.open, 'https://example.com/página/報告');
});

test('a bare URL or path opens as written and shows cleaned; a ~/ path keeps its ~ for the opener', () => {
  const r = renderMarkdown('See https://example.com/報告 and /tmp/报告/a.md and /tmp/cafe\u0301.md and ~/reports/b.md and [t](~/r.md).', 200);
  const segs = r.lines.flat();
  const url = segs.find((s) => s.open?.startsWith('https://'));
  assert.deepEqual([url?.text, url?.open], ['https://example.com/□□', 'https://example.com/報告']);
  const wide = segs.find((s) => s.open?.startsWith('/tmp/报'));
  assert.deepEqual([wide?.text, wide?.open], ['/tmp/□□/a.md', '/tmp/报告/a.md']);
  const nfd = segs.find((s) => s.open?.startsWith('/tmp/cafe'));
  assert.deepEqual([nfd?.text, nfd?.open], ['/tmp/caf\u00e9.md', '/tmp/cafe\u0301.md']);
  assert.equal(segs.find((s) => s.text === '~/reports/b.md')?.open, '~/reports/b.md');
  assert.equal(segOf(r.lines, 't') && segs.find((s) => s.text === 't')?.open, '~/r.md');
  assert.ok(text(r.lines).every((l) => !/[\x00-\x1f\x7f\u0300-\u036f]/.test(l)), 'no control or combining character is shown');
});

test('a link keeps its destination as written: Unicode, decomposed and wide names; only the shown text is cleaned', () => {
  const r = renderMarkdown('[report](./报告.md) [cafe](/tmp/café.md) [web](https://example.com/página/報告)', 80, {dir: '/work/reports'});
  assert.equal(segOf(r.lines, 'report')?.open, '/work/reports/报告.md');
  assert.equal(segOf(r.lines, 'cafe')?.open, '/tmp/café.md');
  assert.equal(segOf(r.lines, 'web')?.open, 'https://example.com/página/報告');
});

test('a bare URL or path opens as written and shows cleaned; a ~/ path keeps its ~ for the opener', () => {
  const r = renderMarkdown('See https://example.com/報告 and /tmp/报告/a.md and /tmp/café.md and ~/reports/b.md and [t](~/r.md).', 200);
  const segs = r.lines.flat();
  const url = segs.find((s) => s.open?.startsWith('https://'));
  assert.deepEqual([url?.text, url?.open], ['https://example.com/□□', 'https://example.com/報告']);
  const wide = segs.find((s) => s.open?.startsWith('/tmp/报'));
  assert.deepEqual([wide?.text, wide?.open], ['/tmp/□□/a.md', '/tmp/报告/a.md']);
  const nfd = segs.find((s) => s.open?.startsWith('/tmp/cafe'));
  assert.deepEqual([nfd?.text, nfd?.open], ['/tmp/café.md', '/tmp/café.md']);
  assert.equal(segs.find((s) => s.text === '~/reports/b.md')?.open, '~/reports/b.md');
  assert.equal(segs.find((s) => s.text === 't')?.open, '~/r.md');
  assert.ok(text(r.lines).every((l) => !/[\x00-\x1f\x7f̀-ͯ]/.test(l)), 'no control or combining character is shown');
});

test('render of a 256 KiB file takes at most 30 ms of CPU (the best of 8 runs, warm)', () => {
  const block = `${DOC}\n\n`;
  const big = block.repeat(Math.ceil((256 * 1024) / block.length)).slice(0, 256 * 1024);
  for (let k = 0; k < 3; k += 1) renderMarkdown(big, 70 + k); // warm up the JIT
  // CPU time of this process, not wall time: time spent waiting for a busy machine's CPU does not count
  let best = Infinity;
  for (let k = 0; k < 8; k += 1) {
    const t0 = process.cpuUsage();
    renderMarkdown(big, 81 + k);
    const d = process.cpuUsage(t0);
    best = Math.min(best, (d.user + d.system) / 1000);
  }
  assert.ok(best <= 30 * (process.env['CI'] ? 3 : 1), `render took ${best.toFixed(1)} ms of CPU`);
});

test('a word made of two styles wraps as one word', () => {
  const t = text(renderMarkdown('aaaa bbbb cccc dddd (`some-file.md`): next', 24).lines);
  assert.ok(t.some((l) => l.startsWith('(some-file.md):')), t.join('\n'));
});

// Review round 2 of #742: a heading or a narrow table header keeps every link destination.
const opensOf = (lines: readonly Line[]): string[] => lines.flat().flatMap((s) => (s.open ? [s.open] : []));

test('a heading keeps its link destination at every level, underscores and Unicode included', () => {
  for (const level of ['#', '##', '###', '####']) {
    const r = renderMarkdown(`${level} See [report](./my_file.md) and [café](./café_x.md)`, 80, {dir: '/tmp'});
    assert.deepEqual([...new Set(opensOf(r.lines))], ['/tmp/my_file.md', '/tmp/café_x.md'], `${level} keeps both destinations`);
    assert.match(text(r.lines).join('\n'), /See report and café/, `${level} shows the link text, not the markup`);
    assert.equal(r.headings[0]?.text, 'See report and café', `${level} outline text has no markup`);
  }
  const em = renderMarkdown('## **Bold** _under_ and `code_x`', 80, {dir: '/tmp'});
  assert.equal(text(em.lines)[0], 'Bold under and code_x', 'emphasis markers go, underscores inside code stay');
});

test('a linked table header is clickable when the table fits and when it is narrow', () => {
  const md = ['| [report](./my_file.md) | b |', '| --- | --- |', '| one | two |'].join('\n');
  const wide = renderMarkdown(md, 80, {dir: '/tmp'});
  assert.ok(opensOf(wide.lines).includes('/tmp/my_file.md'), 'fitting table header has the target');
  const narrow = renderMarkdown(md, 12, {dir: '/tmp'});
  assert.ok(opensOf(narrow.lines).includes('/tmp/my_file.md'), 'narrow table header has the target');
  assert.ok(!text(narrow.lines).join('\n').includes(']('), 'no raw Markdown in the narrow header');
  assert.match(text(narrow.lines).join('\n'), /report: one/, 'narrow row reads header: value');
});

test('parseMarkdown: the blocks as data, with no width: a heading, a task item, a fence and a table', () => {
  const md = ['## Plan *now*', '', '- [x] done', '  more', '1. two', '', '```mermaid', 'flowchart LR', '  A --> B', '```', '', '| a | b |', '| --- | --- |', '| 1 | 2 |', '', '---', '> quoted', '', '<details>'].join('\n');
  assert.deepEqual(parseMarkdown(md), [
    {kind: 'heading', line: 0, level: 2, text: 'Plan *now*'},
    {kind: 'list', line: 2, items: [
      {line: 2, indent: 0, marker: '-', task: 'done', text: 'done more'},
      {line: 4, indent: 0, marker: '1.', task: null, text: 'two'},
    ]},
    {kind: 'fence', line: 6, lang: 'mermaid', lines: ['flowchart LR', '  A --> B']},
    {kind: 'table', line: 11, head: ['a', 'b'], rows: [['1', '2']]},
    {kind: 'rule', line: 15},
    {kind: 'quote', line: 16, blocks: [{kind: 'paragraph', line: 0, text: 'quoted'}]},
    {kind: 'paragraph', line: 18, text: '<details>'},
  ]);
});

test('renderMarkdown: a heading keeps its line in the rendered lines and its block in the parsed blocks', () => {
  const r = renderMarkdown('intro\n\n# One\n\ntext\n\n## Two', 60);
  assert.deepEqual(r.headings.map((h) => [h.block, h.line, h.level, h.text]), [[1, 2, 1, 'One'], [3, 6, 2, 'Two']]);
});

test('renderMarkdown: a heading inside a quote keeps the index of its top-level block', () => {
  const src = '# Top\n\npara\n\n> # In quote\n> text\n\n## Two\n';
  assert.deepEqual(parseMarkdown(src).map((b) => b.kind), ['heading', 'paragraph', 'quote', 'heading']);
  assert.deepEqual(renderMarkdown(src, 60).headings.map((h) => [h.block, h.text]), [[0, 'Top'], [2, 'In quote'], [3, 'Two']]);
});
