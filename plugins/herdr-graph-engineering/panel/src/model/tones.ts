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

export const PR_COLOR: Readonly<Record<PrTone, ColorName>> = {
  draft: 'grey', open: 'blue', approved: 'green', changes: 'amber', merged: 'purple', closed: 'red', unknown: 'dim',
};
