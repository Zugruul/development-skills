// The data pane bench (data pane plan, "Unknowns": the poll cost on drvfs; addendum for S2: the cost
// at 8 monitors, and the 2 s rule if a poll costs more than 5 ms). A bench, not the CI gate.
//   1. The poll cost in this process: RepoStreams over M monitors x S streams, poll only, for N s. Each
//      lane's StreamSource polls once a second; the cost of one poll is its stats and its milliseconds.
//   2. The data pane process: the bundle with --data in a PTY (`script`), the All tab, one log line a
//      second (one redraw a second), watch and poll-only. Its RSS and CPU are sampled from /proc.
// Run (after npm run build): node bench/data-bench.mjs [--base DIR] [--monitors 8] [--streams 32] [--seconds 20] [--warmup 3] [--no-pane] [--node-opts '...']
// --base: where the fake repository goes (default the system temporary folder); a /mnt/* path measures
// drvfs. The folder it makes there is deleted at the end.
import {spawn, spawnSync} from 'node:child_process';
import {appendFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {buildSync} from 'esbuild';

const arg = (name, dflt) => { const i = process.argv.indexOf(name); return i > 0 ? process.argv[i + 1] : dflt; };
const BASE = arg('--base', tmpdir());
const MONITORS = Number(arg('--monitors', 8));
const STREAMS = Number(arg('--streams', 32));
const SECONDS = Number(arg('--seconds', 20));
// seconds before the measure: the open scans (256 streams on drvfs take longer than on ext4)
const WARMUP = Number(arg('--warmup', 3));
const NO_PANE = process.argv.includes('--no-pane');
// the node options scripts/panel-ink.sh starts the pane with (HERDR_GRAPH_PANEL_NODE_OPTS)
const NODE_OPTS = arg('--node-opts', '--max-semi-space-size=4');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const here = fileURLToPath(new URL('.', import.meta.url));
const T0 = Date.now() - 3600_000;

function makeRepo() {
  const common = mkdtempSync(join(BASE, 'data-bench-'));
  const lanes = join(common, 'herdr-graph', 'streams', 'lanes');
  for (let m = 0; m < MONITORS; m++) {
    for (let s = 0; s < STREAMS; s++) {
      const dir = join(lanes, `mon${m}`, 's', `s${String(s).padStart(2, '0')}`);
      mkdirSync(dir, {recursive: true});
      const kind = s === 0 ? 'log' : s % 3 === 0 ? 'kv' : 'line';
      writeFileSync(join(dir, 'meta.json'), JSON.stringify({t: 'meta', v: 1, kind, title: `stream ${s}`, created: T0 + s}));
      if (kind === 'kv') writeFileSync(join(dir, 'state.json'), JSON.stringify({t: 'kv', ts: T0, items: {version: '1.4.2', replicas: '3/3'}}));
      const recs = Array.from({length: 200}, (_, i) => (kind === 'log' ? {t: 'log', ts: T0 + i * 1000, level: 'info', msg: `request ${i} ok`} : {t: 'pt', ts: T0 + i * 1000, s: 'p95', y: 100 + (i % 17)}));
      if (kind !== 'kv') writeFileSync(join(dir, 'active.jsonl'), recs.map((r) => `${JSON.stringify(r)}\n`).join(''));
    }
  }
  return {common, lanes};
}

const quantile = (xs, q) => { const s = [...xs].sort((a, b) => a - b); return s.length ? s[Math.min(s.length - 1, Math.floor(q * s.length))] : 0; };

async function pollCost(common) {
  const out = join(here, '..', 'dist-test', 'data-bench-streams.mjs');
  buildSync({entryPoints: [join(here, '..', 'src', 'source', 'repo-streams.ts')], inject: [join(here, '..', 'src', 'platform', 'install-node.ts')], bundle: true, platform: 'node', format: 'esm', outfile: out, logLevel: 'error'});
  const {RepoStreams} = await import(out);
  const feed = new RepoStreams(common, {watch: false, pollMs: 1000});
  feed.start();
  await sleep(WARMUP * 1000); // the open scans
  // the pane shows one lane (its section in view): the other lanes' sources are not shown
  const lanesNow = [...feed.sources.keys()];
  feed.setShown(lanesNow.slice(0, 1));
  const polls0 = new Map([...feed.sources].map(([l, s]) => [l, s.polls]));
  const perLane = [];
  const perRound = [];
  for (let i = 0; i < SECONDS; i++) {
    await sleep(1000);
    const srcs = [...feed.sources.values()];
    const ms = srcs.map((s) => s.lastPoll.ms);
    perLane.push(...ms);
    perRound.push({ms: ms.reduce((a, b) => a + b, 0), stats: srcs.reduce((n, s) => n + s.lastPoll.stats, 0)});
  }
  const nLanes = feed.sources.size;
  const rate = (shown) => {
    const ls = lanesNow.filter((l, i) => (i === 0) === shown);
    return ls.length ? +(ls.reduce((n, l) => n + (feed.sources.get(l).polls - polls0.get(l)), 0) / ls.length / SECONDS).toFixed(2) : null;
  };
  const pollsPerSecond = {shown_lane: rate(true), hidden_lane: rate(false)};
  feed.stop();
  return {
    lanes: nLanes,
    poll_ms_per_lane: {p50: +quantile(perLane, 0.5).toFixed(2), p95: +quantile(perLane, 0.95).toFixed(2), max: +Math.max(...perLane).toFixed(2)},
    poll_ms_all_lanes: {p50: +quantile(perRound.map((r) => r.ms), 0.5).toFixed(2), max: +Math.max(...perRound.map((r) => r.ms)).toFixed(2)},
    stats_per_second_all_lanes: Math.max(...perRound.map((r) => r.stats)),
    polls_per_second: pollsPerSecond,
  };
}

function procSample(pid) {
  const stat = readFileSync(`/proc/${pid}/stat`, 'utf8').split(') ')[1]?.split(' ') ?? [];
  const ticks = Number(stat[11]) + Number(stat[12]); // utime + stime (fields 14, 15)
  const rss = /VmRSS:\s+(\d+) kB/.exec(readFileSync(`/proc/${pid}/status`, 'utf8'))?.[1];
  return {ticks, rssMb: Number(rss) / 1024};
}

async function paneRun(common, lanes, pollOnly) {
  const bundle = join(here, '..', 'dist', 'panel.mjs');
  const state = mkdtempSync(join(tmpdir(), 'data-bench-state-'));
  const env = `XDG_STATE_HOME=${state} DATA_REPO=${common} DATA_LANE=`;
  const child = spawn('script', ['-qfc', `stty cols 160 rows 50; exec env ${env} node ${NODE_OPTS} ${bundle} --data --no-mouse ${pollOnly ? '--poll-only' : ''}`, '/dev/null'], {stdio: ['pipe', 'ignore', 'ignore']});
  await sleep(1500);
  const node = spawnSync('ps', ['-o', 'pid=', '--ppid', String(child.pid)], {encoding: 'utf8'}).stdout.trim().split('\n')[0]?.trim();
  if (!node) { child.kill(); throw new Error('no data pane process'); }
  const hz = Number(spawnSync('getconf', ['CLK_TCK'], {encoding: 'utf8'}).stdout.trim()) || 100;
  await sleep(WARMUP * 1000); // the open scans
  const first = procSample(node);
  const rss = [first.rssMb];
  const log = join(lanes, 'mon0', 's', 's00', 'active.jsonl');
  for (let i = 0; i < SECONDS; i++) {
    appendFileSync(log, `${JSON.stringify({t: 'log', ts: Date.now(), level: 'info', msg: `bench line ${i}`})}\n`);
    await sleep(1000);
    rss.push(procSample(node).rssMb);
  }
  const last = procSample(node);
  child.stdin.write('\x03');
  await sleep(300);
  child.kill();
  rmSync(state, {recursive: true, force: true});
  return {
    mode: pollOnly ? 'poll-only' : 'watch',
    cpu_pct_one_core: +((last.ticks - first.ticks) / hz / SECONDS * 100).toFixed(2),
    rss_mb: {after_open: +first.rssMb.toFixed(1), at_60s: rss[60] === undefined ? null : +rss[60].toFixed(1), max: +Math.max(...rss).toFixed(1), end: +last.rssMb.toFixed(1)},
  };
}

const {common, lanes} = makeRepo();
try {
  const result = {base: BASE, monitors: MONITORS, streams_per_monitor: STREAMS, seconds: SECONDS, node: process.version, node_opts: NODE_OPTS};
  result.poll = await pollCost(common);
  if (!NO_PANE) result.pane = [await paneRun(common, lanes, false), await paneRun(common, lanes, true)];
  console.log(JSON.stringify(result, null, 2));
} finally {
  rmSync(common, {recursive: true, force: true});
}
