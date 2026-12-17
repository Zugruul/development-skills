// PR 5 of the panel UX plan: one-click plan approval, bound to its question. Only the question the
// orchestrator recorded with --purpose plan-approval (view.json: purpose, approval_ok, ref, options)
// gets answer buttons, each sending that question's id and one of its own options. The report tab's
// banner shows only for a listed report file whose real path is the question's ref.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {approvalBanners, approvalOf, planHtml} from '../src/model/approval.js';
import {bannerLines} from '../src/model/approval-cells.js';
import {laneKey} from '../src/model/derive.js';
import {detailLines, reportView} from '../src/model/detail-lines.js';
import {FIXTURE} from '../src/model/fixture.js';
import {panelLayout, POPUP_FIXED_ROWS, popupInnerRows, popupTextWidth} from '../src/model/layout.js';
import {lineText} from '../src/model/lines.js';
import {buildRows, ID_SEP, type Row} from '../src/model/rows.js';
import {choiceButtons} from '../src/model/targets.js';
import {choiceRowButtons, popupBox, popupChoiceRows, targetAt} from '../src/model/targets-cells.js';
import {answerLines} from '../src/model/popup-lines.js';
import type {GraphNode, Lane, Question, ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {parseView} from '../src/source/parse-view.js';
import {resolveRealPaths} from '../src/source/real-paths.js';
import {Screen} from './vt.js';
import type {Intent} from '../src/state/intent.js';
import {INITIAL as INITIAL_FOLDED, NO_EXTENT, update, type Context, type Effect, type PanelState} from '../src/state/hit.js';
import {livePane} from './live-pane.js';
// the NEEDS YOU list open, as these tests read its rows (test/card-needs.test.tsx: the folded default)
const INITIAL: PanelStateOpen = {...INITIAL_FOLDED, needsOpen: true};
type PanelStateOpen = typeof INITIAL_FOLDED;

const PLAN = '/plans/ap-plan-r1.md';
const q = (id: number, extra: Partial<Question> = {}): Question => ({id, node: 'approve', kind: 'human', asked_at: '2026-11-30T21:00:00Z', title: `Q${id}`, text: `Question ${id}?`, waits: true, ...extra});
const approval = q(7, {title: 'Approve plan', text: 'Approve the plan?', purpose: 'plan-approval', approval_ok: true, ref: PLAN, options: ['Approve', 'Request changes']});
const other = q(4, {title: 'Also post a note?', ref: PLAN, options: ['Approve', 'Request changes']});
const base = FIXTURE.lanes[0] as Lane;
const planNode = {...(base.nodes[0] as GraphNode), node: 'plan', status: 'done', ref: PLAN} as GraphNode;
const lane: Lane = {...base, lane: 'ap', section: 'needs', root: '/repo', nodes: [planNode], questions: [other, approval], question: 'Q4 | Q7'};
const real = new Map([[PLAN, PLAN]]);

function ctxOf(lanes: Lane[], extra: Partial<Context> = {}, columns = 80): (s: PanelState) => Context {
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes};
  return (s) => ({rows: buildRows(snap, {flipped: s.flipped, allClosed: false, filter: '', width: columns - 2}),
    lanes: new Map(lanes.map((l) => [laneKey(l), l])), listHeight: 30, detail: NO_EXTENT, popup: NO_EXTENT,
    layout: panelLayout(columns, 30, s.mode), columns, real, ...extra});
}

function runAll(ctx: (s: PanelState) => Context, s: PanelState, intents: Intent[]): [PanelState, Effect | null] {
  let effect: Effect | null = null;
  for (const i of intents) { const [n, e] = update(s, i, ctx(s)); s = n; effect = e ?? effect; }
  return [s, effect];
}

const choicesRows = (rows: readonly Row[]): Extract<Row, {kind: 'choices'}>[] => rows.filter((r): r is Extract<Row, {kind: 'choices'}> => r.kind === 'choices');

test('parse-view keeps purpose, approval_ok, ref and options, and drops options it cannot show', () => {
  const raw = [{lane: 'ap', section: 'needs', questions: [
    {id: 7, node: 'approve', kind: 'human', purpose: 'plan-approval', approval_ok: true, ref: PLAN, options: ['Approve', 'Request changes']},
    {id: 8, node: 'approve', kind: 'human', options: ['ok', 'a\u001bb', '-x', 'y'.repeat(41), 3]},
    {id: 9, node: 'approve', kind: 'human', options: ['1', '2', '3', '4', '5', '6', '7']},
    {id: 'bad'},
  ]}];
  const [l] = parseView(JSON.stringify(raw)).lanes;
  const qs = l?.questions ?? [];
  assert.deepEqual(qs.map((x) => x.id), [7, 8, 9], 'a question without a numeric id is dropped');
  assert.deepEqual([qs[0]?.purpose, qs[0]?.approval_ok, qs[0]?.ref, qs[0]?.options], ['plan-approval', true, PLAN, ['Approve', 'Request changes']]);
  assert.deepEqual(qs[1]?.options, ['ok'], 'an option with a control character, a leading - or over 40 characters is dropped');
  assert.deepEqual(qs[2]?.options, ['1', '2', '3', '4', '5', '6'], 'at most 6 options');
});

test('only the question with purpose and approval_ok is an approval question', () => {
  assert.deepEqual(approvalOf(lane, 7)?.options, ['Approve', 'Request changes']);
  assert.equal(approvalOf(lane, 4), null, 'options and the same ref without the purpose: no approval');
  assert.equal(approvalOf({...lane, questions: [{...approval, approval_ok: false}]}, 7), null, 'approval_ok false hides it');
  assert.equal(approvalOf({...lane, questions: [{...approval, approval_ok: undefined}]}, 7), null, 'an older view without approval_ok: none');
  assert.equal(approvalOf({...lane, questions: [{...approval, afk: true, waits: false}]}, 7), null, 'an AFK-decided approval shows no buttons');
  assert.deepEqual(approvalOf({...lane, questions: [{...approval, options: undefined}]}, 7)?.options, [], 'no options: still the approval question, with no answer buttons');
  assert.equal(planHtml(PLAN), '/plans/ap-plan-r1.html');
});

test('NEEDS YOU: the option buttons show under question 7 only, in their order', () => {
  const rows = ctxOf([lane])(INITIAL).rows;
  const choices = choicesRows(rows);
  assert.deepEqual(choices.map((r) => r.qid), [7]);
  const at = rows.findIndex((r) => r.kind === 'choices');
  assert.equal(rows[at - 1]?.kind === 'title' ? rows[at - 1]?.id : null, `L${laneKey(lane)}${ID_SEP}t7`, 'the buttons sit right under the title of question 7');
  assert.deepEqual(choiceButtons(lane, 7, new Map(), new Map()).map((b) => b.text), ['[Approve]', '[Request changes]']);
  const none = ctxOf([{...lane, questions: [other, {...approval, options: []}]}])(INITIAL).rows;
  assert.equal(choicesRows(none).length, 0, 'a question with purpose but no options shows no answer buttons');
});

test('a click on [Approve] under question 7 sends {qid 7, text Approve}; question 4 has free text only', () => {
  const ctx = ctxOf([lane]);
  const c = ctx(INITIAL);
  const idx = c.rows.findIndex((r) => r.kind === 'choices');
  // the row is drawn "  │   [open plan] [Approve] [Request changes]": [Approve] starts at column 18
  const [, e] = update(INITIAL, {type: 'click', line: idx, col: 19}, c);
  assert.equal(e?.type, 'sendAnswer');
  if (e?.type !== 'sendAnswer') return;
  assert.deepEqual([e.ref.kind === 'question' ? e.ref.id : null, e.text, e.title], [7, 'Approve', 'Approve plan']);
  // the answer popup of question 4 offers no option buttons
  const [s4] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(lane)}${ID_SEP}t4`}, [{type: 'activate'}]);
  assert.equal(popupBox(s4, {...ctx(s4), popup: NO_EXTENT}, 80)?.choices.length, 0);
});

test('[Request changes] opens the answer popup of question 7, filled with "Request changes: "', () => {
  const ctx = ctxOf([lane]);
  const [s, e] = runAll(ctx, INITIAL, [{type: 'choose', key: laneKey(lane), id: 7, label: 'Request changes'}]);
  assert.equal(e, null);
  assert.deepEqual(s.popup?.kind === 'answer' ? [s.popup.ref.kind === 'question' ? s.popup.ref.id : null, s.popup.draft] : null, [7, 'Request changes: ']);
  const [, sent] = runAll(ctx, s, [{type: 'text', text: 'split step 2'}, {type: 'submit'}]);
  assert.deepEqual(sent?.type === 'sendAnswer' ? [sent.ref.kind === 'question' ? sent.ref.id : null, sent.text] : null, [7, 'Request changes: split step 2']);
});

test('a choice for a stale question, another question or a label not among its options sends nothing', () => {
  const ctx = ctxOf([lane]);
  for (const intent of [
    {type: 'choose', key: laneKey(lane), id: 4, label: 'Approve'},
    {type: 'choose', key: laneKey(lane), id: 7, label: 'Ship it'},
    {type: 'choose', key: laneKey(lane), id: 99, label: 'Approve'},
    {type: 'choose', key: 'gone#lane', id: 7, label: 'Approve'},
  ] as Intent[]) {
    const [s, e] = runAll(ctx, INITIAL, [intent]);
    assert.equal(e, null, JSON.stringify(intent));
    assert.match(s.message, /nothing sent/);
  }
});

test('the answer popup of question 7 shows its option buttons above the draft; a click on Approve sends it', () => {
  const ctx = ctxOf([lane]);
  const [s] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(lane)}${ID_SEP}t7`}, [{type: 'activate'}]);
  const box = popupBox(s, ctx(s), 80);
  assert.ok(box);
  assert.deepEqual(box.choices.map((b) => b.text), ['[Approve]', '[Request changes]']);
  assert.equal(box.choiceLine, box.buttonLine - 2, 'the choices sit above the draft line');
  const [after, e] = update(s, {type: 'click', line: box.choiceLine, col: box.textLeft + 1}, ctx(s));
  assert.deepEqual(e?.type === 'sendAnswer' ? [e.ref.kind === 'question' ? e.ref.id : null, e.text] : null, [7, 'Approve']);
  assert.equal(after.popup?.kind === 'answer' && after.popup.sending, true, 'the popup stays, locked, until the send exits');
});

test('report tab: the banner names question 7 only when a listed file is the question\'s real ref', () => {
  const text = detailLines(lane, 'report', FIXTURE.now, 70, 0, {real}).map(lineText).join('\n');
  assert.match(text, /Question 7 · Approve plan · waits for you/);
  assert.match(text, /\[Approve\] \[Request changes\] \[open HTML\] \[open MD\]/);
  assert.doesNotMatch(text, /Question 4/);
  assert.equal(approvalBanners(lane, real).length, 1);
  // another file listed
  const elsewhere: Lane = {...lane, nodes: [{...planNode, ref: '/plans/other.md'}]};
  assert.equal(approvalBanners(elsewhere, new Map([['/plans/other.md', '/plans/other.md'], [PLAN, PLAN]])).length, 0);
  // a link whose real path differs from the ref's
  assert.equal(approvalBanners(lane, new Map([[PLAN, '/elsewhere/ap-plan-r1.md']])).length, 1, 'the ref and the file are the same path: same real path');
  const link: Lane = {...lane, nodes: [{...planNode, ref: '/links/plan.md'}]};
  assert.equal(approvalBanners(link, new Map([['/links/plan.md', '/elsewhere/x.md'], [PLAN, PLAN]])).length, 0, 'a link to another file: no banner');
  assert.equal(approvalBanners(link, new Map([['/links/plan.md', PLAN], [PLAN, PLAN]])).length, 1, 'a link to the plan itself: the banner shows');
  assert.equal(approvalBanners(lane, new Map()).length, 0, 'an unresolved path: no banner');
  assert.equal(approvalBanners({...lane, questions: [{...approval, approval_ok: false}]}, real).length, 0, 'approval_ok false: no banner');
});

test('report tab: a click on a banner button answers question 7, [open HTML] and [open MD] only open', () => {
  const ctx = ctxOf([lane], {}, 80);
  const s: PanelState = {...INITIAL, cursorId: `L${laneKey(lane)}`, mode: 'detail', tab: 'report'};
  const c = ctx(s);
  const d = c.layout.detail;
  assert.ok(d);
  const lines = bannerLines(lane, d.width, real, new Map(), new Map());
  const row = lines.findIndex((l) => (l.buttons ?? []).length > 0);
  const buttons = lines[row]?.buttons ?? [];
  const hit = (label: string): Intent | undefined => {
    const b = buttons.find((x) => x.text === label);
    assert.ok(b, label);
    return targetAt(s, {layout: c.layout, lane, real}, d.top + 3 + row, d.left + b.from)?.intent;
  };
  assert.deepEqual(hit('[Approve]'), {type: 'choose', key: laneKey(lane), id: 7, label: 'Approve', file: PLAN});
  const html = hit('[open HTML]');
  assert.deepEqual(html, {type: 'openPlan', path: '/plans/ap-plan-r1.html', view: 'html'});
  const [, e1] = update(s, html as Intent, c);
  assert.deepEqual(e1, {type: 'openUrl', url: '/plans/ap-plan-r1.html', missing: 'no HTML yet: plan-view.sh render'});
  const [, e2] = update(s, hit('[open MD]') as Intent, c);
  assert.deepEqual(e2, {type: 'openUrl', url: PLAN, missing: 'no plan file'});
  const [, e3] = update(s, hit('[Approve]') as Intent, c);
  assert.deepEqual(e3?.type === 'sendAnswer' ? [e3.ref.kind === 'question' ? e3.ref.id : null, e3.text] : null, [7, 'Approve']);
  // the file line under the banner (‹ 1/1 › node path) still opens its file: a click on its path
  const view = detailLines(lane, 'report', FIXTURE.now, d.width, 0, {real}).map(lineText);
  const fileRow = lines.length;
  const col = (view[fileRow] ?? '').indexOf(PLAN);
  assert.ok(col >= 0, view[fileRow]);
  const fileHit = targetAt(s, {layout: c.layout, lane, real}, d.top + 3 + fileRow, d.left + col)?.intent;
  assert.deepEqual(fileHit, {type: 'open', url: PLAN});
});

test('report tab: the banner sits above the rendered plan; its headings point at their lines under the banner', () => {
  const doc = {path: PLAN, state: 'ok' as const, text: '# Plan\n\nIntro.\n\n## Risks\n\nR1.\n', cut: false, size: 30};
  const view = reportView(lane, 70, 0, doc, {real});
  const text = view.lines.map(lineText);
  const banner = bannerLines(lane, 70, real, new Map(), new Map()).length;
  assert.ok(banner > 0, 'the banner shows');
  assert.match(text[0] ?? '', /Question 7/);
  assert.match(text[banner] ?? '', /ap-plan-r1\.md/, 'the file line comes right after the banner');
  assert.deepEqual(view.headings.map((h) => h.text), ['Plan', 'Risks']);
  for (const h of view.headings) assert.ok((text[h.line] ?? '').includes(h.text), `heading ${h.text} at line ${h.line}: ${text[h.line]}`);
  assert.deepEqual(detailLines(lane, 'report', FIXTURE.now, 70, 0, {real, report: doc}).map(lineText), text, 'the tab draws the same lines');
});

test('a banner choice whose file is no longer the question\'s ref sends nothing', () => {
  const moved: Lane = {...lane, questions: [other, {...approval, ref: '/plans/ap-plan-r2.md'}]};
  const [s, e] = runAll(ctxOf([moved]), INITIAL, [{type: 'choose', key: laneKey(moved), id: 7, label: 'Approve', file: PLAN}]);
  assert.equal(e, null);
  assert.match(s.message, /nothing sent/);
});

test('openUrl with missing: a missing file says so and runs no opener; resolveRealPaths follows links', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-approval-'));
  try {
    const md = join(dir, 'ap-plan-r1.md');
    writeFileSync(md, '# plan\n');
    symlinkSync(md, join(dir, 'link.md'));
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, ...livePane(dir), GRAPH_BROWSER: join(dir, 'no-such-browser')}});
    assert.deepEqual(await fx.run({type: 'openUrl', url: planHtml(md), missing: 'no HTML yet: plan-view.sh render'}), {ok: false, message: 'no HTML yet: plan-view.sh render'});
    const opened = await fx.run({type: 'openUrl', url: md, missing: 'no plan file'});
    assert.match(opened.message, /no-such-browser not found/, 'an existing file goes to the opener');
    const withLink: Lane = {...lane, root: dir, nodes: [{...planNode, ref: 'link.md'}], questions: [{...approval, ref: md}]};
    const map = resolveRealPaths({...FIXTURE, lanes: [withLink, base]});
    assert.equal(map.get(join(dir, 'link.md')), md);
    assert.equal(map.get(md), md);
    assert.equal(approvalBanners(withLink, map).length, 1);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('mounted: the NEEDS YOU list shows the option buttons under question 7 only', async () => {
  const {render} = await import('ink-testing-library');
  const {App} = await import('../src/ui/App.js');
  const {MockSource} = await import('../src/source/view-source.js');
  const snap: ViewSnapshot = {...FIXTURE, needs: [], lanes: [lane]};
  const app = render(<App initial={{needsOpen: true}} source={new MockSource(snap)} effects={{run: async () => ({ok: true, message: 'ok'})}} size={{columns: 80, rows: 24}} mouse={false} />);
  await new Promise((r) => setTimeout(r, 10));
  const f = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '');
  assert.match(f, /\? Approve plan/);
  assert.match(f, /\[Approve\] \[Request changes\]/);
  assert.equal(f.split('[Approve]').length - 1, 1, 'only question 7 has the buttons');
  app.unmount();
});

const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
const BUNDLE = fileURLToPath(new URL('../dist/panel.mjs', import.meta.url));
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

test('PTY: the option buttons and the report banner draw once each, with no ghost line and no full-screen clear', {skip: !hasScript && 'needs script (util-linux)'}, async () => {
  const COLS = 100;
  const ROWS = 24;
  const dir = mkdtempSync(join(tmpdir(), 'panel-approval-pty-'));
  const md = join(dir, 'ap-plan-r1.md');
  writeFileSync(md, '# plan\n');
  const view = join(dir, 'view.json');
  const onDisk = {...lane, root: dir, repo: dir, nodes: [{...planNode, ref: md}], questions: [{...other, ref: md}, {...approval, ref: md}]};
  writeFileSync(view, JSON.stringify([onDisk]));
  // the NEEDS YOU list open (panel-ui.json): this test reads its rows
  mkdirSync(join(dir, 'state', 'herdr-graph'), {recursive: true});
  writeFileSync(join(dir, 'state', 'herdr-graph', 'panel-ui.json'), '{"graph_view":"map","map_layout":"auto","needs_open":true}\n');
  const child = spawn('script', ['-qfc', `stty cols ${COLS} rows ${ROWS}; exec node ${BUNDLE} --view-dir ${dir} --poll-ms 250`, '/dev/null'],
    {stdio: ['pipe', 'pipe', 'ignore'], env: {...process.env, XDG_STATE_HOME: join(dir, 'state')}});
  let out = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d: string) => { out += d; });
  const screenNow = (): string[] => { const s = new Screen(ROWS, COLS); s.write(out); return s.lines(); };
  try {
    await sleep(1500);
    let now = screenNow();
    assert.equal(now.filter((l) => l.includes('[Approve] [Request changes]')).length, 1, `the option buttons show once:\n${now.join('\n')}`);
    child.stdin.write('n'); // the lane in NEEDS YOU
    await sleep(300);
    child.stdin.write('2'); // its report tab
    await sleep(600);
    const from = out.length;
    const text = readFileSync(view, 'utf8');
    for (let i = 0; i < 4; i++) { writeFileSync(view, text); await sleep(350); }
    now = screenNow();
    const shown = now.join('\n');
    assert.equal(now.filter((l) => l.includes('Question 7 · Approve plan · waits for you')).length, 1, `the banner names question 7 once:\n${shown}`);
    assert.equal(now.filter((l) => l.includes('[open HTML] [open MD]')).length, 1, `the banner buttons show once:\n${shown}`);
    assert.ok(!now.some((l) => l.includes('Question 4 ·')), `question 4 has no banner:\n${shown}`);
    const text2 = now.filter((l) => l.trim() !== '' && !/^[\s─│]*$/.test(l));
    assert.equal(new Set(text2).size, text2.length, `no line twice:\n${shown}`);
    assert.equal(out.slice(from).split('\x1b[2J').length - 1, 0, 'no full-screen clear after the first frame');
  } finally {
    child.stdin.write('\x03');
    await sleep(100);
    child.kill('SIGKILL');
    rmSync(dir, {recursive: true, force: true});
  }
});

// ---- review round 1 (PR #744) ----

const sendsOf = (e: Effect | null): [number | null, string] | null => (e?.type === 'sendAnswer' ? [e.ref.kind === 'question' ? e.ref.id : null, e.text] : null);

test('r1 finding 1: the answer popup offers the options only when a listed file is the question\'s real ref, and rechecks at the click', () => {
  const open = (l: Lane, r: ReadonlyMap<string, string>): [PanelState, (s: PanelState) => Context] => {
    const ctx = ctxOf([l], {real: r});
    const [s] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(l)}${ID_SEP}t7`}, [{type: 'activate'}]);
    return [s, ctx];
  };
  const [missing, mctx] = open(lane, new Map());
  assert.equal(popupBox(missing, mctx(missing), 80)?.choices.length, 0, 'an unresolved path: free text only');
  const elsewhere: Lane = {...lane, nodes: [{...planNode, ref: '/plans/other.md'}]};
  const [diff, dctx] = open(elsewhere, new Map([['/plans/other.md', '/plans/other.md'], [PLAN, PLAN]]));
  assert.equal(popupBox(diff, dctx(diff), 80)?.choices.length, 0, 'another file listed: free text only');
  const [match, ctx] = open(lane, real);
  const box = popupBox(match, ctx(match), 80);
  assert.deepEqual(box?.choices.map((b) => b.intent), [
    {type: 'choose', key: laneKey(lane), id: 7, label: 'Approve', file: PLAN},
    {type: 'choose', key: laneKey(lane), id: 7, label: 'Request changes', file: PLAN},
  ], 'a matching file: the options, bound to the file');
  assert.ok(box);
  // a new snapshot between the draw and the click moves question 7 to a new plan file: the drawn button's choice sends nothing
  const R2 = '/plans/ap-plan-r2.md';
  const moved: Lane = {...lane, questions: [other, {...approval, ref: R2}]};
  const drawn = box.choices[0]?.intent as Intent;
  const [after, e] = update(match, drawn, {...ctx(match), lanes: new Map([[laneKey(moved), moved]]), real: new Map([[PLAN, PLAN], [R2, R2]])});
  assert.equal(e, null);
  assert.match(after.message, /nothing sent/);
  // NEEDS YOU shows no file: its buttons need no file match
  assert.deepEqual(choicesRows(ctxOf([lane], {real: new Map()})(INITIAL).rows).map((r) => r.qid), [7]);
});

const SIX = ['Approve', 'Approve with notes', 'Request changes', 'Split the plan', 'Ask the reviewer', 'Park it'];
const LONG = ['A'.repeat(40), 'Request changes'];

/** Every option button of question 7 in the NEEDS YOU list at `columns`, with the intent its click gives. */
function listButtons(l: Lane, columns: number): {text: string; to: number; width: number; label: string | null}[] {
  const ctx = ctxOf([l], {}, columns);
  const c = ctx(INITIAL);
  const out: {text: string; to: number; width: number; label: string | null}[] = [];
  c.rows.forEach((r, idx) => {
    if (r.kind !== 'choices') return;
    // [open plan] comes first and opens the plan (test/plan-wait.test.tsx): the option buttons follow it
    for (const b of choiceRowButtons(l, r, c.layout.listWidth, new Map(), new Map()).filter((x) => x.intent.type !== 'openPlan')) {
      const [s, e] = update(INITIAL, {type: 'click', line: c.layout.listTop + idx, col: b.from}, c);
      const label = sendsOf(e)?.[1] ?? (s.popup?.kind === 'answer' ? s.popup.draft.replace(/: $/, '') : null);
      out.push({text: b.text, to: b.to, width: c.layout.listWidth, label});
    }
  });
  return out;
}

test('r1 finding 2: NEEDS YOU lays every option out on as many rows as it needs, each click on its own label', () => {
  for (const [options, columns] of [[['Approve', 'Request changes'], 32], [SIX, 40], [SIX, 80], [LONG, 32]] as const) {
    const l: Lane = {...lane, questions: [other, {...approval, options: [...options]}]};
    const got = listButtons(l, columns);
    assert.deepEqual(got.map((b) => b.label), options, `${columns} columns, ${options.length} options: every option, in order`);
    for (const b of got) assert.ok(b.to <= b.width, `${b.text} ends at ${b.to}, inside ${b.width}`);
  }
  const two = listButtons(lane, 80);
  assert.deepEqual(two.map((b) => b.text), ['[Approve]', '[Request changes]'], 'a wide pane: one row, as before');
});

test('r1 finding 2: the answer popup lays every option out on as many lines as it needs, each click on its own label', async () => {
  const {render} = await import('ink-testing-library');
  const {Popup} = await import('../src/ui/Popup.js');
  const {Box} = await import('ink');
  for (const [options, columns] of [[['Approve', 'Request changes'], 32], [SIX, 40], [LONG, 32]] as const) {
    const l: Lane = {...lane, questions: [other, {...approval, options: [...options]}]};
    const ctx = ctxOf([l], {}, columns);
    const [s] = runAll(ctx, {...INITIAL, cursorId: `L${laneKey(l)}${ID_SEP}t7`}, [{type: 'activate'}]);
    // the popup's extent as state/context.ts gives it: the question's lines in the rows left for them
    const c = s.popup?.kind === 'answer'
      ? {...ctx(s), popup: {total: answerLines(l, s.popup.ref, popupTextWidth(columns)).length, rows: popupInnerRows(20) - POPUP_FIXED_ROWS.answer - popupChoiceRows(s.popup, ctx(s).lanes, real, columns).length}}
      : ctx(s);
    const box = popupBox(s, c, columns);
    assert.ok(box);
    const tw = box.width - 4;
    const labels: (string | null)[] = [];
    box.choiceRows.forEach((line, i) => {
      for (const b of line) {
        assert.ok(b.to <= tw, `${b.text} ends at ${b.to}, inside ${tw}`);
        const [after, e] = update(s, {type: 'click', line: box.choiceLine + i, col: box.textLeft + b.from}, c);
        labels.push(sendsOf(e)?.[1] ?? (after.popup?.kind === 'answer' ? after.popup.draft.replace(/: $/, '') : null));
      }
    });
    assert.deepEqual(labels, options, `${columns} columns: every option, in order`);
    assert.equal(box.buttonLine - 2, box.choiceLine + box.choiceRows.length - 1, 'the last choices line sits right above the draft');
    if (s.popup?.kind !== 'answer') continue;
    // the popup is drawn over the list (position absolute): give it the pane's box to draw in
    const app = render(<Box width={columns} height={24}><Popup popup={s.popup} lane={l} columns={columns} listHeight={20} alertsAll={[]} message="" snap={{...FIXTURE, lanes: [l]}} real={real} /></Box>);
    const frame = (app.lastFrame() ?? '').replace(/\x1b\[[0-9;]*m/g, '').split('\n');
    box.choiceRows.forEach((line, i) => {
      const drawn = frame[box.choiceLine + i] ?? '';
      for (const b of line) assert.equal(drawn.slice(box.textLeft + b.from, box.textLeft + b.to), b.text, `line ${i}: ${b.text} drawn where a click tests it:\n${frame.join('\n')}`);
    });
    app.unmount();
  }
});

test('r1 finding 3: an approval question with no options keeps its banner and open actions, with no answer buttons', () => {
  const bare: Lane = {...lane, questions: [other, {...approval, options: []}]};
  assert.deepEqual(approvalOf(bare, 7)?.options, [], 'still the approval question');
  const text = detailLines(bare, 'report', FIXTURE.now, 70, 0, {real}).map(lineText).join('\n');
  assert.match(text, /Question 7 · Approve plan · waits for you/);
  assert.match(text, /\[open HTML\] \[open MD\]/);
  assert.doesNotMatch(text, /\[Approve\]/);
  assert.equal(choicesRows(ctxOf([bare])(INITIAL).rows).length, 0, 'NEEDS YOU: no answer buttons');
});

test('r1 finding 4: more than 200 distinct paths still give every lane its banner', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-approval-many-'));
  try {
    const lanes: Lane[] = [];
    for (let i = 0; i < 30; i++) {
      const nodes: GraphNode[] = [];
      for (let j = 0; j < 8; j++) {
        const p = join(dir, `l${i}-n${j}.md`);
        writeFileSync(p, '# x\n');
        nodes.push({...planNode, node: `n${j}`, ref: p});
      }
      lanes.push({...lane, lane: `ap${i}`, root: dir, nodes, questions: [{...approval, ref: join(dir, `l${i}-n7.md`)}]});
    }
    const map = resolveRealPaths({...FIXTURE, lanes});
    assert.deepEqual(lanes.map((l) => approvalBanners(l, map).length), lanes.map(() => 1), 'every lane, the last one too');
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('r2: a per-lane path limit never hides a valid banner (63 paths before the match, a link, two refs)', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-approval-limit-'));
  try {
    const nodes: GraphNode[] = [];
    for (let j = 0; j < 63; j++) {
      const p = join(dir, `pre${j}.md`);
      writeFileSync(p, '# x\n');
      nodes.push({...planNode, node: `p${j}`, ref: p});
    }
    const plan = join(dir, 'plan.md');
    writeFileSync(plan, '# plan\n');
    symlinkSync(plan, join(dir, 'plan-link.md'));
    const plan2 = join(dir, 'plan2.md');
    writeFileSync(plan2, '# plan 2\n');
    // the matching file comes after 63 distinct paths, and only as a link to the plan
    const one: Lane = {...lane, lane: 'lim1', root: dir, nodes: [...nodes, {...planNode, node: 'plan', ref: join(dir, 'plan-link.md')}], questions: [{...approval, ref: plan}]};
    // two approval refs on one lane, both files after the 63 paths
    const two: Lane = {...lane, lane: 'lim2', root: dir,
      nodes: [...nodes, {...planNode, node: 'plan', ref: plan}, {...planNode, node: 'plan2', ref: plan2}],
      questions: [{...approval, id: 7, node: 'approve', ref: plan}, {...approval, id: 8, node: 'approve2', ref: plan2}]};
    const map = resolveRealPaths({...FIXTURE, lanes: [one, two]});
    assert.equal(approvalBanners(one, map).length, 1, 'the link after 63 paths matches');
    assert.equal(approvalBanners(two, map).length, 2, 'both refs keep their banners');
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('audit: an option answer is recorded in the addressed map as "option <label>"; a typed answer as answered', async () => {
  const {addressedHow} = await import('../src/model/addressed.js');
  const c = ctxOf([lane])(INITIAL);
  const idx = c.rows.findIndex((r) => r.kind === 'choices');
  const [, e] = update(INITIAL, {type: 'click', line: idx, col: 19}, c);
  assert.ok(e && e.type === 'sendAnswer');
  assert.equal(addressedHow(e!), 'option Approve');
  assert.equal(addressedHow({type: 'sendAnswer', lane, ref: {kind: 'question', id: 7}, title: 'Approve plan', text: 'Approve'}), 'answered');
});
