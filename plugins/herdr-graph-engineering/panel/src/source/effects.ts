// The side effects the panel asks for. The mock only reports what the real
// panel would run; the real one spawns the command detached and never waits
// on it in the render path.

import type {Effect} from '../state/update.js';

export interface Effects {
  /** Runs one effect; resolves with the line for the footer. */
  run(effect: Effect): Promise<string>;
}

export const mockEffects: Effects = {
  async run(effect) {
    switch (effect.type) {
      case 'focusAgent': {
        const agent = effect.lane.nodes.find((n) => n.agent && n.live)?.agent;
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
      case 'refresh': return 'mock: engine.sh facts --refresh (the facts cache; the panel calls no gh)';
    }
  },
};

/** The reason a lane question dismissed in the panel records (lane.sh withdraw --reason). */
export const DISMISS_REASON = 'dismissed by the user in the panel';

