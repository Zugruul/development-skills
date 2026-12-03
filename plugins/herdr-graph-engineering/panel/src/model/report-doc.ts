// A report file as the report tab knows it: still being read, read (perhaps cut at the
// limit), or refused with a reason. source/report-reader.ts makes them; the views read them.

export type ReportDoc =
  | {readonly path: string; readonly state: 'reading'}
  | {readonly path: string; readonly state: 'ok'; readonly text: string; readonly cut: boolean; readonly size: number}
  | {readonly path: string; readonly state: 'error'; readonly reason: string};
