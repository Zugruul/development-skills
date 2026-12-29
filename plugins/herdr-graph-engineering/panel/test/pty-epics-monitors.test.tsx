// The monitors above the epics with a real terminal (`script`) and real SGR mouse reports: the first and
// the second click on a monitor, its data tab with real stream files, Esc, and a task below the group.
// This file runs itself as the panel (PTY_MONITORS). Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {appendFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink';
import {mockEffects} from '../src/source/effects.js';
import {LaneStreams} from '../src/source/lane-streams.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {GARDEN, LANES, monitor, NOW, snapOf} from './epics-fixture.js';

const DIR = process.env['PTY_MONITORS'];
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const plain = (s: string): string => s.replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;?<>]*[A-Za-z]/g, '').replace(/\r/g, '');

if (DIR) {
  const monitors = ['watch-soil', 'watch-rain'].map((n) => monitor(n, 0, {lane_file: `${DIR}/herdr-graph/${n}.yaml`}));
  render(<App source={new MockSource(snapOf(GARDEN, [...LANES, ...monitors]))} effects={mockEffects} initial={{screen: 'epics'}} streams={new LaneStreams({watch: false, pollMs: 100})} />);
} else {
  const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
  for (const columns of [48, 110]) {
    test(`PTY: the clicks on a monitor, its data tab and a task below the group at ${columns} columns`, {skip: !hasScript && 'needs script (util-linux)'}, async () => {
      const dir = mkdtempSync(join(tmpdir(), 'pty-monitors-'));
      const put = (msg: string): void => {
        const at = join(dir, 'herdr-graph', 'streams', 'lanes', 'watch-soil', 's', 'notes');
        mkdirSync(at, {recursive: true});
        appendFileSync(join(at, 'active.jsonl'), `${JSON.stringify({t: 'log', ts: Date.parse(NOW), level: 'info', msg})}\n`);
      };
      put('the soil is dry today');
      // the view of plain lanes: without one no mark is known, and every stream is locked
      writeFileSync(join(dir, 'herdr-graph', 'view.json'), JSON.stringify([{view_version: 1, lane: 'watch-soil', section: 'monitoring', created: '2026-12-04T10:00:00Z', data: null}]));
      const child = spawn('script', ['-qfc', `stty cols ${columns} rows 50; exec env PTY_MONITORS=${dir} XDG_STATE_HOME=${dir} node ${fileURLToPath(import.meta.url)}`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
      let out = '';
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', (d: string) => { out += d; });
      /** The last frame: from its top tabs on. */
      const frame = (): string[] => { const s = plain(out); return s.slice(Math.max(0, s.lastIndexOf('control│') - 2)).replace(/^[^ ▌c]*\n/, '').split('\n'); };
      const until = async (re: RegExp, not = false): Promise<void> => {
        for (let i = 0; i < 60 && re.test(frame().join('\n')) === not; i += 1) await sleep(50);
        (not ? assert.doesNotMatch : assert.match)(frame().join('\n'), re);
      };
      const click = async (text: RegExp, part: string): Promise<void> => {
        const lines = frame();
        const y = lines.findIndex((l) => text.test(l));
        assert.ok(y >= 0, `no ${text} in\n${lines.join('\n')}`);
        const x = (lines[y] ?? '').indexOf(part);
        child.stdin.write(`\x1b[<0;${x + 1};${y + 1}M\x1b[<0;${x + 1};${y + 1}m`);
        await sleep(200);
      };
      try {
        await until(/MONITORING \(2\)[\s\S]*▸ ◉ watch-so[\s\S]*▾ Raised beds/);
        await click(/◉ watch-so/, 'watch-so');
        await until(/▸ ◉ watch-so/);
        await click(/◉ watch-so/, 'watch-so');
        await until(/▾ ◉ watch-so.*\n.*watching: soil, rain/);
        await click(/● post-holes/, 'post-holes');
        await until(/›.*● post-holes/);
        assert.doesNotMatch(frame().join('\n'), /\(Esc: back\)/, 'a first click below the group');
        await click(/▾ ◉ watch-so/, 'watch-so');
        child.stdin.write('7');
        await until(/the soil is dry today/);
        assert.match(frame().join('\n'), /▌epics[\s\S]*7 data/);
        put('now it rains');
        await until(/now it rains/);
        await click(/◉ watch-ra/, 'watch-ra');
        await until(/no data yet/);
        child.stdin.write('\x1b');
        await until(/\(Esc: back\)/, true);
        assert.match(frame().join('\n'), /▌epics[\s\S]*MONITORING \(2\)/);
      } finally {
        child.stdin.write('\x03');
        await sleep(100);
        child.kill('SIGKILL');
        rmSync(dir, {recursive: true, force: true});
      }
    });
  }
}
