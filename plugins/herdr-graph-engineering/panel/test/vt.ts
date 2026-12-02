// A small VT screen for PTY tests: it applies the output the panel writes
// (text, CR/LF, the CSI cursor and erase sequences Ink uses) to a grid of
// rows x cols, with auto-wrap and scrolling as a terminal does. SGR, private
// modes and OSC sequences (links, title, pointer shape) change no cell.
// One cell per code point: the panel draws no double-width text.

export class Screen {
  private grid: string[][];
  private r = 0;
  private c = 0;
  private wrapNext = false;

  constructor(readonly rows: number, readonly cols: number) {
    this.grid = Array.from({length: rows}, () => this.blank());
  }

  private blank(): string[] {
    return Array.from({length: this.cols}, () => ' ');
  }

  private lineFeed(): void {
    if (this.r === this.rows - 1) {
      this.grid.shift();
      this.grid.push(this.blank());
    } else this.r += 1;
  }

  private clampRow(r: number): number {
    return Math.max(0, Math.min(this.rows - 1, r));
  }

  write(data: string): void {
    const chars = Array.from(data);
    for (let i = 0; i < chars.length; i += 1) {
      const ch = chars[i] as string;
      if (ch === '\x1b') {
        const next = chars[i + 1];
        if (next === '[') {
          let j = i + 2;
          let params = '';
          while (j < chars.length && !/[@-~]/.test(chars[j] as string)) { params += chars[j]; j += 1; }
          this.csi(params, chars[j] ?? '');
          i = j;
        } else if (next === ']') {
          // OSC: up to BEL or ESC \
          let j = i + 2;
          while (j < chars.length && chars[j] !== '\x07' && !(chars[j] === '\x1b' && chars[j + 1] === '\\')) j += 1;
          i = chars[j] === '\x07' ? j : j + 1;
        } else i += 1;
        continue;
      }
      if (ch === '\r') { this.c = 0; this.wrapNext = false; continue; }
      if (ch === '\n') { this.c = 0; this.wrapNext = false; this.lineFeed(); continue; }
      if (ch < ' ' || ch === '\x7f') continue;
      if (this.wrapNext) { this.c = 0; this.lineFeed(); this.wrapNext = false; }
      (this.grid[this.r] as string[])[this.c] = ch;
      if (this.c === this.cols - 1) this.wrapNext = true;
      else this.c += 1;
    }
  }

  private csi(params: string, final: string): void {
    if (params.startsWith('?')) return;
    const nums = params.split(';').map((p) => Number(p) || 0);
    const n = Math.max(1, nums[0] ?? 0);
    this.wrapNext = final === 'K' || final === 'm' ? this.wrapNext : false;
    const row = this.grid[this.r] as string[];
    switch (final) {
      case 'A': this.r = this.clampRow(this.r - n); break;
      case 'B': this.r = this.clampRow(this.r + n); break;
      case 'C': this.c = Math.min(this.cols - 1, this.c + n); break;
      case 'D': this.c = Math.max(0, this.c - n); break;
      case 'E': this.r = this.clampRow(this.r + n); this.c = 0; break;
      case 'F': this.r = this.clampRow(this.r - n); this.c = 0; break;
      case 'G': this.c = Math.min(this.cols - 1, n - 1); break;
      case 'H': case 'f': this.r = this.clampRow(n - 1); this.c = Math.min(this.cols - 1, Math.max(1, nums[1] ?? 0) - 1); break;
      case 'J':
        if ((nums[0] ?? 0) === 2 || (nums[0] ?? 0) === 3) this.grid = Array.from({length: this.rows}, () => this.blank());
        else if ((nums[0] ?? 0) === 0) { row.fill(' ', this.c); for (let r = this.r + 1; r < this.rows; r += 1) this.grid[r] = this.blank(); }
        break;
      case 'K': {
        const mode = nums[0] ?? 0;
        if (mode === 0) row.fill(' ', this.c);
        else if (mode === 1) row.fill(' ', 0, this.c + 1);
        else row.fill(' ');
        this.wrapNext = false;
        break;
      }
      default: break;
    }
  }

  /** The screen's lines, trailing spaces cut. */
  lines(): string[] {
    return this.grid.map((r) => r.join('').trimEnd());
  }
}
