// A test's time budget in ms. PANEL_TEST_TIME_SCALE (default 1) multiplies it: tests/section-panel-ink.sh
// sets it when it runs a failed test once more, because host load can make a first run late.
export const budget = (ms: number): number => ms * (Number(process.env.PANEL_TEST_TIME_SCALE) || 1);
