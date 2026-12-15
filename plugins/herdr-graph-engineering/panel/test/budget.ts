// A test's time budget in ms. PANEL_TEST_TIME_SCALE (default 1) multiplies it: tests/section-panel-ink.sh
// sets it when it runs a failed test once more, because host load can make a first run late.
export const budget = (ms: number): number => ms * (Number(process.env.PANEL_TEST_TIME_SCALE) || 1);

// The upper limit in ms of a wait for an event (a file change seen by a watch or a poll). Such a wait
// ends at the event, so the limit costs time only when the event never comes: it is long on purpose,
// because a busy CI machine can be seconds late. It is no time budget: a speed claim uses budget().
export const EVENT_LIMIT = 15_000;

// Waits until a mounted app has drawn what a key or a change asks for: at least `ms`, and at least one
// turn of the event loop for each 5 ms. On a busy machine one timer of 50 ms can fire before the draw;
// the turns cannot, because the draw runs between them.
export async function settle(ms: number): Promise<void> {
  const turns = Math.max(4, Math.ceil(ms / 5));
  for (let i = 0; i < turns; i++) await new Promise((r) => setTimeout(r, ms / turns));
}
