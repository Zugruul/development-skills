// Draws a guided set-up. The lines come from screen.ts, and the keys go to the set-up directly (terminal.tsx).

import {Box, Text, useStdout} from 'ink';
import {useCallback, useEffect, useState, useSyncExternalStore, type ReactElement} from 'react';
import {screen} from './screen.js';
import type {Setup} from './setup.js';

export function App({setup, size}: {setup: Setup; size?: {columns: number; rows: number}}): ReactElement {
  // the revision, not the state: what goes on and off in one turn is a change too
  useSyncExternalStore(useCallback((f: () => void) => setup.subscribe(f), [setup]), () => setup.revision);
  const {stdout} = useStdout();
  const [, again] = useState(0);
  useEffect(() => {
    const f = (): void => again((n) => n + 1);
    stdout.on('resize', f);
    return () => { stdout.off('resize', f); };
  }, [stdout]);
  const lines = screen(setup, size?.columns ?? stdout.columns ?? 80, size?.rows ?? stdout.rows ?? 24);
  return (
    <Box flexDirection="column">
      {lines.map((l, i) => (
        <Text key={i} wrap="truncate">
          {l.length ? l.map((s, k) => <Text key={k} color={s.color} bold={s.bold} dimColor={s.dim} inverse={s.inverse}>{s.t}</Text>) : ' '}
        </Text>
      ))}
    </Box>
  );
}
