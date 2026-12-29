// The servers of the SERVERS section (scripts/servers.sh writes servers.json and servers-state.json):
// how the two files are read, the state shown, the count of the test list, and what the cursor of the
// detail stops at. The state rules are those of scripts/src/servers.sh (state_of, count).
// Data module (panel/module-kinds.txt): it imports only data modules.

import {cleanText} from './clean.js';
import {ID_SEP} from './row-model.js';
import type {Server, ServerItem, ServerLink, ServerPortEntry, ServerResult} from './types.js';

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const list = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.filter(isObject) : []);
const stored = (v: unknown): string => (typeof v === 'string' ? v : '');
/** A text of the file as one line that is safe to draw. */
const line = (v: unknown): string => cleanText(stored(v)).replace(/\n/g, ' ');

/** An http or https URL with no user in it and only characters of a URL. */
const WEB_URL = /^https?:\/\/([A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?([/?#][-A-Za-z0-9._~:/?#[\]@!$&'()*+,;=%]*)?$/i;

/** The URL as an opener or the clipboard gets it, or null when it is no web URL. The characters that a shell or PowerShell reads (an opener on WSL can be one) go as %xx: the page is the same. */
export function webUrl(url: string): string | null {
  if (url.length > 2000 || !WEB_URL.test(url)) return null;
  return url.replace(/[$'()]/g, (c) => `%${c.charCodeAt(0).toString(16)}`);
}

const HOST = /^([A-Za-z0-9._-]{1,253}|\[[0-9A-Fa-f:.]+\])$/;
const HOST_AND_PORT = /^([A-Za-z0-9._-]{1,253}|\[[0-9A-Fa-f:.]+\]):[0-9]{1,5}$/;
/** What the clipboard gets: a web link, or the host:port of a server that is not a web page; null for another text. */
export const copyable = (text: string): string | null => (HOST_AND_PORT.test(text) ? text : webUrl(text));

/** The document of one of the two files; throws when it is not version 1. */
function document(text: string, key: string): Record<string, unknown>[] {
  const data: unknown = JSON.parse(text);
  if (!isObject(data) || data['v'] !== 1 || !Array.isArray(data[key])) throw new Error('not version 1');
  return list(data[key]);
}

/** The servers of servers.json; throws when the file is not one. An entry, link or item that cannot be used is left out. The texts that name a server in a command stay as stored (types.ts Server). */
export function parseServers(text: string): Server[] {
  return document(text, 'servers').flatMap((s): Server[] => {
    const type = stored(s['type']);
    const id = stored(s['id']);
    if (!type || !id) return [];
    const links = list(s['links']).flatMap((l): ServerLink[] =>
      (typeof l['url'] === 'string' && webUrl(l['url']) !== null ? [{label: line(l['label']) || 'app', url: l['url'], check: l['check'] === true}] : []));
    const ports = list(s['ports']).flatMap(({label, host, port, proto, check}): ServerPortEntry[] =>
      (typeof host === 'string' && HOST.test(host) && typeof port === 'number' && Number.isInteger(port) && port >= 1 && port <= 65535 && (proto === 'udp' || proto === 'tcp')
        ? [{label: line(label) || 'port', host, port, proto, check: check === true}] : []));
    const items = list(s['items']).flatMap((i): ServerItem[] => {
      if (typeof i['id'] !== 'number') return [];
      const tick = i['tick'];
      return [{id: i['id'], text: line(i['text']), cannot: typeof i['cannot'] === 'string' ? line(i['cannot']) : null,
        tick: isObject(tick) ? {version: stored(tick['version']), at: line(tick['at'])} : null}];
    });
    return [{type, id, project: stored(s['project']), repo: stored(s['repo']), worktree: stored(s['worktree']),
      lane: line(s['lane']), version: stored(s['version']), until: line(s['until']), links, items,
      ...(ports.length ? {ports} : {}), ...(stored(s['started']) ? {started: line(s['started'])} : {})}];
  });
}

/** The check results of servers-state.json; throws when the file is not one. */
export function parseResults(text: string): ServerResult[] {
  return document(text, 'results').flatMap((r): ServerResult[] => {
    const {how, state} = r;
    if ((how !== 'port' && how !== 'http' && how !== 'socket') || (state !== 'up' && state !== 'down' && state !== 'unknown') || typeof r['url'] !== 'string') return [];
    return [{how, url: r['url'], state, why: line(r['why']), at: line(r['at']), denied: r['denied'] === true, ...(stored(r['started']) ? {started: line(r['started'])} : {})}];
  });
}

export type ServerStateName = 'up' | 'down' | 'unknown' | 'ended';
export interface ServerState {
  readonly state: ServerStateName;
  readonly why: string;
}

/** A result older than this is not the state any more. */
const STALE_MS = 300_000;

/** What the cursor of the detail stops at: the links, the ports, then the items. */
export type ServerStop = {readonly kind: 'link'; readonly link: ServerLink} | {readonly kind: 'port'; readonly port: ServerPortEntry} | {readonly kind: 'item'; readonly item: ServerItem};
const addresses = (s: Server): Exclude<ServerStop, {kind: 'item'}>[] => [...s.links.map((link) => ({kind: 'link' as const, link})), ...(s.ports ?? []).map((port) => ({kind: 'port' as const, port}))];
export const serverStops = (s: Server): ServerStop[] => [...addresses(s), ...s.items.map((item) => ({kind: 'item' as const, item}))];

/** What gives the state: the link or the port with the check, else the first link, else the first port. */
export function serverGate(s: Server): Exclude<ServerStop, {kind: 'item'}> | undefined {
  const all = addresses(s);
  return all.find((a) => (a.kind === 'link' ? a.link : a.port).check) ?? all[0];
}
export const hostPort = (p: ServerPortEntry): string => `${p.host}:${p.port}`;

/** The state shown at a time (ms). */
export function serverState(s: Server, results: readonly ServerResult[], now: number): ServerState {
  if (s.until && Date.parse(s.until) <= now) return {state: 'ended', why: `ended ${s.until}`};
  const gate = serverGate(s);
  if (!gate) return {state: 'unknown', why: 'no link'};
  const [how, url] = gate.kind === 'port' ? ['socket', `${gate.port.proto}://${hostPort(gate.port)}`] : [s.type === 'local' ? 'port' : 'http', gate.link.url];
  const r = results.find((x) => x.how === how && x.url === url);
  if (!r || (r.started ?? '') < (s.started ?? '')) return {state: 'unknown', why: 'not checked yet'};
  if (r.denied) return {state: 'unknown', why: r.why};
  const age = now - Date.parse(r.at);
  if (!(age <= STALE_MS)) return {state: 'unknown', why: Number.isNaN(age) ? 'not checked yet' : `last check ${Math.floor(age / 60_000)} min ago`};
  return {state: r.state, why: r.why};
}

export type ItemMark = 'done' | 'before' | 'open' | 'cannot';
/** An item of the test list: done for this version, tested on the version before, open, or not testable here. */
export function itemMark(s: Server, i: ServerItem): ItemMark {
  if (i.cannot !== null) return 'cannot';
  return !i.tick ? 'open' : i.tick.version === s.version ? 'done' : 'before';
}

/** The items done of the ones that can be tested. */
export function serverCount(s: Server): {readonly done: number; readonly total: number} {
  const marks = s.items.map((i) => itemMark(s, i)).filter((m) => m !== 'cannot');
  return {done: marks.filter((m) => m === 'done').length, total: marks.length};
}

/** The name, the project and the version as they are drawn, or put in a message. */
export const serverName = (s: Pick<Server, 'type' | 'id'>): string => line(`${s.type} - ${s.id}`);
export const serverProject = (s: Server): string => line(s.project);
export const serverVersion = (s: Server): string => line(s.version);

/** A host that is this computer or a private address (scripts/src/servers.sh local_host). */
const LOCAL_HOST = /^(([^.]+\.)*localhost|0\.0\.0\.0|(127|10)(\.\d{1,3}){3}|(192\.168|169\.254|172\.(1[6-9]|2\d|3[01]))(\.\d{1,3}){2}|\[(::1?|(f[cd][0-9a-f]{2}|fe[89ab][0-9a-f]):[0-9a-f:.]*)\])$/i;
const HOST_PORT = /^http(s?):\/\/(\[[^\]]*\]|[^/:?#]+)(?::(\d+))?/i;

export interface ServerPort {
  readonly port: number;
  /** The link that a press opens; a port of a server that is not a web page has none. */
  readonly url?: string;
  readonly proto?: ServerPortEntry['proto'];
}
/** The ports of a server: of a local one those of its links, each one time with its first link (a link of another host gives none), then those that are no web page, with their protocol. */
export function serverPorts(s: Server): ServerPort[] {
  const out: ServerPort[] = [];
  for (const {url} of s.type === 'local' ? s.links : []) {
    const [, tls, host, written] = HOST_PORT.exec(url) ?? [];
    if (!host || !LOCAL_HOST.test(host)) continue;
    const port = Number(written ?? (tls ? 443 : 80));
    if (port >= 1 && port <= 65535 && !out.some((p) => p.port === port)) out.push({port, url});
  }
  for (const {port, proto} of s.ports ?? []) if (!out.some((p) => p.port === port && (p.proto ?? 'tcp') === proto)) out.push({port, proto});
  return out;
}

const ROW_LEAD = 'V';
/** The id of a server's row, and its identity: a local server by its repository, each other one by its project. */
export const serverRowId = (s: Server): string => [`${ROW_LEAD}${s.type}`, s.id, s.type === 'local' ? s.repo : s.project].join(ID_SEP);
export const isServerRowId = (id: string | null): id is string => id !== null && id.startsWith(ROW_LEAD);

/** Whether the filter finds a server: by its name, its project or its lane. */
export function serverMatches(s: Server, filter: string): boolean {
  const f = filter.toLowerCase();
  return [serverName(s), serverProject(s), s.lane].some((t) => t.toLowerCase().includes(f));
}
