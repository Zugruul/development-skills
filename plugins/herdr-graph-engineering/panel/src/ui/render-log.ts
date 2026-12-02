// HERDR_GRAPH_PANEL_RENDER_LOG=<file>: one line per Ink render, with its time,
// the last cause noted before it (snapshot, intent, hover, resize; timer when
// none was), the frame height against the pane rows, and whether Ink cleared
// the whole screen for it. Nothing is written when the variable is unset.

import {appendFileSync} from 'node:fs';

export type RenderCause = 'snapshot' | 'intent' | 'hover' | 'resize' | 'timer';

let cause: RenderCause | null = null;
let frameHeight = 0;

/** Notes what asked for the next render; the last note before a render wins. */
export function noteCause(c: RenderCause): void {
  cause = c;
}

/** Notes the height the App gave its root box (the frame Ink draws). */
export function noteFrame(height: number): void {
  frameHeight = height;
}

/** Ink's whole-screen clear (ansi-escapes clearTerminal starts with erase screen). */
export const CLEAR_SCREEN = '\x1b[2J';

/**
 * Starts the log on `file`: wraps stdout.write to see a clear, and returns
 * the onRender hook that writes the line once Ink has written the frame.
 */
export function startRenderLog(file: string, stdout: NodeJS.WriteStream): () => void {
  let cleared = false;
  const write = stdout.write.bind(stdout) as (...args: unknown[]) => boolean;
  stdout.write = ((chunk: unknown, ...rest: unknown[]) => {
    if (typeof chunk === 'string' && chunk.includes(CLEAR_SCREEN)) cleared = true;
    return write(chunk, ...rest);
  }) as typeof stdout.write;
  return () => {
    const c = cause ?? 'timer';
    cause = null;
    // Ink writes a full-screen frame in the same call, after onRender
    setImmediate(() => {
      const line = `${new Date().toISOString()} cause=${c} frame=${frameHeight} rows=${stdout.rows ?? 0} cleared=${cleared ? 'yes' : 'no'}\n`;
      cleared = false;
      try { appendFileSync(file, line); } catch { /* a log that cannot be written never stops the panel */ }
    });
  };
}
