import type {Intent} from '../state/intent.js';
export interface MouseQueue { push(intent: Intent): void; flushWheel(): void; stop(): void }
export function createMouseQueue(apply: (intent: Intent) => void): MouseQueue {
  return {push: apply, flushWheel: () => undefined, stop: () => undefined};
}
