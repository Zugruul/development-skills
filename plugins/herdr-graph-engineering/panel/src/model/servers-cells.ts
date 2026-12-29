// The SERVERS section and the detail of one server as lines of cells (option B, list and detail pane).
// The views draw these lines and state/hit.ts tests a click against the same ones.

import {fit} from './derive.js';
import {fitSegs, seg, type ColorName, type Line, type Seg} from './lines.js';
import {foldSign, type Row} from './row-model.js';
import {hostPort, itemMark, serverName, serverPorts, serverProject, serverVersion, type ItemMark, type ServerState, type ServerStateName} from './servers.js';
import type {Server} from './types.js';

export type ServerRow = Extract<Row, {kind: 'server'}>;

export const STATE_MARK: Readonly<Record<ServerStateName, string>> = {up: '●', down: '×', unknown: '?', ended: '–'};
export const STATE_COLOR: Readonly<Record<ServerStateName, ColorName>> = {up: 'green', down: 'red', unknown: 'amber', ended: 'grey'};
export const SERVER_DELETE = '[delete]';
export const SERVER_CONFIRM = '[confirm deletion?]';
export const ADD_ONE = 'add one: servers.sh add --type T --id I';
/** The footer line of a narrow list with the cursor on a server. */
export const SERVER_LIST_HINT = 'Enter shows the detail · o opens the first link';

const width = (l: Line): number => l.reduce((n, s) => n + s.text.length, 0);
/** `left`, then `right` at the end of the row; the left part must fit before it. */
export const ends = (left: Line, right: Line, w: number): Line => [...left, seg(' '.repeat(Math.max(1, w - width(left) - width(right)))), ...right];

/** The counts of the header, in this order. */
const COUNTS: readonly ServerStateName[] = ['up', 'down', 'unknown', 'ended'];
/** The counts that go, one at a time, while the line is too narrow; down never goes before these. */
const DROP: readonly ServerStateName[] = ['ended', 'unknown', 'up'];

/** "SERVERS (8) ▾      5 up · 1 down · 2 unknown", the down count in its colour; the same line, with ▸, is all that a folded section shows. selected: the cursor is on it. */
export function serversHeadLine(row: Extract<Row, {kind: 'servershead'}>, w: number, selected = false): Line {
  const left: Line = [...(selected ? [seg('› ', 'fg')] : []), seg(`SERVERS (${row.count})`, 'cyan', true), seg(foldSign(row.fold), 'grey')];
  const counts = (names: readonly ServerStateName[]): Line => names.flatMap((s, i): Seg[] => [...(i ? [seg(' · ', 'grey')] : []), seg(`${row.states[s]} ${s}`, s === 'down' ? STATE_COLOR.down : 'grey')]);
  let shown: readonly ServerStateName[] = COUNTS.filter((s) => row.states[s] > 0);
  for (const s of DROP) if (width(left) + 1 + width(counts(shown)) > w) shown = shown.filter((x) => x !== s);
  const right = counts(shown);
  return right.length && width(left) + 1 + width(right) <= w ? ends(left, right, w) : left;
}

const countText = (row: {readonly done: number; readonly total: number}): string => (row.total === 0 ? '' : `${row.done}/${row.total}${row.done === row.total ? ' ✓' : ''}`);

/** The columns of the [confirm deletion?] of a row that waits for it: at the right end. */
export const serverConfirmCols = (w: number): {readonly from: number; readonly to: number} => ({from: Math.max(0, w - SERVER_CONFIRM.length), to: w});

/** "  :4300 :4000 udp +2" in at most `room` columns, each port of a link a link, the others plain text; nothing when not one port fits. */
function portSegs(s: Server, room: number): Line {
  const ports = serverPorts(s);
  for (let n = ports.length; n > 0; n--) {
    const line: Line = [...ports.slice(0, n).flatMap((p, i): Seg[] => [seg(i ? ' ' : '  '), p.url === undefined ? seg(`:${p.port} ${p.proto}`, 'grey') : {...seg(`:${p.port}`, 'blue'), open: p.url}]),
      ...(n < ports.length ? [seg(` +${ports.length - n}`, 'grey')] : [])];
    if (width(line) <= room) return line;
  }
  return [];
}

/** "› ● local - feat-search  :4300      2/5": the ports get the room that the whole name leaves; button: what a row that waits for its deletion shows in place of the count. */
export function serverRowLine(row: ServerRow, selected: boolean, w: number, armed: boolean): {readonly line: Line; readonly button: string} {
  const right = armed ? SERVER_CONFIRM : row.state.state === 'ended' ? 'ended' : countText(row);
  const room = Math.max(1, w - 4 - (right ? right.length + 1 : 0));
  const full = serverName(row.server);
  const name = fit(full, room);
  const left: Line = [seg(selected ? '› ' : '  '), seg(STATE_MARK[row.state.state], STATE_COLOR[row.state.state]), seg(' '), seg(name, selected ? 'fg' : 'grey'),
    ...(name === full ? portSegs(row.server, room - name.length) : [])];
  const tail: Line = armed || !right ? [] : [seg(right, row.total > 0 && row.done === row.total ? 'green' : 'grey')];
  return {line: ends(left, tail, armed ? w - right.length : w), button: armed ? right : ''};
}

export interface ServerDrawn {
  /** The lines of the detail, above its last row. */
  readonly lines: readonly Line[];
  /** The first and the last line of each stop (model/servers.ts serverStops). */
  readonly first: readonly number[];
  readonly last: readonly number[];
  /** The last row: the keys, and [delete]. */
  readonly bar: Line;
}

export interface ServerDrawOptions {
  readonly server: Server;
  readonly state: ServerState;
  readonly done: number;
  readonly total: number;
  readonly width: number;
  /** The stop of the cursor; -1: none (the preview beside the list). */
  readonly cursor: number;
  readonly place: 'preview' | 'beside' | 'whole';
  readonly armed: boolean;
  /** The items whose tick is on its way. */
  readonly busy: ReadonlySet<number>;
}

const BOX: Readonly<Record<ItemMark, string>> = {done: '[x]', before: '[~]', open: '[ ]', cannot: ' – '};
const BOX_COLOR: Readonly<Record<ItemMark, ColorName>> = {done: 'green', before: 'amber', open: 'fg', cannot: 'dim'};
const OPEN = '[open]';
const COPY = '[copy]';

/** The detail of one server. */
export function serverDetail(o: ServerDrawOptions): ServerDrawn {
  const {server: s, state, width: w} = o;
  const ports = s.ports ?? [];
  const lines: Line[] = [];
  const first: number[] = [];
  const last: number[] = [];
  const word = `${STATE_MARK[state.state]} ${state.state}`;
  const count = countText(o);
  const right: Line = [seg(word, STATE_COLOR[state.state]), ...(count ? [seg(` ${count}`, 'grey')] : [])];
  lines.push(ends([seg(fit(serverName(s), Math.max(1, w - width(right) - 1)), 'fg', true)], right, w));
  lines.push(...fitSegs([seg([serverProject(s), s.lane ? `lane ${s.lane}` : 'no lane', s.version ? `version ${serverVersion(s)}` : 'no version'].filter(Boolean).join(' · '), 'grey')], w));
  if (state.state !== 'up') lines.push(...fitSegs([seg(state.why, STATE_COLOR[state.state]), ...(state.state === 'unknown' && s.links.length + ports.length ? [seg(' · r checks again', 'dim')] : [])], w));
  if (s.links.length || !ports.length) lines.push([], [seg('LINKS', 'cyan', true)]);
  if (!s.links.length && !ports.length) lines.push([seg('  no link', 'dim')]);
  const labels = Math.min(Math.max(0, ...[...s.links, ...ports].map((l) => l.label.length)), Math.max(4, Math.floor(w / 4)));
  s.links.forEach((l, at) => {
    const on = at === o.cursor;
    const lead = `${on ? '›' : ' '}${fit(l.label, labels).padEnd(labels)} `;
    const room = Math.max(1, w - lead.length - OPEN.length - COPY.length - 2);
    const url = fit(l.url, room);
    first.push(lines.length);
    last.push(lines.length);
    lines.push(mark([{...seg(lead, on ? 'fg' : 'grey'), server: {act: 'select', at}}, {...seg(url, 'blue'), open: l.url, server: {act: 'open', at}}, seg(' '.repeat(room - url.length + 1)),
      {...seg(OPEN, 'blue'), server: {act: 'open', at}}, seg(' '), {...seg(COPY, 'blue'), server: {act: 'copy', at}}], on));
  });
  if (ports.length) lines.push([], [seg('PORTS', 'cyan', true)]);
  ports.forEach((p, n) => {
    const at = s.links.length + n;
    const on = at === o.cursor;
    const select = {act: 'select', at} as const;
    const lead = `${on ? '›' : ' '}${fit(p.label, labels).padEnd(labels)} `;
    const room = Math.max(1, w - lead.length - COPY.length - 1);
    const text = fit(`${hostPort(p)} ${p.proto}`, room);
    first.push(lines.length);
    last.push(lines.length);
    // no [open]: it is no web page
    lines.push(mark([{...seg(lead, on ? 'fg' : 'grey'), server: select}, {...seg(text, 'fg'), server: select}, seg(' '.repeat(room - text.length + 1)), {...seg(COPY, 'blue'), server: {act: 'copy', at}}], on));
  });
  const done = o.total ? `${o.done} of ${o.total} done` : '';
  lines.push([], ends([seg('TO TEST', 'cyan', true)], [seg(done, 'grey')], w));
  if (!s.items.length) lines.push([seg('  nothing to test yet', 'dim')]);
  s.items.forEach((i, n) => {
    const at = s.links.length + ports.length + n;
    const on = at === o.cursor;
    const m = itemMark(s, i);
    const select = {act: 'select', at} as const;
    const note = m === 'cannot' ? `cannot be tested here: ${i.cannot || 'no reason given'}` : m === 'before' ? 'tested on the version before' : '';
    const body = fitSegs([{...seg(i.text, m === 'cannot' || m === 'done' ? 'grey' : 'fg'), server: select}], Math.max(4, w - 5));
    const start = lines.length;
    body.forEach((b, j) => {
      const box: Line = j ? [seg('     ')] : [seg(on ? '›' : ' ', 'fg'), {...seg(o.busy.has(i.id) ? '[…]' : BOX[m], BOX_COLOR[m]), ...(m === 'cannot' ? {} : {server: {act: 'tick' as const, at}})}, seg(' ')];
      const full = [...box, ...b];
      // the note at the right end of a one-line item when it fits there, else on lines of its own
      const beside = note && body.length === 1 && width(full) + note.length + 2 <= w;
      lines.push(mark(beside ? ends(full, [{...seg(note, 'dim'), server: select}], w) : full, on));
      if (note && !beside && j === body.length - 1) for (const l of fitSegs([{...seg(note, 'dim'), server: select}], Math.max(4, w - 7))) lines.push(mark([seg('       '), ...l], on));
    });
    first.push(start);
    last.push(lines.length - 1);
  });
  return {lines, first, last, bar: barLine(o)};
}

/** The row of the cursor in the colour of a selected row. */
const mark = (l: Line, on: boolean): Line => (on ? l.map((s): Seg => ({...s, bg: 'select'})) : l);

/** "Esc back · Space tick · o open · y copy      [delete]"; the keys give way to the button. */
function barLine(o: ServerDrawOptions): Line {
  const keys = o.place === 'preview' ? 'Tab to the detail · Space tick · o open · y copy' : `Esc back · Space tick · o open · y copy`;
  const text = o.armed ? SERVER_CONFIRM : SERVER_DELETE;
  return ends([seg(fit(keys, Math.max(0, o.width - text.length - 1)), 'dim')], [{...seg(text, 'blue'), server: {act: 'delete', at: 0}}], o.width);
}
