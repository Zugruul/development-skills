// Phase GP: the model and state code reach Node only through the platform interface (src/platform/).
// The Node platform (today's calls) and the mod platform (pure JS, for the Herdr app mod) must give the
// same bytes for every message the panel sends and the same path results.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync, realpathSync} from 'node:fs';
import * as nodePath from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {bigFixture, FIXTURE} from '../src/model/fixture.js';
import {closedMessage, snapshotHash, snapshotLines, sortBytes, type ClosedRequest} from '../src/model/closed-message.js';
import {openRequests} from '../src/model/requests.js';
import {startMessage, type StartItem} from '../src/model/start-message.js';
import type {Lane} from '../src/model/types.js';
import {platform, usePlatform} from '../src/platform/index.js';
import {modPlatform} from '../src/platform/mod.js';
import {nodePlatform} from '../src/platform/node.js';
import type {Platform} from '../src/platform/types.js';

// the plugin's fixture, also from the scratch copy of tests/section-panel-ink.sh (its node_modules is a link)
const SNAP_DIR = fileURLToPath(new URL('../../tests/fixtures/closed-snapshot/', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`));
const MOD = modPlatform({timer: (ms, fn) => { setTimeout(fn, ms); }, props: {HERDR_TAB_ID: 'w1:t2'}});

/** Runs fn with the platform p, then puts the one before back. */
function withPlatform<T>(p: Platform, fn: () => T): T {
  const was = platform();
  usePlatform(p);
  try { return fn(); } finally { usePlatform(was); }
}

/** fn's result under the Node platform and under the mod platform. */
const both = <T,>(fn: () => T): [T, T] => [withPlatform(nodePlatform, fn), withPlatform(MOD, fn)];

const TEXTS = ['', 'a', 'plain words', 'ä ö ü ß', '日本語のテキスト', 'emoji 👍🏽 and 🧪', 'lone \ud800 high', 'lone \udc00 low', 'end high \ud83d', '\u0000\u007f\u0080\u07ff\u0800\uffff', 'x'.repeat(5000), '漢'.repeat(3000)];

test('platform: the Ink entry and the tests run with the Node platform', () => {
  assert.equal(platform(), nodePlatform);
});

test('platform: utf8Bytes gives Buffer.byteLength on both platforms', () => {
  for (const t of TEXTS) {
    assert.equal(nodePlatform.utf8Bytes(t), Buffer.byteLength(t, 'utf8'), JSON.stringify(t.slice(0, 20)));
    assert.equal(MOD.utf8Bytes(t), Buffer.byteLength(t, 'utf8'), JSON.stringify(t.slice(0, 20)));
  }
});

test('platform: sha256Hex gives the node:crypto digest of the UTF-8 bytes on both platforms', () => {
  for (const t of [...TEXTS, 'a'.repeat(55), 'a'.repeat(56), 'a'.repeat(63), 'a'.repeat(64), 'a'.repeat(65)]) {
    const want = createHash('sha256').update(t, 'utf8').digest('hex');
    assert.equal(nodePlatform.sha256Hex(t), want, JSON.stringify(t.slice(0, 20)));
    assert.equal(MOD.sha256Hex(t), want, JSON.stringify(t.slice(0, 20)));
  }
});

test('platform: sortBytes sorts as Buffer.compare of the UTF-8 bytes (LC_ALL=C sort)', () => {
  const lines = [...TEXTS, 'Beta', 'beta', 'alpha', '\uffff', '\ud83d\ude00', '\ue000', 'a\ud800', 'a\uffff', 'a'];
  const want = [...lines].sort((a, b) => Buffer.compare(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8')));
  assert.deepEqual(sortBytes(lines), want);
});

test('platform: the snapshot hash of the shared fixture (lane.sh clear-closed) is the same on both platforms', () => {
  const lines = readFileSync(`${SNAP_DIR}lines.txt`, 'utf8').split('\n').filter(Boolean);
  const want = readFileSync(`${SNAP_DIR}hash.txt`, 'utf8').trim();
  const empty = readFileSync(`${SNAP_DIR}empty.txt`, 'utf8').trim();
  assert.deepEqual(both(() => snapshotHash(sortBytes(lines))), [want, want]);
  assert.deepEqual(both(() => snapshotHash([])), [empty, empty]);
});

test('platform: the CLOSED request of every fixture is the same bytes on both platforms (snapshot hash included)', () => {
  const at = '2026-12-07T10:00:00Z';
  const requests: ClosedRequest[] = ['remove-all', 'remove-some', 'configure'];
  for (const snap of [FIXTURE, bigFixture(3)]) {
    const closed = snap.lanes.map((l, i): Lane => ({...l, section: 'closed', close_id: `2026-12-0${(i % 9) + 1}T00:00:00Z-${i}`, root: i % 2 ? '/repos/ä' : l.root}));
    for (const lanes of [snap.lanes, closed]) {
      for (const r of requests) {
        const [n, m] = both(() => closedMessage(r, at, lanes, snap.repos));
        assert.equal(m, n, r);
      }
      const [hn, hm] = both(() => snapshotHash(snapshotLines(lanes)));
      assert.equal(hm, hn);
    }
  }
});

/** Every start item the fixtures give: each open request of each lane, a session need, and long texts that get cut. */
function startItems(): StartItem[] {
  const out: StartItem[] = [];
  const long = `${'長い本文 '.repeat(1500)}\n${'👍🏽'.repeat(900)}`;
  for (const snap of [FIXTURE, bigFixture(2)]) {
    for (const l of snap.lanes) {
      for (const r of openRequests(l)) {
        for (const text of [r.text, long]) {
          if (r.ref.kind === 'question') out.push({kind: 'lane-question', id: r.ref.id, lane: l, title: r.title, text, since: r.since});
          else if (r.ref.kind === 'live') out.push({kind: 'live-ask', id: null, node: r.node, agent: r.agent, gen: r.ref.gen, lane: l, title: r.title, text, since: r.since});
          else out.push({kind: 'lane-needs', id: null, lane: l, title: l.lane, text, since: l.state_since});
        }
      }
      out.push({kind: 'lane-needs', id: null, lane: l, title: l.lane, text: long, since: l.state_since});
      out.push({kind: 'session-need', id: 4, session: 'graph', lane: l, title: 'need', text: `${l.lane} ä ${long}`, since: '2026-11-30T21:40:00Z'});
    }
  }
  out.push({kind: 'session-need', id: 5, session: 'graph', laneName: 'gone', repo: '/repos/ä', title: 'need', text: 'Reload the plugins', since: null});
  return out;
}

test('platform: the start message of every fixture item is the same bytes on both platforms', () => {
  const items = startItems();
  assert.ok(items.length > 20, `items: ${items.length}`);
  for (const item of items) {
    const [n, m] = both(() => startMessage(item, '2026-12-07T10:00:00Z'));
    assert.equal(m, n, `${item.kind} ${item.title}`);
    assert.ok(Buffer.byteLength(n) <= 8192);
  }
});

const POSIX_PATHS = ['', '.', '..', '/', '//', '///', 'a', 'a/', 'a//b', '/a/b/c', '/a/b/c/', '/a/./b/../c', '../a', 'a/../..', '/..', '/a/b/../../..', 'reports/x.md', './x', '//a', '//a/b', '/repos/ä/r.md', '/a/b.tar.gz', 'a/b/'];
const POSIX_JOINS: string[][] = [[], [''], ['', ''], ['/repos/a', 'reports/x.md'], ['/repos/a/', './x'], ['/repos/a', '../b'], ['a', '', 'b'], ['/a', '/b'], ['a', '..', '..'], ['/', '..'], ['/x/y', 'z/'], ['.', '.'], ['/repos/ä', 'r.md']];
const WIN_PATHS = ['C:', 'C:\\', 'C:/', 'c:\\a\\b', 'C:\\a\\b\\', 'C:a\\b', 'C:/a/b', 'C:\\a\\..\\..\\b', '\\\\server\\share', '\\\\server\\share\\', '\\\\server\\share\\a\\b', '\\\\server', '\\a\\b', '\\', 'a\\b', 'a\\..\\..\\b', 'C:\\a\\.\\b\\..\\c', '\\\\wsl$\\Ubuntu\\home\\u\\r.md', 'C:\\Users\\u\\r.tar.gz', 'D:\\x\\\\y'];
const WIN_JOINS: string[][] = [['C:\\repos\\a', 'reports\\x.md'], ['C:\\repos\\a', 'reports/x.md'], ['C:\\repos\\a\\', '..\\b'], ['\\\\server\\share', 'a'], ['\\\\server', 'share', 'a'], ['C:', 'a'], ['C:\\', '..'], ['\\\\wsl$\\Ubuntu\\home', 'r.md'], ['a\\b', '', 'c'], ['D:\\x', '.\\y\\']];

test('platform: the mod path helpers give node:path posix results on POSIX inputs and win32 results on Windows-form inputs', () => {
  for (const p of POSIX_PATHS) {
    assert.equal(MOD.isAbsolute(p), nodePath.posix.isAbsolute(p), `isAbsolute ${p}`);
    assert.equal(MOD.basename(p), nodePath.posix.basename(p), `basename ${p}`);
    assert.equal(MOD.dirname(p), nodePath.posix.dirname(p), `dirname ${p}`);
    assert.equal(MOD.pathJoin(p), nodePath.posix.join(p), `join ${p}`);
  }
  for (const parts of POSIX_JOINS) assert.equal(MOD.pathJoin(...parts), nodePath.posix.join(...parts), `join ${JSON.stringify(parts)}`);
  for (const p of WIN_PATHS) {
    assert.equal(MOD.isAbsolute(p), nodePath.win32.isAbsolute(p), `isAbsolute ${p}`);
    assert.equal(MOD.basename(p), nodePath.win32.basename(p), `basename ${p}`);
    assert.equal(MOD.dirname(p), nodePath.win32.dirname(p), `dirname ${p}`);
    assert.equal(MOD.pathJoin(p), nodePath.win32.join(p), `join ${p}`);
  }
  for (const parts of WIN_JOINS) assert.equal(MOD.pathJoin(...parts), nodePath.win32.join(...parts), `join ${JSON.stringify(parts)}`);
});

test('platform: the Node path helpers are node:path (no change for the Ink panel)', () => {
  for (const p of [...POSIX_PATHS, ...WIN_PATHS]) {
    assert.equal(nodePlatform.isAbsolute(p), nodePath.isAbsolute(p), p);
    assert.equal(nodePlatform.basename(p), nodePath.basename(p), p);
    assert.equal(nodePlatform.dirname(p), nodePath.dirname(p), p);
  }
  for (const parts of [...POSIX_JOINS, ...WIN_JOINS]) assert.equal(nodePlatform.pathJoin(...parts), nodePath.join(...parts), JSON.stringify(parts));
});

test('platform: env reads process.env on Node and the props on the mod', () => {
  assert.equal(nodePlatform.env('PATH'), process.env['PATH']);
  assert.equal(nodePlatform.env('HERDR_GP_NOT_SET_X'), undefined);
  assert.equal(MOD.env('HERDR_TAB_ID'), 'w1:t2');
  assert.equal(MOD.env('PATH'), undefined);
  assert.equal(modPlatform({timer: () => {}}).env('HERDR_TAB_ID'), undefined);
});

test('platform: later runs fn once after ms, through the host timer on the mod', async () => {
  const calls: number[] = [];
  const asked: number[] = [];
  const mod = modPlatform({timer: (ms, fn) => { asked.push(ms); setTimeout(fn, ms); }});
  nodePlatform.later(5, () => calls.push(1));
  mod.later(7, () => calls.push(2));
  assert.deepEqual(calls, []);
  await new Promise((r) => setTimeout(r, 40));
  assert.deepEqual(calls.sort(), [1, 2]);
  assert.deepEqual(asked, [7]);
});
