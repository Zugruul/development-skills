// The platform in use. The entry point sets it once before the first frame (main.tsx: the Node
// platform; the Herdr app mod: its own); the model and state code read it at call time, never at
// import time, so this file imports no implementation.

import type {Platform} from './types.js';

let current: Platform | null = null;

/** Sets the platform for every later model and state call. */
export function usePlatform(p: Platform): void {
  current = p;
}

/** The platform in use; a call before usePlatform is a bug of the entry point. */
export function platform(): Platform {
  if (!current) throw new Error('panel platform not set: the entry point calls usePlatform first');
  return current;
}
