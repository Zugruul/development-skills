// The answer box in a real PTY: a key press → its first terminal output, with a small view and one of
// real size (7 MB), idle and while the view is written again every 400 ms. Beside the times, counts that
// do not depend on the load of the computer: Ink frames, rows written and bytes for each key.
// Run: node bench/answer-bench.mjs [--keys N]
import {spawn, spawnSync} from 'node:child_process';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const KEYS = Number(process.argv[process.argv.indexOf('--keys') + 1]) || 40;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function quantiles(xs) {
  const ok = xs.filter((x) => x !== null).sort((a, b) => a - b);
  const q = (p) => +(ok[Math.min(ok.length - 1, Math.floor(p * ok.length))] ?? NaN).toFixed(1);
  return {n: xs.length, missed: xs.length - ok.length, p50: q(0.5), p95: q(0.95), max: q(1)};
}

async function run(dir, texts, refresh) {
  const log = join(dir, 'render.log');
  rmSync(log, {force: true});
  writeFileSync(join(dir, 'lanes', 'view.json'), texts[0]);
  const child = spawn('script', ['-qfc', `stty cols 150 rows 50; exec env XDG_STATE_HOME=${dir}/state HERDR_GRAPH_PANEL_RENDER_LOG=${log} node dist/panel.mjs --no-mouse --view-dir ${dir}/lanes`, '/dev/null'], {stdio: ['pipe', 'pipe', 'inherit']});
  const chunks = [];
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (d) => chunks.push([performance.now(), d]));
  const frames = () => (existsSync(log) ? readFileSync(log, 'utf8').split('\n').length - 1 : 0);
  await sleep(2500);
  for (const k of ['g', 'a']) { child.stdin.write(k); await sleep(700); }
  let timer = null;
  try {
    if (!chunks.some(([, d]) => d.includes('Enter send'))) throw new Error('the answer box did not open');
    let n = 0;
    timer = refresh ? setInterval(() => {
      writeFileSync(join(dir, 'lanes', 'view.tmp'), texts[++n % 2]);
      renameSync(join(dir, 'lanes', 'view.tmp'), join(dir, 'lanes', 'view.json'));
    }, 400) : null;
    const before = frames();
    const from = chunks.length;
    const xs = [];
    for (let i = 0; i < KEYS; i += 1) {
      const at = chunks.length;
      const t0 = performance.now();
      child.stdin.write('abcdefghij'[i % 10]);
      while (chunks.length === at && performance.now() - t0 < 3000) await sleep(1);
      xs.push(chunks.length > at ? chunks[at][0] - t0 : null);
      await sleep(Math.max(0, 110 - (performance.now() - t0)));
    }
    const out = chunks.slice(from).map(([, d]) => d).join('');
    return {key_ms: quantiles(xs), ink_frames_per_key: +((frames() - before) / KEYS).toFixed(2),
      rows_per_key: +((out.match(/\n|\x1b\[\d+;\d+H/g)?.length ?? 0) / KEYS).toFixed(1), bytes_per_key: Math.round(out.length / KEYS)};
  } finally {
    if (timer) clearInterval(timer);
    child.stdin.write('\x03');
    await sleep(600);
    child.kill('SIGKILL');
  }
}

const dir = mkdtempSync(join(tmpdir(), 'answer-bench-'));
try {
  mkdirSync(join(dir, 'lanes'));
  mkdirSync(join(dir, 'state'));
  const results = {};
  for (const [name, copies, size] of [['small', 1, 0], ['7 MB', 8, 7 * 1024 * 1024]]) {
    const file = join(dir, 'fixture.json');
    spawnSync('node', ['dist/panel.mjs', '--big', String(copies), '--dump-fixture', file]);
    const lanes = JSON.parse(readFileSync(file, 'utf8'));
    const pad = size ? Math.floor((size - JSON.stringify(lanes).length) / lanes.length / 120) : 0;
    const audit = Array.from({length: pad}, (_, i) => `2026-12-01T10:00:00Z step ${i} `.padEnd(116, 'x'));
    const texts = ['one', 'two'].map((v) => JSON.stringify(lanes.map((l, i) => ({...l, ...(pad ? {audit} : {}), ...(i === 0 ? {idea: v} : {})}))));
    results[`${name} (${(texts[0].length / 1e6).toFixed(1)} MB), idle`] = await run(dir, texts, false);
    results[`${name}, refresh every 400 ms`] = await run(dir, texts, true);
  }
  console.log(JSON.stringify({node: process.version, pane: '150 x 50', results}, null, 2));
} finally {
  rmSync(dir, {recursive: true, force: true});
}
