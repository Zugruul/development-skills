// The Reason of the next move card (model/reason.ts): every kind of card has one, in plain words and at most
// 3 sentences; its link (source/reason-links.ts) names only a file or a folder that exists; a narrow or a
// short card cuts the Reason, never a button, the counter or the also: line.
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {splitWidth} from '../src/model/layout.js';
import {moveButtons, moves, type Move} from '../src/model/next-move.js';
import {fitButtons} from '../src/model/next-move-cells.js';
import {answerLines} from '../src/model/popup-lines.js';
import {reasonOf, type ReasonLink} from '../src/model/reason.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import type {GraphNode, Lane, OrchestratorNeed, PullRequest, Question, ViewSnapshot} from '../src/model/types.js';
import {realEffects} from '../src/source/effects.js';
import {fileUrl, resolveReasonLinks} from '../src/source/reason-links.js';
import {contextFor} from '../src/state/context.js';
import {INITIAL as START, update} from '../src/state/hit.js';
// the card starts folded (collapsed-default.test.tsx); these tests read it open
const INITIAL = {...START};
import {NextMove} from '../src/ui/NextMove.js';
import {livePane} from './live-pane.js';

const base = FIXTURE.lanes.find((l) => l.lane === 'rate-limit') as Lane;
const ROOT = '/work/example-app';
const mk = (name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane => ({
  ...base, lane: name, root: ROOT, section, questions: [], asks: [], question: '', question_live: false, attention: [], recent: [],
  prs: [], nodes: [], goal: null, state_since: '2026-11-30T12:00:00Z', closed: null, ...extra,
});
const node = (name: string, status: GraphNode['status'], ref = ''): GraphNode => ({...(base.nodes[0] as GraphNode), node: name, status, ref});
const q = (extra: Partial<Question> = {}): Question => ({id: 7, node: 'plan', kind: 'decision', asked_at: null, title: 'Keep the key', text: 'Keep the idempotency key for 24 h or 7 days?', ...extra});
const pr = (extra: Partial<PullRequest> = {}): PullRequest => ({number: 820, url: 'https://github.com/example/app/pull/820', state: 'OPEN', isDraft: false, reviewDecision: '', mergedAt: null, checks: null, ...extra});
const need = (extra: Partial<OrchestratorNeed> = {}): OrchestratorNeed => ({session: 'graph', id: 1, title: 'Reload', text: 'Reload the plugins', prompts: [], ...extra});
const snapOf = (lanes: Lane[], needs: OrchestratorNeed[] = []): ViewSnapshot => ({...FIXTURE, needs, lanes});
const one = (snap: ViewSnapshot): Move => moves(snap, '')[0] as Move;
const att = (...attention: string[]): ViewSnapshot => snapOf([mk('a', 'needs', {attention})]);
const ctxOf = (snap: ViewSnapshot, columns: number, paneRows: number, links?: ReadonlyMap<string, ReasonLink>) =>
  contextFor(INITIAL, {snap, lanes: new Map(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows, listWidth: splitWidth(columns).list, rowsFor: createRowsCache(), ...(links ? {links} : {})});
const textOf = (c: ReturnType<typeof ctxOf>): string[] => c.card.lines.map((l) => l.map((s) => s.text).join(''));

const KINDS: readonly (readonly [string, ViewSnapshot, string])[] = [
  ['approval', snapOf([mk('a', 'needs', {questions: [q({purpose: 'plan-approval', approval_ok: true, ref: '/p/plan.md', text: 'Approve the plan /work/plans/card.md?', options: ['Approve']})]})]), 'Approve the plan card.md?'],
  ['question', snapOf([mk('a', 'needs', {questions: [q()]})]), 'Keep the idempotency key for 24 h or 7 days?'],
  ['live', snapOf([mk('a', 'needs', {asks: [{node: 'impl', agent: 'claude-a-impl', text: 'NEED DECISION: Which port, 4747 or 4748?', gen: 'g'}]})]), 'Which port, 4747 or 4748?'],
  ['ui', snapOf([mk('a', 'needs', {ui_asks: [{id: 'card', title: 'Card layout', url: 'http://127.0.0.1:4747/', created: 1}]})]), 'Card layout waits for your choice. Open the decision hub and pick an option.'],
  ['need-prompt', snapOf([], [need({prompts: ['/reload-plugins']})]), 'Reload the plugins. A prompt is ready for you to send.'],
  ['need', snapOf([], [need()]), 'Reload the plugins. You can start it or dismiss it.'],
  ['need-group', snapOf([], [need({group: true, prompts: ['a', 'b']})]), 'Reload the plugins. 2 items wait for you.'],
  ['needs-lane', snapOf([mk('a', 'needs', {nodes: [node('impl', 'blocked')]})]), 'The impl step is blocked. It waits for you.'],
  ['failed', snapOf([mk('a', 'working', {nodes: [node('tests', 'failed')]})]), 'The tests step failed. Nobody works on it. Press fix to hand it to the orchestrator.'],
  ['failed', snapOf([mk('a', 'working', {prs: [pr({checks: 'fail'})]})]), 'Pull request #820 has failed checks. Nobody works on it. Press fix to hand it to the orchestrator.'],
  ['landable', snapOf([mk('a', 'landable', {next_step: {station: 'merge', kind: 'post', waits_for: 'you: auto-merge is off'}})]), 'The work is finished. Auto-merge is off. You must approve the merge.'],
  ['landable', snapOf([mk('a', 'landable', {next_step: null, waiting_merge: ''})]), 'The work is finished, but the next step is not recorded. Nobody works on it. Press fix to hand it to the orchestrator.'],
  ['merged', snapOf([mk('a', 'merged', {finish: {by: 'user', why: 'auto-done off'}})]), 'The pull request is merged, but the lane is not marked done. Auto-done is off. You can move it to DONE.'],
  ['done', snapOf([mk('a', 'done', {finish: {by: 'user', why: 'auto-close on (session), but waits since 3h: the engine did not finish it'}})]), 'The work is done, but the lane is not closed. The engine did not finish it in 3h. You can move it to CLOSED.'],
];

test('every kind of card: the line under the head starts with Reason:, at most 3 sentences', () => {
  assert.deepEqual([...new Set(KINDS.map(([k]) => k))].length, 12, 'every move kind');
  for (const [kind, snap, want] of KINDS) {
    const m = one(snap);
    assert.equal(m.kind, kind);
    assert.equal(reasonOf(m).text, want);
    assert.ok(want.split(/(?<=[.!?])\s/).length <= 3, want);
    const lines = textOf(ctxOf(snap, 100, 40));
    assert.match(lines[0] ?? '', /^▌ (NEEDS YOU|NEXT) /);
    // a question or a need has its number on the line under the head (moveId), then the Reason
    const r = /^▌ +#\d+$/.test(lines[1] ?? '') ? 2 : 1;
    assert.match(lines[r] ?? '', /^▌ Reason: \S/, kind);
  }
});

test('the engine lines become plain words, the most important cause first; no cause is made up', () => {
  const says = (...a: string[]): string => reasonOf(one(att(...a))).text;
  const manual = (what: string, who = 'the orchestrator acts'): string => `‼ needs manual intervention: ${what} unhandled after two reminders; ${who}`;
  assert.equal(says('stuck: 2 rounds, 30h 5m in flight; last cause: none recorded; waits on: no node runs'), 'The work went back 2 times and is not finished. Nobody works on it. Press start to hand it to the orchestrator.');
  assert.equal(says('stuck: 0 rounds, 30h 5m in flight; last cause: none recorded; waits on: no node runs'), 'The work is not finished after 30h 5m. Nobody works on it. Press start to hand it to the orchestrator.');
  assert.equal(says('stuck: 5 rounds; last cause: tests failed abc1234; do: ask review for one full sweep', 'impl: claude-a-impl is blocked, waiting for approval (Bash(ls /etc/x))'),
    "The impl step waits for an approval on its agent's screen. You must open the agent and answer it.", 'what waits for the user comes first');
  assert.equal(says('impl: agent claude-a-impl is gone', manual('impl gone')), 'The impl step has no running agent. Nobody works on it. Press start to hand it to the orchestrator.');
  assert.equal(says('tests finished EXIT=1 but was never recorded: gate.sh --collect'), 'The tests step failed, but its result is not recorded yet. Nobody works on it. Press start to hand it to the orchestrator.');
  assert.equal(says(manual('review finished-changes')), 'The review step asked for changes, but its result is not recorded yet. Nobody works on it. Press start to hand it to the orchestrator.');
  assert.equal(says(manual('plan awaiting-user', 'you act')), 'The plan step has a question that is not answered. You must act.');
  assert.equal(says(), 'This lane needs you, but no cause is recorded. Open the lane to see its state.');
});

test('the link: a file, a folder and a missing path; the URL on Linux and macOS, on WSL and on Windows', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel reason #1-'));
  try {
    const file = join(dir, 'report.md');
    writeFileSync(file, '# report\n');
    mkdirSync(join(dir, 'shots'));
    const ask = (text: string): ViewSnapshot => snapOf([mk('a', 'needs', {asks: [{node: 'sheet', agent: 'x', text, gen: 'g'}]})]);
    const label = (snap: ViewSnapshot) => ctxOf(snap, 100, 40, resolveReasonLinks(snap, new Map(), () => '')).card.lines.flat().find((s) => s.link);
    const report = label(ask(file));
    assert.deepEqual([report?.text, report?.intent], ['open report', {type: 'openFiles', paths: [file]}]);
    assert.match(report?.link ?? '', /^file:\/\/\/.*panel%20reason%20%231-.*\/report\.md$/, 'spaces and # are escaped');
    assert.equal(label(ask(join(dir, 'gone.md'))), undefined, 'a missing file: no link');
    const plan = snapOf([mk('a', 'needs', {questions: [q({purpose: 'plan-approval', approval_ok: true, ref: file, options: ['Approve']})]})]);
    assert.equal(label(plan)?.text, 'open plan');
    const folder = label(snapOf([mk('a', 'needs', {questions: [q({ref: join(dir, 'shots')})]})]));
    assert.deepEqual([folder?.text, folder?.intent], ['open folder', {type: 'openFiles', paths: [join(dir, 'shots')]}]);
    // a file that a system could run, or a folder that may be a package: the terminal gets no link of its own
    // (it would open it past open-files.sh); the click stays, and open-files.sh decides
    for (const name of ['run.bat', 'tool', 'a.desktop', 'code.js']) {
      writeFileSync(join(dir, name), 'x\n');
      const snap = snapOf([mk('a', 'needs', {questions: [q({ref: join(dir, name)})]})]);
      const seg = ctxOf(snap, 100, 40, resolveReasonLinks(snap, new Map(), () => '')).card.lines.flat().find((s) => s.text === 'open file');
      assert.deepEqual([seg?.link, seg?.intent], [undefined, {type: 'openFiles', paths: [join(dir, name)]}], name);
    }
    mkdirSync(join(dir, 'x.app'));
    assert.equal(resolveReasonLinks(snapOf([mk('a', 'needs', {questions: [q({ref: join(dir, 'x.app')})]})]), new Map(), () => '').get(join(dir, 'x.app'))?.url, '');
    // WSL: the Windows form, asked once per path
    let calls = 0;
    const win = (): string => { calls++; return 'F:\\work\\my report.md'; };
    const first = resolveReasonLinks(ask(file), new Map(), win);
    assert.equal(first.get(file)?.url, 'file:///F:/work/my%20report.md');
    resolveReasonLinks(ask(file), first, win);
    assert.equal(calls, 1);
    assert.equal(fileUrl('/home/u/a.md', '\\\\wsl.localhost\\Ubuntu\\home\\u\\a.md'), 'file://wsl.localhost/Ubuntu/home/u/a.md');
    assert.equal(fileUrl('/Users/u/a b.md', ''), 'file:///Users/u/a%20b.md');
    assert.equal(fileUrl('C:\\work\\a.md', ''), 'file:///C:/work/a.md');
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('the terminal link judges the file itself: a symbolic link to a program or a package, and a package folder, give none', () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-reason-link-'));
  try {
    const at = (name: string): string => join(dir, name);
    writeFileSync(at('run.command'), 'x');
    writeFileSync(at('real.md'), '# x\n');
    for (const d of ['x.app', 'plain', 'bundle']) mkdirSync(at(d));
    mkdirSync(join(at('bundle'), 'Contents'));
    symlinkSync(at('run.command'), at('report.md'));
    symlinkSync(at('x.app'), at('shots'));
    symlinkSync(at('real.md'), at('other.md'));
    const url = (name: string): string | undefined => {
      const snap = snapOf([mk('a', 'needs', {questions: [q({ref: at(name)})]})]);
      return resolveReasonLinks(snap, new Map(), () => '').get(at(name))?.url;
    };
    for (const name of ['report.md', 'shots', 'bundle']) assert.equal(url(name), '', `${name}: a click opens it, the terminal does not`);
    for (const name of ['other.md', 'real.md', 'plain']) assert.match(url(name) ?? '', /^file:/, name);
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('only a file reference is a link: never a URL, a commit id or a network path', () => {
  for (const ref of ['https://example.com/a/b.md', 'javascript:alert/1.md', 'abc1234', '//host/share/a.md', '\\\\host\\share\\a.md']) {
    assert.deepEqual(reasonOf(one(snapOf([mk('a', 'needs', {questions: [q({ref})]})]))).refs, [], ref);
  }
  assert.deepEqual(reasonOf(one(snapOf([mk('a', 'needs', {questions: [q({ref: 'docs/plan.md'})]})]))).refs, [`${ROOT}/docs/plan.md`]);
});

test('a click on the link goes through open-files.sh, also for a folder; the terminal link is an OSC 8 file link', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-reason-'));
  try {
    const snap = snapOf([mk('a', 'needs', {questions: [q({ref: dir})]})]);
    const ctx = ctxOf(snap, 100, 40, resolveReasonLinks(snap, new Map(), () => ''));
    const line = ctx.card.lines.findIndex((l) => l.some((s) => s.link));
    const segs = ctx.card.lines[line] ?? [];
    const col = segs.slice(0, segs.findIndex((s) => s.link)).reduce((n, s) => n + s.text.length, 0);
    const [, effect] = update(INITIAL, {type: 'click', line: ctx.card.top + line, col}, ctx);
    assert.deepEqual(effect, {type: 'openFiles', paths: [dir]});
    // the panel's browser opener is never reached: open-files.sh gets the path, and its refusal is the message
    writeFileSync(join(dir, 'open-files.sh'), 'echo "NOT OPENED $3: $1 $2 refused"; exit 1\n');
    const fx = realEffects({scriptsDir: dir, sessionDir: dir, env: {...process.env, ...livePane(dir), GRAPH_BROWSER: 'true'}});
    assert.equal((await fx.run({type: 'openFiles', paths: [dir]})).message, `could not open ${dir}: open -- refused`);
    assert.match((await fx.run({type: 'openUrl', url: dir})).message, /not a regular file/);
    const app = render(<NextMove lines={ctx.card.lines} />);
    assert.ok((app.lastFrame() ?? '').includes(`\x1b]8;;file://${dir}\x07`), JSON.stringify(app.lastFrame()));
    app.unmount();
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('narrow or short: the Reason wraps, then is cut with …; the link, the buttons, the counter and the also: line stay', () => {
  const ref = `${ROOT}/plan.md`;
  const long = `${'Keep the idempotency key for 24 h or for 7 days, and who deletes it? '.repeat(8)}`;
  const snap = snapOf([mk('a', 'needs', {questions: [q({ref, text: long})]}), mk('b', 'needs', {questions: [q()]})]);
  const links = new Map([[ref, {url: `file://${ref}`, folder: false}]]);
  for (const [columns, paneRows, reason] of [[100, 40, 5], [100, 22, 2], [44, 22, 2], [44, 30, 3], [44, 60, 6]] as const) {
    const ctx = ctxOf(snap, columns, paneRows, links);
    const lines = textOf(ctx);
    const at = `${columns}x${paneRows}:\n${lines.join('\n')}`;
    assert.equal(lines.length, 2 + reason + 1 + 1, at);
    assert.equal(ctx.card.rows, lines.length);
    assert.equal(ctx.layout.listTop, 2 + lines.length, 'the list starts under the card');
    assert.ok(lines.every((l) => l.length <= columns - 2), at);
    assert.match(lines[0] ?? '', /1 of 2 \[‹\]\[›\]$/, at);
    assert.match(lines[1] ?? '', /^▌ Reason: .* +#\d+$/, `the Reason beside the question's number: ${at}`);
    assert.match(lines[reason] ?? '', /open file$/, at);
    assert.match(lines.slice(1, reason + 1).join(' '), /…/, at);
    assert.match(lines[reason + 1] ?? '', /\[answer\] \[start\]/, at);
    assert.match(lines[reason + 2] ?? '', /^▌ also: b/, at);
  }
  const short = textOf(ctxOf(snap, 60, 15, links));
  assert.equal(short.length, 1);
  assert.match(short[0] ?? '', /^▶ needs you: a · Keep the .*… +\[answer\] \[›\]$/);
});

test('a live ask whose ask is only its report: plain words, also in the words of the view', () => {
  for (const text of ['/p/report.md', 'a question, written in /p/report.md']) {
    const r = reasonOf(one(snapOf([mk('a', 'needs', {asks: [{node: 'sheet', agent: 'x', text, gen: 'g'}]})])));
    assert.equal(r.text, 'The sheet step has a question, but gave only a file. The orchestrator writes the question in words.', text);
    assert.deepEqual([r.refs, r.label], [['/p/report.md'], 'open report']);
  }
});

test('a live ask in words: the question itself, several asks numbered, the report only a link; the answer window shows it all', () => {
  const files = [{path: '/p/report.md', kind: 'file' as const}];
  const one1 = snapOf([mk('a', 'needs', {asks: [{node: 'sheet', agent: 'x', text: 'NEED DECISION: Keep the old flag?', gen: 'g', files}]})]);
  assert.equal(reasonOf(one(one1)).text, 'Keep the old flag?');
  const text = '(1) NEED DECISION: Keep the old flag? (2) NEED LIMIT: May the run take 2 h? (3) Which port?';
  const lane = mk('a', 'needs', {asks: [{node: 'sheet', agent: 'x', text, gen: 'g', files}]});
  assert.equal(reasonOf(one(snapOf([lane]))).text, '(1) Keep the old flag? (2) May the run take 2 h? (3) Which port?');
  for (const width of [30, 90]) {
    const lines = answerLines(lane, {kind: 'live', node: 'sheet', agent: 'x', gen: 'g'}, width).map((l) => l.map((s) => s.text).join(''));
    const all = lines.join(' ').replace(/\s+/g, ' ');
    assert.ok(all.includes(text), all);
    assert.ok(all.indexOf('report.md') > all.indexOf('Which port?'), 'the file is under the question');
  }
});

test('a live ask that waits on a hub card: the card title is the question, [O open decision] opens its decision page, the report stays the link', () => {
  const card = {id: 'prefs-r1', title: 'Pick the card style', url: 'http://127.0.0.1:4747', created: 1};
  for (const text of ['/p/report.md', 'NEED DECISION: pick on http://127.0.0.1:4747/decision/prefs-r1']) {
    const snap = snapOf([mk('a', 'needs', {asks: [{node: 'prefs', agent: 'x', text, gen: 'g', files: [{path: '/p/report.md', kind: 'file'}]}], ui_asks: [card]})]);
    const m = moves(snap, '').find((x) => x.kind === 'live') as Move;
    const r = reasonOf(m);
    assert.equal(r.text, 'The prefs step waits for your choice: Pick the card style. Open the decision, pick an option and send it.', text);
    assert.doesNotMatch(r.text, /question is in its report/);
    const buttons = moveButtons(m, {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map()});
    assert.ok(buttons.some((b) => b.act === 'files' && /open decision/.test(b.text)), text);
    const [, effect] = update(INITIAL, {type: 'card', move: m.ref, act: 'files'}, ctxOf(snap, 100, 40));
    assert.deepEqual(effect, {type: 'openUrl', url: 'http://127.0.0.1:4747/decision/prefs-r1'}, text);
  }
  // the report is the Reason's second file: the link under the question
  const only = reasonOf(moves(snapOf([mk('a', 'needs', {asks: [{node: 'prefs', agent: 'x', text: '/p/report.md', gen: 'g'}], ui_asks: [card]})]), '').find((x) => x.kind === 'live') as Move);
  assert.deepEqual([only.refs, only.label], [['/p/report.md'], 'open report']);
  // an ask with its own question and no card link keeps its words
  const own = reasonOf(one(snapOf([mk('a', 'needs', {asks: [{node: 'impl', agent: 'x', text: 'Which port, 4747 or 4748?', gen: 'g'}], ui_asks: [card]})])));
  assert.equal(own.text, 'Which port, 4747 or 4748?');
});

test('a question with options: each option on the Reason, the recommended one marked, or no recommendation', () => {
  const r = reasonOf(one(snapOf([mk('a', 'needs', {questions: [q({options: ['24 hours (Recommended)', '7 days']})]})])));
  assert.equal(r.text, 'Keep the idempotency key for 24 h or 7 days? Options: A. 24 hours (recommended); B. 7 days. Recommended: A.');
  const none = reasonOf(one(snapOf([mk('a', 'needs', {questions: [q({options: ['24 hours', '7 days']})]})])));
  assert.equal(none.text, 'Keep the idempotency key for 24 h or 7 days? Options: A. 24 hours; B. 7 days. No recommendation.');
});

test('the link and an [open] button of one file: shown once, as the button; the link is back when the button has no room', () => {
  const ref = `${ROOT}/report.md`;
  const links = new Map([[ref, {url: `file://${ref}`, folder: false}]]);
  const of = (files: Question['files']): ViewSnapshot => snapOf([mk('a', 'needs', {questions: [q({ref, files: files ?? []})]})]);
  const card = (files: Question['files'], columns = 100): {text: string; link: boolean; rows: number; lines: number} => {
    const c = ctxOf(of(files), columns, 40, links);
    return {text: textOf(c).join('\n'), link: c.card.lines.flat().some((s) => s.link), rows: c.card.rows, lines: c.card.lines.length};
  };
  const same = card([{path: ref, kind: 'file'}]);
  assert.match(same.text, /\[open\]/);
  assert.equal(same.link, false, same.text);
  assert.equal(card([{path: `${ROOT}/a.png`, kind: 'file'}, {path: ref, kind: 'file'}]).link, false, 'a file of the [open files] list');
  const other = card([{path: `${ROOT}/a.png`, kind: 'file'}]);
  assert.ok(other.link && other.text.includes('[open]'), 'another file: both');
  const narrow = card([{path: ref, kind: 'file'}], 14);
  assert.ok(!narrow.text.includes('[open]') && narrow.link, narrow.text);
  for (let columns = 14; columns <= 100; columns++) {
    const c = card([{path: ref, kind: 'file'}], columns);
    assert.equal(c.text.includes('[open]'), !c.link, `${columns}: exactly one of them\n${c.text}`);
    assert.equal(c.rows, c.lines, `${columns}: the rows the list leaves are the rows drawn`);
  }
});

test('narrow: one drop order for [dismiss], an armed [confirm?] and the [open] buttons, on every card with files', () => {
  const files = [{path: '/art/a.png', kind: 'file'}] as const;
  const snaps: readonly (readonly [string, ViewSnapshot, readonly string[]])[] = [
    // [kind, snapshot, the order in which its buttons leave]
    ['question', snapOf([mk('a', 'needs', {questions: [q({files})]})]), ['[dismiss]', '[focus]', '[start]', '[open]', '[answer]']],
    ['approval', snapOf([mk('a', 'needs', {questions: [q({files, purpose: 'plan-approval', approval_ok: true, options: ['Yes', 'No']})]})]), ['[dismiss]', '[start]', '[answer]', '[open]']],
    ['live', snapOf([mk('a', 'needs', {asks: [{node: 'impl', agent: 'x', text: 'Which?', gen: 'g', files}]})]), ['[dismiss]', '[start]', '[focus]', '[open]', '[answer]']],
    ['need', snapOf([], [need({files})]), ['[dismiss]', '[open]', '[start]']],
    ['need-prompt', snapOf([], [need({files, prompts: ['/x']})]), ['[dismiss]', '[open]', '[send]']],
  ];
  for (const [kind, snap, order] of snaps) {
    const m = one(snap);
    assert.equal(m.kind, kind);
    for (const armed of [undefined, 'dismiss'] as const) {
      const buttons = moveButtons(m, {row: undefined, pending: new Map(), outcomes: new Map(), real: new Map(), armed});
      const left: string[] = [];
      let had = buttons.map((b) => b.text);
      for (let w = 120; w >= 0; w--) {
        const now = fitButtons(buttons, w).map((x) => x.text);
        left.push(...had.filter((t) => !now.includes(t)).reverse());
        had = now;
        assert.ok(now.every((t) => buttons.some((b) => b.text === t)), 'a label is never shortened');
      }
      const options = buttons.filter((b) => b.option !== undefined).map((b) => b.text);
      assert.deepEqual(left, armed ? order.filter((t) => t !== '[dismiss]') : order, `${kind} ${armed ?? ''}`);
      assert.deepEqual([...had].sort(), [...options, ...(armed ? ['[confirm?]'] : [])].sort(), 'an option and an armed [confirm?] never leave');
    }
  }
});
