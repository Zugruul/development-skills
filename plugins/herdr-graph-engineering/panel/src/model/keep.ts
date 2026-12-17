// A pure builder that keeps its last results. The panel asks for the same lines many times for one
// input (the store's context, the render, the hit test of a click and of the pointer): the first call
// builds them, the others get the same object. Arguments are compared by identity, so a caller passes
// the objects it has, never new copies. `runs` counts the real builds (tests: an input builds few).

export interface Kept {
  /** How many times the builder ran since the start. */
  readonly runs: () => number;
}

export function keepLast<A extends readonly unknown[], R>(size: number, build: (...args: A) => R): ((...args: A) => R) & Kept {
  let kept: {readonly args: A; readonly out: R}[] = [];
  let runs = 0;
  const get = (...args: A): R => {
    const hit = kept.find((k) => k.args.length === args.length && k.args.every((x, i) => Object.is(x, args[i])));
    if (hit) return hit.out;
    runs += 1;
    const out = build(...args);
    kept = [{args, out}, ...kept].slice(0, size);
    return out;
  };
  return Object.assign(get, {runs: () => runs});
}
