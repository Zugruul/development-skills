// The INGESTION group as data (references/ingest.md, the approved preview): the order of the ingest
// lanes by source group (github, jira, clickup, then custom source slugs), the text and tone of each
// cell (buffer fill, items consumed today, the lane it fed, the last fetch), the scope and error
// lines, the summary outside the group, and whether a lane can be stopped or closed.
// model/ingest-cells.ts lays the line out in columns.

import {checkText} from './monitor.js';
import type {Lane} from './types.js';

/** The source groups shown first, in this order; custom source slugs follow, sorted. */
const SOURCE_ORDER: readonly string[] = ['github', 'jira', 'clickup'];

/** The rank of a source slug: the three presets first, then the rest by name. */
export function sourceRank(source: string): number {
  const i = SOURCE_ORDER.indexOf(source);
  return i < 0 ? SOURCE_ORDER.length : i;
}

/** The ingest lanes of the group in display order: by source group, then by name. */
export function ingestOrder(lanes: readonly Lane[]): Lane[] {
  const src = (l: Lane): string => l.ingest?.source ?? '';
  return [...lanes].sort((a, b) => sourceRank(src(a)) - sourceRank(src(b)) || src(a).localeCompare(src(b)) || a.lane.localeCompare(b.lane));
}

/** The "fed" cell: the open proposal, else the lanes it fed, else "-". */
export function fedText(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  if (g.proposal) return '1 waits in NEEDS';
  if (!g.fed.length) return '-';
  return g.fed.length === 1 ? (g.fed[0]?.lane ?? '-') : `${g.fed[0]?.lane ?? ''} +${g.fed.length - 1}`;
}

/** The tone of the buffer cell: red while the fetch fails, amber below refill-below, else normal. */
export function bufferTone(l: Lane): 'red' | 'amber' | 'normal' {
  const g = l.ingest;
  if (!g) return 'normal';
  if (g.error) return 'red';
  return g.buffer.count < g.buffer.refill_below ? 'amber' : 'normal';
}

/** The scope line under an ingest row: what it reads (scope and query). */
export function scopeText(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  const what = [g.scope, g.query].filter((s) => s !== '').join(' · ');
  return what || `${g.source}/${g.instance}`;
}

/** The red error line of a failing ingest lane, or "". */
export function errorText(l: Lane): string {
  const e = l.ingest?.error;
  if (!e) return '';
  return `✗ ${e.text} · ${e.fails} fail${e.fails === 1 ? '' : 's'} · next ${checkText(l.ingest?.next_fetch ?? null)}`;
}

/** The row facts of an ingest lane in one line, for one shown outside its group (NEEDS YOU, DONE). */
export function ingestSummary(l: Lane): string {
  const g = l.ingest;
  if (!g) return '';
  return `↓ ingesting ${g.source}/${g.instance}: buffer ${g.buffer.count}/${g.buffer.size} · today ${g.today} · mode ${g.mode}`
    + (g.proposal ? ` · proposes ${g.proposal.id}` : '') + (g.stopped ? ' · stopped by the user' : '');
}

/** A lane the panel can stop or close as an ingest lane: pattern ingest, in INGESTION or DONE, also under NEEDS YOU. */
export function closableIngest(l: Lane): boolean {
  if (l.pattern_name !== 'ingest') return false;
  const where = l.section === 'needs' ? (l.base_section ?? l.state ?? '') : l.section;
  return where === 'ingestion' || where === 'monitoring' || where === 'done';
}
