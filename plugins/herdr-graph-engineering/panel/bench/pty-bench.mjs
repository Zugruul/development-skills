// Input → terminal output, and view.json change → terminal output, in a real PTY.
// `script` gives the panel a PTY; this process writes its stdin and timestamps
// every chunk of its stdout. A latency is the time from the write (or the mv)
// to the first output byte that answers it.
// Run: node bench/pty-bench.mjs [--rounds N] [--files-only] > bench/results.json
// --files-only skips the input rows (tests/section-panel-ink.sh checks the view.json rows).
import {spawn} from 'node:child_process';
import {mkdtempSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const ROUNDS = Number(process.argv[process.argv.indexOf('--rounds') + 1] || 30);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function startPanel(args) {
  const child = spawn('script', ['-qfc', `stty cols 80 rows 50; exec node dist/panel.mjs ${args}`, '/dev/null'], {stdio: ['pipe', 'pipe', 'inherit']});
  const chunks = []; // [time, text]
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d) => chunks.push([performance.now(), d]));
  return {
    child,
    chunks,
    write: (s) => child.stdin.write(s),
    /** Time from t0 to the first chunk after t0 (optionally containing `needle`); null on timeout. */
    async waitOutput(t0, timeoutMs, needle) {
      const end = t0 + timeoutMs;
      while (performance.now() < end) {
        const hit = chunks.find(([t, d]) => t >= t0 && (!needle || d.includes(needle)));
        if (hit) return hit[0] - t0;
        await sleep(1);
      }
      return null;
    },
    async quiet(ms = 150) { // wait until no output for ms
      for (;;) {
        const last = chunks.at(-1)?.[0] ?? 0;
        if (performance.now() - last >= ms) return;
        await sleep(10);
      }
    },
    stop() { child.stdin.write('\x03'); setTimeout(() => child.kill('SIGKILL'), 500); },
  };
}

function stats(xs) {
  const ok = xs.filter((x) => x !== null).sort((a, b) => a - b);
  const q = (p) => ok[Math.min(ok.length - 1, Math.floor(p * ok.length))];
  return {n: xs.length, missed: xs.length - ok.length, p50: +q(0.5)?.toFixed(1), p95: +q(0.95)?.toFixed(1), max: +ok.at(-1)?.toFixed(1)};
}

async function inputBench() {
  const p = startPanel('--big 8');
  await p.quiet(400);
  const out = {};
  const measure = async (name, keys, gap = 120) => {
    const xs = [];
    for (let i = 0; i < ROUNDS; i += 1) {
      const key = typeof keys === 'function' ? keys(i) : keys;
      await p.quiet(60);
      const t0 = performance.now();
      p.write(key);
      xs.push(await p.waitOutput(t0, 500));
      await sleep(gap);
    }
    out[name] = stats(xs);
    if (process.env.DEBUG) console.error(name, JSON.stringify(p.chunks.slice(-1).map(([, d]) => d.replace(/\x1b\[[0-9;?]*[a-zA-Z]/g, '').slice(-160))));
  };
  p.write('n'); await p.quiet(150); // the cursor mid-list, so no move hits an edge
  await measure('move (j / k)', (i) => (i % 2 ? 'k' : 'j'));
  await measure('page (PgDn / PgUp)', (i) => (i % 2 ? '\x1b[5~' : '\x1b[6~'));
  await measure('wheel notch', (i) => (i % 2 ? '\x1b[<64;5;10M' : '\x1b[<65;5;10M'));
  { await p.quiet(100); const t0 = performance.now(); p.write('n'); out['n before fold: output'] = await p.waitOutput(t0, 500); await p.quiet(100); }
  await measure('fold (Space)', ' ');
  await measure('open detail / back (Enter / Esc)', (i) => (i % 2 ? '\x1b' : '\r'));
  // A burst: 10 moves in one write give one frame burst, not ten.
  {
    await p.quiet(100);
    const t0 = performance.now();
    const before = p.chunks.length;
    p.write('j'.repeat(10));
    const first = await p.waitOutput(t0, 500);
    await p.quiet(150);
    out['burst of 10 moves in one write'] = {first_output_ms: first, output_chunks: p.chunks.length - before};
  }
  // The review's repro: n a "test" Enter must show the mock answer result.
  {
    await p.quiet(100);
    for (const k of ['\x1b', 'g', 'n', 'a', 't', 'e', 's', 't']) { p.write(k); await sleep(40); }
    await p.quiet(100);
    const t0 = performance.now();
    p.write('\r');
    out['answer Enter → effect message'] = {ms: await p.waitOutput(t0, 1000, 'answer sent')};
  }
  // Open PR (effect) to its message.
  {
    await p.quiet(100);
    const t0 = performance.now();
    p.write('o');
    out['o → effect message'] = {ms: await p.waitOutput(t0, 1000, 'mock: open')};
  }
  p.stop();
  return out;
}

async function fileBench(mode) {
  // BENCH_DIR puts the scratch lane folder on another file system (for example /mnt/c/... on WSL)
  const dir = mkdtempSync(join(process.env.BENCH_DIR || tmpdir(), 'panel-ink-bench-'));
  try {
    // the fixture as view.json; dist/panel.mjs writes it
    await new Promise((r) => spawn('node', ['dist/panel.mjs', '--dump-fixture', join(dir, 'view.json')]).on('exit', r));
    const lanes = JSON.parse((await import('node:fs')).readFileSync(join(dir, 'view.json'), 'utf8'));
    const pollMs = 1000;
    const p = startPanel(`--no-mouse --view-dir ${dir} ${mode === 'poll' ? `--poll-only --poll-ms ${pollMs}` : ''}`);
    await p.quiet(400);
    const xs = [];
    const rounds = mode === 'poll' ? Math.min(ROUNDS, 12) : ROUNDS;
    for (let i = 0; i < rounds; i += 1) {
      const marker = `marker${mode}${i}x`;
      const changed = lanes.map((l, j) => (j === 0 ? {...l, lane: marker} : l));
      writeFileSync(join(dir, 'view.json.tmp'), JSON.stringify(changed));
      await sleep(mode === 'poll' ? Math.random() * 300 : 0); // poll: land anywhere in the period
      const t0 = performance.now();
      renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
      xs.push(await p.waitOutput(t0, mode === 'poll' ? 2500 : 1000, marker));
      await p.quiet(80);
    }
    const result = stats(xs);
    if (mode === 'watch') {
      // Review round 3 repro: an action message, then the view goes missing.
      p.write('r');
      await p.waitOutput(performance.now() - 1, 1000, 'ghfacts.sh request');
      await p.quiet(100);
      const t0 = performance.now();
      (await import('node:fs')).unlinkSync(join(dir, 'view.json'));
      result.missing_view_warning_after_action_ms = await p.waitOutput(t0, 2500, 'last good view kept');
      await p.quiet(100);
      const t1 = performance.now();
      writeFileSync(join(dir, 'view.json.tmp'), JSON.stringify(lanes));
      renameSync(join(dir, 'view.json.tmp'), join(dir, 'view.json'));
      // recovery: the alert line goes, so the frame changes and the lanes' first name is drawn again
      result.recovery_output_ms = await p.waitOutput(t1, 2500);
    }
    p.stop();
    return result;
  } finally {
    rmSync(dir, {recursive: true, force: true});
  }
}

const result = {
  when: new Date().toISOString(),
  node: process.version,
  pane: '80 x 50',
  rounds: ROUNDS,
  ...(process.argv.includes('--files-only') ? {} : {input_to_terminal_output_ms: await inputBench()}),
  view_change_to_terminal_output_ms: {
    'watch (debounce 20 ms)': await fileBench('watch'),
    'poll only (every 1000 ms)': await fileBench('poll'),
  },
};
console.log(JSON.stringify(result, null, 2));
