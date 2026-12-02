// The side effects the panel asks for. mockEffects only reports what the real
// panel would run (--mock). realEffects runs the same commands as the bash panel:
// each one starts after the key's frame, without a shell, and never blocks a key;
// its promise resolves with the line for the footer.

import {spawn} from 'node:child_process';
import {existsSync} from 'node:fs';
import {join} from 'node:path';
import type {Lane} from '../model/types.js';
import type {Effect} from '../state/update.js';

export interface Effects {
  /** Runs one effect; resolves with the line for the footer. */
  run(effect: Effect): Promise<string>;
  /** Lines that come later, without a key (a waiting prompt typed at last); returns the unsubscribe. */
  listen?(report: (message: string) => void): () => void;
}

export const mockEffects: Effects = {
  async run(effect) {
    switch (effect.type) {
      case 'focusAgent': {
        const agent = focusTarget(effect.lane);
        return agent ? `mock: herdr agent focus ${agent}` : `no live agent in ${effect.lane.lane}`;
      }
      case 'openUrl': return `mock: open ${effect.url}`;
      case 'sendAnswer': return `mock: answer sent to ${effect.lane.owner} for ${effect.lane.lane}: "${effect.text}"`;
      case 'typePrompt': return `mock: typed "${effect.text}" in ${effect.session} (no Enter)`;
      case 'dismiss':
        return effect.target.kind === 'orch'
          ? `mock: session.sh del --session ${effect.target.session} --list needs --id ${effect.target.id}`
          : `mock: lane.sh withdraw --lane ${effect.lane?.lane ?? ''} --id ${effect.target.id} --reason "${DISMISS_REASON}"`;
      case 'closeLane':
        return effect.lane.section === 'closed'
          ? `mock: lane.sh clear --lane ${effect.lane.lane}`
          : `mock: asked ${effect.lane.owner} to clean up ${effect.lane.lane}`;
      // the panel never calls gh: new GitHub facts come from the facts cache, through the engine
      case 'refresh': return 'mock: ghfacts.sh request (the engine loop fetches and ticks; the panel calls no gh)';
    }
  },
};

/** The agent f focuses, as the bash panel picks it: the blocked one, else a running one, else any live one. */
export function focusTarget(lane: Lane): string | undefined {
  const live = lane.nodes.filter((n) => n.agent && n.live);
  return (live.find((n) => n.live === 'blocked') ?? live.find((n) => n.status === 'running') ?? live[0])?.agent;
}

export interface RealEffectsOptions {
  /** The plugin's scripts/ folder (lane.sh, notify.sh, engine.sh). */
  readonly scriptsDir: string;
  /** The orchestrator session folder: <session>.prompt.json marks a prompt that waits to be typed. */
  readonly sessionDir: string;
  readonly env?: NodeJS.ProcessEnv;
  /** How often a waiting prompt is retried (the bash panel: 2 s), and for how long (10 minutes). */
  readonly retryMs?: number;
  readonly retryForMs?: number;
}

interface Outcome {
  readonly code: number;
  readonly out: string;
}

const TIMEOUT_MS = 120_000;

/** The last non-empty line of a command's output. */
const lastLine = (s: string): string => s.trim().split('\n').at(-1)?.trim() ?? '';

export function realEffects(opt: RealEffectsOptions): Effects {
  const env = opt.env ?? process.env;
  const reporters = new Set<(message: string) => void>();
  const retrying = new Set<string>();

  /** Runs a command without a shell, after the current frame; resolves with its exit code and output. */
  const run = (cmd: string, args: readonly string[]): Promise<Outcome> =>
    new Promise((resolve) => {
      setTimeout(() => {
        let out = '';
        const child = spawn(cmd, args, {env, stdio: ['ignore', 'pipe', 'pipe'], timeout: TIMEOUT_MS});
        child.stdout.on('data', (d: Buffer) => { out += d.toString(); });
        child.stderr.on('data', (d: Buffer) => { out += d.toString(); });
        child.on('error', (err) => resolve({code: 127, out: err.message}));
        child.on('close', (code) => resolve({code: code ?? 1, out}));
      }, 0);
    });

  /** Starts a command that outlives the call (the browser); it never reports back. */
  const detach = (cmd: string, args: readonly string[]): void => {
    setTimeout(() => {
      const child = spawn(cmd, args, {env, stdio: 'ignore', detached: true});
      child.on('error', () => undefined);
      child.unref();
    }, 0);
  };

  const script = (name: string, args: readonly string[]): Promise<Outcome> => run('bash', [join(opt.scriptsDir, name), ...args]);

  /** The bash panel's prompt poll: retry the waiting prompt while its mark is there. */
  const retryPrompt = (session: string): void => {
    if (retrying.has(session)) return;
    retrying.add(session);
    const mark = join(opt.sessionDir, `${session}.prompt.json`);
    const end = Date.now() + (opt.retryForMs ?? 600_000);
    const again = (): void => {
      if (!existsSync(mark) || Date.now() > end) { retrying.delete(session); return; }
      void script('notify.sh', ['prompt', '--session', session, '--retry']).then(({code, out}) => {
        const line = lastLine(out);
        if (code === 0 && line) for (const r of reporters) r(line);
        setTimeout(again, opt.retryMs ?? 2000).unref();
      });
    };
    setTimeout(again, opt.retryMs ?? 2000).unref();
  };

  return {
    listen(report) {
      reporters.add(report);
      return () => reporters.delete(report);
    },
    async run(effect) {
      switch (effect.type) {
        case 'focusAgent': {
          const agent = focusTarget(effect.lane);
          if (!agent) return `no live agent in ${effect.lane.lane}`;
          const {code} = await run('herdr', ['agent', 'focus', agent]);
          return code === 0 ? `focused ${agent}` : `could not focus ${agent}`;
        }
        case 'openUrl': {
          const browser = env['GRAPH_BROWSER'] || (process.platform === 'darwin' ? 'open' : 'xdg-open');
          detach(browser, [effect.url]);
          return `opened ${effect.url}`;
        }
        case 'sendAnswer': {
          const {lane, owner, question} = effect.lane;
          if (!owner) return `no orchestrator owns ${lane}; answer in its chat`;
          const {code} = await run('herdr', ['agent', 'prompt', owner, `Answer for lane ${lane}, to: "${question}" -- ${effect.text}`]);
          return code === 0 ? `answer sent to ${owner} for ${lane}` : `could not reach ${owner}; answer in its chat`;
        }
        case 'typePrompt': {
          // notify.sh types it in the orchestrator's input box, never with Enter, or says why not
          const {code, out} = await script('notify.sh', ['prompt', '--session', effect.session, '--id', String(effect.entry), '--index', String(effect.index)]);
          const line = lastLine(out);
          if (line.startsWith('waiting')) retryPrompt(effect.session);
          return line || (code === 0 ? `typed "${effect.text}" in ${effect.session}` : `could not type in ${effect.session}`);
        }
        case 'closeLane': {
          const {lane, root, owner} = effect.lane;
          if (effect.lane.section === 'closed') {
            const {code} = await script('lane.sh', ['clear', '--repo', root, '--lane', lane]);
            return code === 0 ? `cleared ${lane}` : `could not clear ${lane}`;
          }
          if (!effect.lane.finished) return `${lane} is still finishing; close it later`;
          if (!owner) return `no orchestrator owns ${lane}; close it in its chat`;
          const {code} = await run('herdr', ['agent', 'prompt', owner,
            `Clean up lane ${lane} (${root}): the user pressed close on it in the graph panel. Confirm with the user, then engine.sh close --lane ${lane} --repo ${root} --yes (it releases what the lane created; a worktree with changes stops the close).`]);
          return code === 0 ? `asked ${owner} to clean up ${lane}` : `could not reach ${owner}; close ${lane} in its chat`;
        }
        case 'dismiss': {
          const {target} = effect;
          if (target.kind === 'orch') {
            // the entry leaves NEEDS YOU at once
            const {code} = await script('session.sh', ['del', '--session', target.session, '--list', 'needs', '--id', String(target.id)]);
            return code === 0 ? `dismissed "${effect.title}"` : 'could not remove the entry';
          }
          // a withdraw ticks the engine, which may take a while: it runs in the background, as in the bash panel
          const lane = effect.lane;
          if (!lane) return 'that lane is gone';
          detach('bash', [join(opt.scriptsDir, 'lane.sh'), 'withdraw', '--repo', lane.root, '--lane', lane.lane, '--id', String(target.id), '--reason', DISMISS_REASON]);
          return `question ${target.id} of ${lane.lane} withdrawn: ${DISMISS_REASON}`;
        }
        case 'refresh': {
          // the panel never calls gh and never ticks: it only asks the engine loop, which honours
          // the request within 5 s (ghfacts.sh request, as the Herdr "Graph: refresh" action)
          const {code, out} = await script('ghfacts.sh', ['request']);
          return code === 0 ? REFRESH_REQUESTED : `could not request a refresh (exit ${code}): ${lastLine(out)}`;
        }
      }
    },
  };
}
/** The footer line of r: the request is written, the loop does the rest. */
export const REFRESH_REQUESTED = 'refresh requested; the loop fetches within 5 s';

/** The reason a lane question dismissed in the panel records (lane.sh withdraw --reason). */
export const DISMISS_REASON = 'dismissed by the user in the panel';

