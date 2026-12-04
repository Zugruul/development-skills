// A file of one graph node, as the graph tab's "Node:" box lists it (source/node-files.ts finds them).

import type {Lane} from './types.js';

export interface NodeFile {
  /** The key that opens it, an upper-case letter: P plan md, H plan html, R report, J result, U summary, F findings, T posting, L gate log. */
  readonly key: string;
  readonly label: string;
  /** The absolute path. */
  readonly path: string;
  /** "newest of 3 rounds": the file is the newest of several. */
  readonly note?: string;
}

export const NO_FILES: readonly NodeFile[] = [];

/** The path shown under a key: relative to the lane's repository when it is inside it, so it can be copied. */
export function shortPath(lane: Lane, path: string): string {
  const repo = (lane.repo || lane.root).replace(/\/+$/, '');
  return repo && path.startsWith(`${repo}/`) ? path.slice(repo.length + 1) : path;
}
