// Where `npm run capture` writes: a temporary folder by default, so a lane's
// worktree holds no ignored leftovers and its close can remove it.
// CAPTURE_DIR=<dir> picks a folder; --in-tree (or CAPTURE_DIR=captures)
// writes panel/captures/, for captures that go into a pull request.
import {tmpdir} from 'node:os';
import {basename, isAbsolute, join, resolve} from 'node:path';

export function captureDir(argv: readonly string[], env: Readonly<Record<string, string | undefined>>, cwd: string): string {
  if (argv.includes('--in-tree')) return join(cwd, 'captures');
  const chosen = env.CAPTURE_DIR;
  if (chosen) return isAbsolute(chosen) ? chosen : resolve(cwd, chosen);
  // <name>: the checkout's folder (cwd is <checkout>/plugins/herdr-graph-engineering/panel).
  const name = basename(resolve(cwd, '..', '..', '..')) || 'panel';
  return join(env.TMPDIR || tmpdir(), 'herdr-graph', 'captures', name);
}
