// Where snapshots come from. The panel subscribes once; it never polls a
// command. MockSource serves the fixture (and, with `live`, moves one lane
// every few seconds to show a change arriving). FileSource is the shape of
// the real one: fs.watch on each view.json, debounced, one JSON.parse per change.

import type {ViewSnapshot} from '../model/types.js';

export interface ViewSource {
  current(): ViewSnapshot;
  /** Calls `onChange` with each new snapshot; returns the unsubscribe. */
  subscribe(onChange: (snap: ViewSnapshot) => void): () => void;
  /** Calls `onPoll` on each poll of the source (the report tab stats its file then); returns the unsubscribe. */
  onPoll?(onPoll: () => void): () => void;
  /** The lanes the user has open (lane keys): a summary among them gets its full record (FileSource). */
  want?(keys: readonly string[]): void;
  /** The user types: no file is read for `ms`; the change is read after it (FileSource). */
  hold?(ms: number): void;
  /** r: reads again what no file change starts (the epics; LiveSource). */
  refresh?(): void;
}

export class MockSource implements ViewSource {
  private snap: ViewSnapshot;

  constructor(initial: ViewSnapshot, private readonly liveEveryMs = 0) {
    this.snap = initial;
  }

  current(): ViewSnapshot {
    return this.snap;
  }

  subscribe(onChange: (snap: ViewSnapshot) => void): () => void {
    if (this.liveEveryMs <= 0) return () => undefined;
    let tick = 0;
    const timer = setInterval(() => {
      tick += 1;
      this.snap = advance(this.snap, tick);
      onChange(this.snap);
    }, this.liveEveryMs);
    return () => clearInterval(timer);
  }
}

/** The mock's "engine": the gate of the first working lane runs a few more checks. */
function advance(snap: ViewSnapshot, tick: number): ViewSnapshot {
  const lanes = snap.lanes.map((l) => ({
    ...l,
    nodes: l.nodes.map((n) =>
      n.gate && !n.gate.finished
        ? {...n, gate: {...n.gate, ok: n.gate.ok + 9, elapsedS: (n.gate.elapsedS ?? 0) + 3}}
        : n,
    ),
  }));
  const written = new Date(Date.parse(snap.writtenAt) + tick * 1000).toISOString();
  return {...snap, lanes, writtenAt: written};
}
