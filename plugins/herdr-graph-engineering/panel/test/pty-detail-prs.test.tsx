// The pull requests above the graph with a real terminal (`script`) and real SGR mouse reports: a click on
// a number opens it, and a click on a node of the graph below the list, after a scroll, selects that node.
// This file runs itself as the panel (PTY_DETAIL_PRS) with invented lanes. Skipped where `script` is missing.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {appendFileSync, existsSync, mkdtempSync, readFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import {render} from 'ink';
import type {Lane} from '../src/model/types.js';
import {mockEffects} from '../src/source/effects.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {GARDEN, LANES, snapOf} from './epics-fixture.js';

const LOG = process.env['PTY_DETAIL_PRS'];
const url = (n: number): string => `https://forge.invalid/acme/garden/pull/${n}`;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const plain = (s: string): string => s.replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;?<>]*[A-Za-z]/g, '').replace(/\r/g, '');

if (LOG) {
  const prs = [712, 715].map((number) => ({number, url: url(number), state: 'OPEN', isDraft: number === 712, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc'})) as Lane['prs'];
  const lanes = LANES.map((l): Lane => {
    const first = l.nodes[0];
    return l.lane === 'paint-fence' && first ? {...l, prs, nodes: [first, {...first, node: 'varnish', status: 'waiting', needs: [first.node]}]} : l;
  });
  // mockEffects only reports a command: no browser starts
  render(<App source={new MockSource(snapOf(GARDEN, lanes))} effects={mockEffects} initial={{screen: 'epics'}} onEffect={(e) => appendFileSync(LOG, `${JSON.stringify(e)}\n`)} />);
} else {
  const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
  for (const columns of [48, 110]) {
    test(`PTY: a number above the graph and a node below it at ${columns} columns`, {skip: !hasScript && 'needs script (util-linux)'}, async () => {
      const dir = mkdtempSync(join(tmpdir(), 'pty-detail-prs-'));
      const log = join(dir, 'effects');
      const effects = (): string => (existsSync(log) ? readFileSync(log, 'utf8') : '');
      const child = spawn('script', ['-qfc', `stty cols ${columns} rows 50; exec env PTY_DETAIL_PRS=${log} XDG_STATE_HOME=${dir} node ${fileURLToPath(import.meta.url)}`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
      let out = '';
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', (d: string) => { out += d; });
      /** The last frame: from its top tabs on. */
      const frame = (): string[] => { const s = plain(out); return s.slice(Math.max(0, s.lastIndexOf('control│') - 2)).replace(/^[^ ▌c]*\n/, '').split('\n'); };
      const until = async (re: RegExp): Promise<void> => {
        for (let i = 0; i < 60 && !re.test(frame().join('\n')); i += 1) await sleep(50);
        assert.match(frame().join('\n'), re);
      };
      const click = async (text: RegExp, part: string): Promise<void> => {
        const lines = frame();
        const y = lines.findIndex((l) => text.test(l));
        assert.ok(y >= 0, `no ${text} in\n${lines.join('\n')}`);
        const x = (lines[y] ?? '').indexOf(part);
        child.stdin.write(`\x1b[<0;${x + 1};${y + 1}M\x1b[<0;${x + 1};${y + 1}m`);
        await sleep(200);
      };
      /** PgDn until a text is on the screen. */
      const down = async (re: RegExp): Promise<void> => {
        for (let i = 0; i < 12 && !re.test(frame().join('\n')); i += 1) { child.stdin.write('\x1b[6~'); await sleep(150); }
        assert.match(frame().join('\n'), re);
      };
      try {
        await until(/! paint-fence/);
        await click(/! paint-fence/, 'paint-fence');
        await click(/! paint-fence/, 'paint-fence');
        await until(/\(Esc: back\)[\s\S]*PULL REQUESTS[\s\S]*● #712 · draft[\s\S]*● #715 · open/);
        assert.equal(effects().includes('openUrl'), false, 'nothing opens without a click on a number');
        await click(/● #715/, '#715');
        assert.ok(effects().includes(url(715)), 'the number opens its pull request');
        assert.ok(!effects().includes(url(712)));
        await down(/│ . varnish/);
        await click(/│ . varnish/, 'varnish');
        await down(/Node: varnish/);
      } finally {
        child.stdin.write('\x03');
        await sleep(100);
        child.kill('SIGKILL');
        rmSync(dir, {recursive: true, force: true});
      }
    });
  }
}
