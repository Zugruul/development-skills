// Alerts: problems the user must see, in their own footer lines.
import assert from 'node:assert/strict';
import {mkdtempSync, renameSync, rmSync, unlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {alertLines, alertsFor} from '../src/model/alerts.js';
import {FIXTURE} from '../src/model/fixture.js';
import {buildRows} from '../src/model/rows.js';
import {mockEffects} from '../src/source/effects.js';
import {FileSource} from '../src/source/file-source.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {Footer} from '../src/ui/Footer.js';
import {messageLines} from '../src/model/derive.js';
import {footerRows, messageRowsOf} from '../src/state/context.js';
import {EVENT_LIMIT} from './budget.js';

const OPT = {flipped: new Set<string>(), allClosed: false, filter: '', width: 60};
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\[[0-9;]*m/g, '');
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

/** Polls the frame until `re` matches (or not); fails after `ms`. */
async function until(frame: () => string | undefined, re: RegExp, present: boolean, ms: number, why: string): Promise<string> {
  const end = Date.now() + ms;
  for (;;) {
    const f = strip(frame());
    if (re.test(f) === present) return f;
    if (Date.now() > end) assert.fail(`${why}; last frame:\n${f}`);
    await sleep(10);
  }
}

test('alertsFor: file problems first, then needs the filter hides (lanes and orchestrator needs)', () => {
  const snap = {...FIXTURE, problems: ['view missing (last good view kept): /x/view.json']};
  assert.deepEqual(alertsFor(snap, buildRows(snap, OPT)), ['view missing (last good view kept): /x/view.json'], 'no filter: nothing hidden');
  const filtered = alertsFor(snap, buildRows(snap, {...OPT, filter: 'rate'}));
  assert.deepEqual(filtered, ['view missing (last good view kept): /x/view.json', '3 that need you hidden by the filter (Esc clears it)']);
});

test('alertsFor: NEEDS YOU folded hides nothing with no filter; under a filter it still counts what the card does not hold', () => {
  const folded = {...OPT, needsOpen: false};
  assert.deepEqual(alertsFor(FIXTURE, buildRows(FIXTURE, folded), ''), [], 'folded, no filter: the card holds every item');
  const rows = buildRows(FIXTURE, {...folded, filter: 'checkout'});
  assert.ok(rows.some((r) => r.kind === 'header' && r.needs === 'folded'), 'the section is folded');
  assert.deepEqual(alertsFor(FIXTURE, rows, 'checkout'), ['2 that need you hidden by the filter (Esc clears it)'],
    'the other NEEDS YOU lane and the orchestrator need: neither the card nor the list shows them');
  assert.deepEqual(alertsFor(FIXTURE, buildRows(FIXTURE, {...OPT, filter: 'checkout'}), 'checkout'), ['2 that need you hidden by the filter (Esc clears it)'], 'the same count open');
});

test('alertLines folds more than three alerts into "+ n more problems"', () => {
  assert.deepEqual(alertLines(['a', 'b', 'c', 'd', 'e']), ['a', 'b', '+ 3 more problems']);
  assert.deepEqual(alertLines(['a']), ['a']);
});

test('mounted: an action message never hides a missing view; the warning clears on recovery', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'panel-ink-alert-'));
  const writeView = (lanes: unknown): void => {
    writeFileSync(join(dir, 'view.json.tmp'), JSON.stringify(lanes));
    renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
  };
  try {
    writeView(FIXTURE.lanes);
    const source = new FileSource([dir], {debounceMs: 20, pollMs: 100, watch: true});
    const app = render(<App source={source} effects={mockEffects} size={{columns: 90, rows: 30}} mouse={false} />);
    app.stdin.write('r');
    await until(app.lastFrame, /mock: ghfacts\.sh request/, true, 1000, 'the refresh message shows');
    unlinkSync(join(dir, 'view.json'));
    const f = await until(app.lastFrame, /missing \(last good view kept\)/, true, EVENT_LIMIT, 'the missing-view warning shows');
    assert.match(f, /mock: ghfacts\.sh request/, 'the old action message is still there, on its own line');
    assert.match(f, /checkout-retry/, 'the last good lanes stay');
    writeView(FIXTURE.lanes);
    await until(app.lastFrame, /missing \(last good view kept\)/, false, EVENT_LIMIT, 'the warning clears once a valid view returns');
    app.unmount();
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
});

test('mounted: a filter that hides lanes that need you says so, and stays shown after an action message', async () => {
  const app = render(<App source={new MockSource(FIXTURE)} effects={mockEffects} size={{columns: 90, rows: 30}} mouse={false} />);
  for (const k of ['/', 'r', 'a', 't', 'e', '\r', 'j', 'o']) { app.stdin.write(k); await sleep(5); }
  const f = await until(app.lastFrame, /mock: open/, true, 1000, 'the open message shows');
  assert.match(f, /3 that need you hidden by the filter/, 'the hidden needs alert stays');
  assert.match(f, /filter: rate/, 'the status line still names the active filter');
  app.unmount();
});

test('mounted: the help popup in a short pane leaves the footer and its alerts visible', async () => {
  const snap = {...FIXTURE, problems: ['view missing (last good view kept): /x/view.json']};
  const app = render(<App source={new MockSource(snap)} effects={mockEffects} size={{columns: 80, rows: 16}} mouse={false} />);
  app.stdin.write('?');
  const f = await until(app.lastFrame, /Keys/, true, 1000, 'the help popup opened');
  const lines = f.split('\n');
  assert.match(lines.at(-1) ?? '', /need you/, 'the status line is the last line');
  assert.ok(lines.some((l) => /! .*missing \(last good view kept\)/.test(l)), 'the alert line is not covered');
  assert.match(f, /lines 1–\d+ of \d+/, 'the help list scrolls and says how many lines it has');
  app.unmount();
});

test('a long message (why a prompt was not sent) wraps to as many lines as it needs and is never cut', () => {
  const why = 'could not reach impl (exit 1): herdr agent prompt failed because the pane is gone; not sent again; ask in its chat';
  const m = messageLines(why, 40);
  assert.equal(m.join(' '), why, 'every word shows');
  assert.ok(m.length > 1 && m.every((l) => l.length <= 40));
  assert.deepEqual(messageLines('short', 40), ['short'], 'a short message keeps one row');
  const long = why.repeat(3);
  const lm = messageLines(long, 40);
  assert.ok(lm.length > 3, 'no line limit');
  assert.equal(lm.join(' ').replace(/\s+/g, ''), long.replace(/\s+/g, ''), 'no character is dropped');
  assert.ok(lm.every((l) => !l.endsWith('…')), 'no ellipsis');
  assert.equal(messageRowsOf({message: long, filterEditing: false}, 40), lm.length);
  assert.equal(messageRowsOf({message: why, filterEditing: true}, 40), 1, 'the filter editor keeps one row');
  assert.equal(footerRows([], lm.length), 2 + lm.length, 'the list gives the footer the rows of the message');
  const f = render(<Footer width={40} message={long} messageRows={lm.length} filter="" filterEditing={false} writtenAt="" facts="" needs={0} alerts={[]} more={false} layoutMs={null} />);
  const frame = strip(f.lastFrame());
  for (const l of lm) assert.ok(frame.includes(l), `the frame shows "${l}"`);
  assert.match(frame, /ask in its chat\s*\n[^\n]*$/, 'the last words show, right above the status line');
  assert.doesNotMatch(frame, /! all/, 'a message alone never says "! all"');
  f.unmount();
});

test('the AFK busy message at a narrow width shows its last words (the action), never a cut', () => {
  const afk = 'not sent: orchestrator busy (AFK); press [send] when it is idle';
  assert.ok(afk.length <= 80, 'a panel message stays short');
  const m = messageLines(afk, 30);
  const f = render(<Footer width={30} message={afk} messageRows={m.length} filter="" filterEditing={false} writtenAt="" facts="" needs={0} alerts={[]} more={false} layoutMs={null} />);
  const frame = strip(f.lastFrame());
  assert.match(frame, /when it is\s+idle/, 'the action at the end shows, wrapped');
  assert.doesNotMatch(frame.split('\n').slice(0, -1).join('\n'), /…/, 'the message lines cut nothing (the status line is the last line)');
  f.unmount();
});
