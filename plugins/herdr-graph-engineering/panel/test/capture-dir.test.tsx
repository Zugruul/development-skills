// `npm run capture` writes to a temporary folder unless asked for the worktree.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {captureDir} from './capture-dir.js';

const CWD = '/work/lane-x/plugins/herdr-graph-engineering/panel';

test('captures go to $TMPDIR/herdr-graph/captures/<checkout> by default, never into the worktree', () => {
  const dir = captureDir([], {TMPDIR: '/scratch'}, CWD);
  assert.equal(dir, '/scratch/herdr-graph/captures/lane-x');
  assert.ok(!dir.startsWith('/work/'));
});

test('--in-tree writes panel/captures/ for a pull request', () => {
  assert.equal(captureDir(['--in-tree'], {TMPDIR: '/scratch'}, CWD), `${CWD}/captures`);
});

test('CAPTURE_DIR picks the folder, relative to the panel', () => {
  assert.equal(captureDir([], {CAPTURE_DIR: '/out/caps'}, CWD), '/out/caps');
  assert.equal(captureDir([], {CAPTURE_DIR: 'captures'}, CWD), `${CWD}/captures`);
});
