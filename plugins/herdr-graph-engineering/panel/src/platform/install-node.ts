// Sets the Node platform. The Ink entry (main.tsx) imports this first; the test and capture bundles
// inject it (package.json, esbuild --inject).

import {usePlatform} from './index.js';
import {nodePlatform} from './node.js';

usePlatform(nodePlatform);
