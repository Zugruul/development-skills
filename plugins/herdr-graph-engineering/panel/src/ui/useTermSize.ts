import {useStdout} from 'ink';
import {useEffect, useState} from 'react';
import {noteCause} from './render-log.js';

export interface Size {
  readonly columns: number;
  readonly rows: number;
}

/** The pane's size, updated on resize (SIGWINCH). `fixed` pins it (tests, captures). */
export function useTermSize(fixed?: Size): Size {
  const {stdout} = useStdout();
  const read = (): Size => fixed ?? {columns: stdout.columns || 80, rows: stdout.rows || 24};
  const [size, setSize] = useState<Size>(read);
  useEffect(() => {
    if (fixed) return undefined;
    const onResize = (): void => { noteCause('resize'); setSize(read()); };
    stdout.on('resize', onResize);
    return () => {
      stdout.off('resize', onResize);
    };
  }, [stdout, fixed]);
  return size;
}
