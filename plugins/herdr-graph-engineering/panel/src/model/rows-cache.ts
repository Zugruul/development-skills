// buildRows with a one-entry cache: the store and the render ask for the
// same rows many times per input, and get the same array back.

import {buildRows, type Row} from './rows.js';
import type {ViewSnapshot} from './types.js';

interface Key {
  readonly snap: ViewSnapshot;
  readonly flipped: ReadonlySet<string>;
  readonly allClosed: boolean;
  readonly filter: string;
  readonly width: number;
  readonly needsOpen?: boolean;
  readonly serversOpen?: boolean;
}

export function createRowsCache(): (key: Key) => readonly Row[] {
  let last: Key | null = null;
  let rows: readonly Row[] = [];
  return (key) => {
    if (
      last &&
      last.snap === key.snap &&
      last.flipped === key.flipped &&
      last.allClosed === key.allClosed &&
      last.filter === key.filter &&
      last.width === key.width &&
      last.needsOpen === key.needsOpen &&
      last.serversOpen === key.serversOpen
    ) {
      return rows;
    }
    rows = buildRows(key.snap, key);
    last = key;
    return rows;
  };
}
