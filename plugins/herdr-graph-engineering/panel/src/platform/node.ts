// The Node platform: the calls the Ink panel made before the platform interface, unchanged.

import {createHash} from 'node:crypto';
import {basename, dirname, isAbsolute, join} from 'node:path';
import type {Platform} from './types.js';

export const nodePlatform: Platform = {
  pathJoin: (...parts) => join(...parts),
  isAbsolute: (path) => isAbsolute(path),
  basename: (path) => basename(path),
  dirname: (path) => dirname(path),
  sha256Hex: (text) => createHash('sha256').update(text, 'utf8').digest('hex'),
  utf8Bytes: (text) => Buffer.byteLength(text, 'utf8'),
  later: (ms, fn) => { setTimeout(fn, ms).unref?.(); },
  env: (name) => process.env[name],
};
