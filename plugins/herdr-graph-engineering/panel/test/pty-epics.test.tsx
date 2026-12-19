// The epics screen with a real terminal (`script`) and real SGR mouse reports: the marker of a task, the
// number of a pull request, the second click that opens the details on the same screen, and Esc. This
// file runs itself as the panel (PTY_EPICS) with invented epics. Skipped where `script` is missing.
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

const LOG = process.env['PTY_EPICS'];
const URL_712 = 'https://github.com/acme/garden/pull/712';
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const plain = (s: string): string => s.replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;?<>]*[A-Za-z]/g, '').replace(/\r/g, '');

if (LOG) {
  const prs = [{number: 712, url: URL_712, state: 'OPEN', isDraft: true, reviewDecision: '', mergedAt: null, checks: null, headRefOid: 'abc'}] as Lane['prs'];
  const snap = snapOf(GARDEN, LANES.map((l) => (l.lane === 'paint-fence' ? {...l, prs} : l)));
  render(<App source={new MockSource(snap)} effects={mockEffects} initial={{screen: 'epics'}} onEffect={(e) => appendFileSync(LOG, `${JSON.stringify(e)}\n`)} />);
} else {
  const hasScript = spawnSync('script', ['--version'], {stdio: 'ignore'}).status === 0;
  for (const columns of [48, 110]) {
    test(`PTY: the marker, the number, the second click and Esc at ${columns} columns`, {skip: !hasScript && 'needs script (util-linux)'}, async () => {
      const dir = mkdtempSync(join(tmpdir(), 'pty-epics-'));
      const log = join(dir, 'effects');
      const effects = (): string => (existsSync(log) ? readFileSync(log, 'utf8') : '');
      const child = spawn('script', ['-qfc', `stty cols ${columns} rows 50; exec env PTY_EPICS=${log} XDG_STATE_HOME=${dir} node ${fileURLToPath(import.meta.url)}`, '/dev/null'], {stdio: ['pipe', 'pipe', 'ignore']});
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
      try {
        await until(/▸ ! paint-fence/);
        // the empty line between two epics is no row; the rows below it take their own clicks
        const gap = frame().findIndex((l) => /▾ New fence/.test(l)) - 1;
        assert.equal((frame()[gap] ?? '?').trim(), '', 'an empty line above the second epic');
        child.stdin.write(`\x1b[<0;8;${gap + 1}M\x1b[<0;8;${gap + 1}m`);
        await sleep(200);
        assert.match(frame().join('\n'), /›▾ Raised beds/, 'a click on the empty line selects nothing');
        await click(/● post-holes/, 'post-holes');
        await until(/›.*● post-holes/);
        assert.doesNotMatch(frame().join('\n'), /\(Esc: back\)/);
        await click(/▸ ! paint-fence/, '▸');
        await until(/▾ ! paint-fence[\s\S]*● #712 · draft/);
        await click(/! paint-fence/, 'paint-fence');
        assert.doesNotMatch(frame().join('\n'), /\(Esc: back\)/, 'the click on the marker was not a first click');
        await click(/#712/, '#712');
        assert.ok(effects().includes(URL_712), 'the number opens the pull request');
        await click(/! paint-fence/, 'paint-fence');
        assert.doesNotMatch(frame().join('\n'), /\(Esc: back\)/);
        await click(/! paint-fence/, 'paint-fence');
        await until(/\(Esc: back\)/);
        assert.match(frame().join('\n'), /▌epics/);
        assert.match(frame().join('\n'), /▾ ! paint-fence/, 'the list stays, with its folds');
        child.stdin.write('\x1b');
        for (let i = 0; i < 60 && /\(Esc: back\)/.test(frame().join('\n')); i += 1) await sleep(50);
        assert.doesNotMatch(frame().join('\n'), /\(Esc: back\)/);
        assert.match(frame().join('\n'), /▌epics[\s\S]*›.*! paint-fence/, 'the same screen and row');
        assert.doesNotMatch(effects(), /saveScreen/);
      } finally {
        child.stdin.write('\x03');
        await sleep(100);
        child.kill('SIGKILL');
        rmSync(dir, {recursive: true, force: true});
      }
    });
  }
}
