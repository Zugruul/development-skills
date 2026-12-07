// The mod platform: pure JS, for the Herdr app mod (no Node). The host gives a timer (the mod's
// cx.timer) and the pane's values (its props) in place of setTimeout and process.env.

import {modPath} from './paths.js';
import {sha256Hex} from './sha256.js';
import type {Platform} from './types.js';
import {utf8Encode, utf8Length} from './utf8.js';

export interface ModHost {
  /** Runs fn once after ms milliseconds. */
  readonly timer: (ms: number, fn: () => void) => void;
  /** The values env() gives, such as HERDR_TAB_ID. */
  readonly props?: Readonly<Record<string, string | undefined>>;
}

export function modPlatform(host: ModHost): Platform {
  const props = host.props ?? {};
  return {
    pathJoin: (...parts) => modPath.join(parts),
    isAbsolute: (path) => modPath.isAbsolute(path),
    basename: (path) => modPath.basename(path),
    dirname: (path) => modPath.dirname(path),
    sha256Hex: (text) => sha256Hex(utf8Encode(text)),
    utf8Bytes: (text) => utf8Length(text),
    later: (ms, fn) => host.timer(ms, fn),
    env: (name) => (Object.prototype.hasOwnProperty.call(props, name) ? props[name] : undefined),
  };
}
