// Which colour each state gets, by name (ui/theme.ts holds the values).

import type {PrTone} from './derive.js';
import type {ColorName} from './lines.js';
import type {NodeStatus, Section} from './types.js';

export const SECTION_COLOR: Readonly<Record<Section, ColorName>> = {
  needs: 'red', monitoring: 'cyan', ingestion: 'blue', paused: 'amber', planning: 'blue', working: 'amber', reviewing: 'purple',
  landable: 'green', queued: 'cyan', merged: 'purple', done: 'green', closed: 'grey',
};

export const STATUS_COLOR: Readonly<Record<NodeStatus, ColorName>> = {
  done: 'green', starting: 'amber', running: 'amber', paused: 'amber', failed: 'red', blocked: 'red', skipped: 'dim', waiting: 'grey',
};

/** A pull request: green can be merged now, amber is blocked, blue is a draft, purple merged, red closed. */
export const PR_COLOR: Readonly<Record<PrTone, ColorName>> = {
  ready: 'green', blocked: 'amber', draft: 'blue', merged: 'purple', closed: 'red', unknown: 'dim',
};

/** The number of a pull request, a link: one that is not known keeps the colour of a link (ui/theme.ts link). */
export const PR_NUM_COLOR: Readonly<Record<PrTone, ColorName>> = {...PR_COLOR, unknown: 'blue'};
