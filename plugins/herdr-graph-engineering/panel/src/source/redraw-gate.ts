// The data pane's redraw scheduler (plan section 3, "Change detection"): a change asks for a redraw
// (poke); the redraw runs after a 250 ms debounce and at most once in 250 ms, so at most 4 redraws a
// second. No change: no redraw. Paused: no redraw; a change made while paused redraws once on resume.

export class RedrawGate {
  private dirty = false;
  private paused = false;
  private timer: NodeJS.Timeout | null = null;
  private last = 0;

  constructor(private readonly fire: () => void, private readonly gapMs = 250) {}

  poke(): void {
    this.dirty = true;
    this.arm();
  }

  pause(on: boolean): void {
    this.paused = on;
    if (!on) this.arm();
  }

  stop(): void {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
    this.dirty = false;
  }

  private arm(): void {
    if (this.timer || this.paused || !this.dirty) return;
    const wait = Math.max(this.gapMs - (Date.now() - this.last), 0);
    this.timer = setTimeout(() => {
      this.timer = null;
      if (this.paused || !this.dirty) return;
      this.dirty = false;
      this.last = Date.now();
      this.fire();
    }, Math.max(wait, Math.min(this.gapMs, 250)));
    this.timer.unref?.();
  }
}
