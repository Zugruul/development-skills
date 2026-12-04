// F16: the panel runs each script in a process group of its own; past its time limit the whole
// group is stopped, so a child of the script (jq, yq, a lane.sh) never outlives it.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {runGroup} from '../src/source/proc.js';

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const alive = (pid: number): boolean => {
  try { process.kill(pid, 0); return true; } catch { return false; }
};

test('a command within its limit: its exit code and output', async () => {
  const r = await runGroup('bash', ['-c', 'echo out; echo err >&2; exit 3'], {timeoutMs: 5000});
  assert.equal(r.code, 3);
  assert.equal(r.timedOut, false);
  assert.equal(r.out, 'out\n');
  assert.equal(r.err, 'err\n');
  assert.match(r.all, /out\n/);
  assert.match(r.all, /err\n/);
});

test('past its limit: the script and its children are stopped', async () => {
  const r = await runGroup('bash', ['-c', 'sleep 30 & echo $!; wait'], {timeoutMs: 400});
  assert.equal(r.timedOut, true);
  const child = Number(r.out.trim());
  assert.ok(child > 0, `the child pid: ${r.out}`);
  await sleep(300);
  assert.equal(alive(child), false, 'the child of the script is gone');
});

test('a command that cannot start: exit 127', async () => {
  const r = await runGroup('/nonexistent/command', [], {timeoutMs: 1000});
  assert.equal(r.code, 127);
});

test('more output than maxBuffer: stopped, an error', async () => {
  const r = await runGroup('bash', ['-c', 'yes | head -c 200000; sleep 30'], {timeoutMs: 10000, maxBuffer: 1000});
  assert.notEqual(r.code, 0);
  assert.equal(r.overflow, true);
});
