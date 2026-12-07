// The platform interface (phase GP): the only things the panel model and state code need from their
// host. The Ink panel runs them with platform/node.ts (today's Node calls); the Herdr app mod runs
// them with platform/mod.ts (pure JS). model/ and state/ never touch Node directly
// (tests/section-panel-ink.sh, "ink panel lint").

export interface Platform {
  /** Path helpers with the results of node:path (join, isAbsolute, basename without a suffix, dirname). */
  pathJoin(...parts: string[]): string;
  isAbsolute(path: string): boolean;
  basename(path: string): string;
  dirname(path: string): string;
  /** SHA-256 of the UTF-8 bytes of text, lower-case hex. */
  sha256Hex(text: string): string;
  /** The length of text in UTF-8 bytes (a lone surrogate counts as U+FFFD, 3 bytes, as in Node). */
  utf8Bytes(text: string): number;
  /** Runs fn once after ms milliseconds; the timer never keeps the process alive. */
  later(ms: number, fn: () => void): void;
  /** An environment value of the panel's pane, or undefined. */
  env(name: string): string | undefined;
}
