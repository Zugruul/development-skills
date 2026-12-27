// SERVERS (servers.sh, servers.json): the list and the detail pane of option B. The states none, one, eight,
// long name, down, ended and all ticked, in a narrow and a wide pane; tick, a refused late tick, copy, open,
// delete, cut texts, and a change of the files while the panel runs.
import assert from 'node:assert/strict';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {after, test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {FIXTURE} from '../src/model/fixture.js';
import {createRowsCache} from '../src/model/rows-cache.js';
import {monitorRows, type Row} from '../src/model/rows.js';
import {isSelectable, SERVERS_HEADER_ID} from '../src/model/row-model.js';
import {itemMark, parseResults, parseServers, serverCount, serverName, serverPorts, serverRowId, serverState, webUrl} from '../src/model/servers.js';
import {splitWidth} from '../src/model/layout.js';
import type {Lane, Server, ServerResult, ViewSnapshot} from '../src/model/types.js';
import {keyToIntent} from '../src/input/keys.js';
import {contextFor, type FullContext} from '../src/state/context.js';
import {effectTarget, INITIAL, interactiveAt, listScroll, update, type Effect, type PanelState} from '../src/state/hit.js';
import type {Intent} from '../src/state/intent.js';
import {serversHeadLine} from '../src/model/servers-cells.js';
import {createStore} from '../src/state/store.js';
import {mockEffects, realEffects, type Outcome} from '../src/source/effects.js';
import {readNeedsOpen, readServersOpen, writeGraphView, writeNeedsOpen, writeServersOpen} from '../src/source/ui-state.js';
import {KEY_HELP} from '../src/input/keys.js';
import {LiveSource} from '../src/source/live-source.js';
import {MockSource} from '../src/source/view-source.js';
import {App} from '../src/ui/App.js';
import {livePane} from './live-pane.js';
import type {Key} from 'ink';

const root = mkdtempSync(join(tmpdir(), 'panel-servers-'));
after(() => rmSync(root, {recursive: true, force: true}));
const strip = (s: string | undefined): string => (s ?? '').replace(/\x1b\]8;;[^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b\[[0-9;]*m/g, '');

const NOW = '2026-12-22T10:00:00Z';
const AT = '2026-12-22T09:59:00Z';
const item = (id: number, text: string, more: Partial<Server['items'][number]> = {}): Server['items'][number] => ({id, text, cannot: null, tick: null, ...more});
const tick = (version: string): {readonly tick: {readonly version: string; readonly at: string}} => ({tick: {version, at: AT}});
const srv = (type: string, id: string, more: Partial<Server> = {}): Server => ({type, id, project: 'shop', repo: '/r/shop', worktree: '', lane: '', version: 'v1', until: '',
  links: [{label: 'app', url: `http://127.0.0.1:3000/${id}`, check: false}], items: [], ...more});
const SEARCH = srv('local', 'feat-search', {lane: 'feat-search', version: 'a1b2c3',
  links: [{label: 'app', url: 'http://127.0.0.1:3000', check: true}, {label: 'pull request', url: 'https://git.example.test/shop/pull/12', check: false}],
  items: [item(1, 'Search finds a product', tick('a1b2c3')), item(2, 'Filter by price', tick('old')), item(3, 'Sort by newest'), item(4, 'Payment', {cannot: 'no test card'})]});
const res = (s: Server, state: ServerResult['state'], why = '', at = AT): ServerResult => ({how: s.type === 'local' ? 'port' : 'http', url: s.links[0]?.url ?? '', state, why, at, denied: false});
const FIX = srv('local', 'fix-login');
const LONG = srv('local', 'feat-invoice-export-for-the-yearly-tax-report-of-every-customer');
const ALL = srv('local', 'chore-deps', {items: [item(1, 'a', tick('v1')), item(2, 'b', tick('v1'))]});
const DEMO = srv('ephemeral', 'demo-7', {links: []});
const OLD = srv('ephemeral', 'pr-9', {until: '2026-12-22T09:00:00Z'});
const PR = srv('ephemeral', 'pr-1234');
const EU = srv('staging', 'eu-1');
const EIGHT = [SEARCH, PR, FIX, LONG, ALL, DEMO, OLD, EU];
const RESULTS = [res(SEARCH, 'up'), res(PR, 'up'), res(FIX, 'down', 'the port refuses the connection'), res(LONG, 'up'), res(ALL, 'up'), res(OLD, 'up'), res(EU, 'unknown', 'HTTP 404')];
const snapOf = (servers: readonly Server[], results: readonly ServerResult[] = RESULTS): ViewSnapshot => ({...FIXTURE, lanes: [], needs: [], now: NOW, servers: {servers, results}});

/** The panel without a terminal: its state, its context, the last effect. */
function panel(snap: ViewSnapshot, columns: number, rows = 40) {
  const rowsFor = createRowsCache();
  let state: PanelState = {...INITIAL, strip: false};
  let effect: Effect | null = null;
  const ctx = (): FullContext => contextFor(state, {snap, lanes: new Map<string, Lane>(snap.lanes.map((l) => [laneKey(l), l])), columns, paneRows: rows - 1, listWidth: splitWidth(columns).list, rowsFor});
  const send = (i: Intent): Effect | null => { [state, effect] = update(state, i, ctx()); return effect; };
  const p = {
    get state() { return state; },
    ctx, send,
    key: (input: string, key: Partial<Key> = {}): Effect | null => { const i = keyToIntent(input, key as Key, 'list'); return i ? send(i) : null; },
    pick(id: string): void { const at = ctx().rows.findIndex((r) => r.kind === 'server' && r.server.id === id); assert.ok(at >= 0, `no row ${id}`); while (ctx().rows[p.at()]?.id !== ctx().rows[at]?.id) { const was = state.cursorId; send({type: 'move', delta: 1}); if (state.cursorId === was) throw new Error('the cursor stopped'); } },
    at: (): number => ctx().rows.findIndex((r) => r.id === state.cursorId),
    /** The screen cell of a text in the drawn detail. */
    cell(text: string, nth = 0): {line: number; col: number} {
      const c = ctx();
      const d = c.layout.detail;
      const all = [...(c.server?.lines ?? []), c.server?.bar ?? []].map((l) => l.map((s) => s.text).join(''));
      const hits = all.flatMap((l, i) => { const col = l.indexOf(text); return col < 0 ? [] : [{i, col}]; });
      const h = hits[nth];
      assert.ok(d && h, `no ${text} in the detail:\n${all.join('\n')}`);
      return {line: h.i === all.length - 1 ? d.top + d.height - 1 : d.top + h.i, col: d.left + h.col + 1};
    },
    click(text: string, nth = 0): Effect | null { return send({type: 'click', ...p.cell(text, nth)}); },
  };
  return p;
}
const frame = (snap: ViewSnapshot, columns: number, rows = 30, initial: Partial<PanelState> = {}): string => {
  const app = render(<App source={new MockSource(snap, 0)} effects={mockEffects} size={{columns, rows}} initial={{strip: false, ...initial}} mouse={false} />);
  const out = strip(app.lastFrame());
  app.unmount();
  for (const l of out.split('\n')) assert.ok(l.length <= columns, `a line is wider than ${columns}: ${l}`);
  return out;
};
const idOf = (snap: ViewSnapshot, id: string): string => panel(snap, 60).ctx().rows.find((r) => r.kind === 'server' && r.server.id === id)?.id ?? '';

test('servers.json: a good entry is read, a bad part is left out, text is cleaned, and another version is refused', () => {
  const list = parseServers(JSON.stringify({v: 1, servers: [
    {type: 'local', id: 'a\u001b[31m', project: 'p', repo: '/r', links: [{label: 'app', url: 'http://127.0.0.1:1', check: true}, {label: 'bad', url: 'javascript:alert(1)'}, {label: 'user', url: 'http://u:p@h/'}, 5],
      items: [{id: 1, text: 'x', tick: {version: 'v', at: AT}}, {id: 'no'}, {id: 2, text: 'y', cannot: 'z'}]}, {type: '', id: 'x'}, 'no']}));
  assert.equal(list.length, 1);
  assert.equal(list[0]?.id, 'a\u001b[31m', 'the stored id: it names the server in a command');
  assert.equal(serverName(list[0] as Server), 'local - a[31m', 'the drawn name has no control character');
  assert.deepEqual(list[0]?.links.map((l) => l.label), ['app'], 'only http and https links, none with a user');
  assert.deepEqual(list[0]?.items.map((i) => [i.id, i.cannot]), [[1, null], [2, 'z']]);
  assert.equal(list[0]?.version, '');
  assert.throws(() => parseServers('{"v":2,"servers":[]}'));
  assert.throws(() => parseServers('{"v":1'));
  assert.deepEqual(parseResults(JSON.stringify({v: 1, results: [{how: 'port', url: 'u', state: 'up', why: '', at: AT}, {how: 'port', url: 'u', state: 'odd', at: AT}]})).map((r) => r.state), ['up']);
});

test('the state: the link with the check, else the first; ended first; an old result and no result are unknown', () => {
  const at = Date.parse(NOW);
  const st = (s: Server, r: readonly ServerResult[]) => serverState(s, r, at);
  assert.equal(st(SEARCH, RESULTS).state, 'up');
  const second = srv('ephemeral', 'x', {links: [{label: 'a', url: 'http://a.test', check: false}, {label: 'b', url: 'http://b.test', check: true}]});
  assert.equal(st(second, [{how: 'http', url: 'http://a.test', state: 'up', why: '', at: AT, denied: false}, {how: 'http', url: 'http://b.test', state: 'down', why: 'HTTP 500', at: AT, denied: false}]).state, 'down');
  assert.equal(st(OLD, RESULTS).state, 'ended');
  assert.deepEqual([st(DEMO, RESULTS).state, st(DEMO, RESULTS).why], ['unknown', 'no link']);
  assert.equal(st(PR, []).why, 'not checked yet');
  assert.equal(st(PR, [{...res(PR, 'up'), how: 'port'}]).why, 'not checked yet', 'a port result is not an http result');
  assert.deepEqual(st(PR, [res(PR, 'up', '', '2026-12-22T09:50:00Z')]), {state: 'unknown', why: 'last check 10 min ago'});
  assert.equal(st(PR, [{...res(PR, 'unknown', 'not permitted: servers.sh allow x', '2026-12-22T01:00:00Z'), denied: true}]).why, 'not permitted: servers.sh allow x');
});

test('the count: a tick counts for the current version only; an item that cannot be tested is not counted', () => {
  assert.deepEqual(serverCount(SEARCH), {done: 1, total: 3});
  assert.deepEqual(SEARCH.items.map((i) => itemMark(SEARCH, i)), ['done', 'before', 'open', 'cannot']);
});

test('webUrl: http and https only, and no character that a shell of the opener reads', () => {
  assert.equal(webUrl('http://127.0.0.1:3000/a?b=1&c=2#d'), 'http://127.0.0.1:3000/a?b=1&c=2#d');
  assert.equal(webUrl("https://h.test/$(x)'y"), 'https://h.test/%24%28x%29%27y');
  for (const bad of ['file:///etc/passwd', 'javascript:1', 'http://u@h/', 'http://h/a b', 'http://h/"x', 'http://h/\u001b', '-x', '']) assert.equal(webUrl(bad), null, bad);
});

test('eight servers: the header counts the states, each row has its mark, name and count, a long name is cut', () => {
  const out = frame(snapOf(EIGHT), 60);
  assert.match(out, /SERVERS \(8\) ▾ +4 up · 1 down · 2 unknown · 1 ended/);
  assert.match(out, /● local - feat-search {2}:3000 +1\/3/);
  assert.match(out, /× local - fix-login/);
  assert.match(out, /\? ephemeral - demo-7/);
  assert.match(out, /● local - chore-deps {2}:3000 +2\/2 ✓/);
  assert.match(out, /local - feat-invoice-export\S*…/);
  assert.match(out, /– ephemeral - pr-9 +ended/);
});

test('one server; no server: one line says how to add one; no servers part in the snapshot: no section', () => {
  assert.match(frame(snapOf([FIX]), 60), /SERVERS \(1\) ▾ +1 down/);
  const none = frame(snapOf([]), 60);
  assert.match(none, /SERVERS \(0\)/);
  assert.match(none, /add one: servers\.sh add --type T --id I/);
  const {servers: _s, ...rest} = snapOf([]);
  assert.doesNotMatch(frame(rest, 60), /SERVERS/);
  assert.equal(monitorRows(snapOf(EIGHT), {flipped: new Set(), allClosed: false, filter: '', width: 60}).some((r: Row) => r.kind === 'server' || r.kind === 'servershead'), false, 'not on the epics screen');
});

test('the section comes after the lanes and before NOTES; the filter finds a server by name, project and lane', () => {
  const snap: ViewSnapshot = {...FIXTURE, now: NOW, servers: {servers: EIGHT, results: RESULTS}, notes: [{session: 'g', name: 'n', entries: []}]};
  const kinds = panel(snap, 60).ctx().rows.flatMap((r) => (r.kind === 'header' ? [r.title] : r.kind === 'servershead' ? ['SERVERS'] : r.kind === 'noteshead' ? ['NOTES'] : []));
  assert.deepEqual(kinds.slice(-2), ['SERVERS', 'NOTES']);
  const found = (filter: string): string[] => createRowsCache()({snap, flipped: new Set(), allClosed: false, filter, width: 60}).flatMap((r) => (r.kind === 'server' ? [r.server.id] : []));
  assert.deepEqual(found('FIX-login'), ['fix-login']);
  assert.deepEqual(found('zzz'), []);
  assert.ok(panel(snap, 60).ctx().rows.filter((r) => r.kind === 'server').every(isSelectable));
});

test('a wide pane shows the selected server beside the list, with its links and its items', () => {
  const snap = snapOf(EIGHT);
  const out = frame(snap, 120, 30, {cursorId: idOf(snap, 'feat-search')});
  assert.match(out, /SERVERS \(8\) .*│ local - feat-search +● up 1\/3/);
  assert.match(out, /› ● local - feat-search {2}:3000 +1\/3 │/);
  assert.match(out, /shop · lane feat-search · version a1b2c3/);
  assert.match(out, /LINKS/);
  assert.match(out, /app +http:\/\/127\.0\.0\.1:3000 +\[open\] \[copy\]/);
  assert.match(out, /TO TEST +1 of 3 done/);
  assert.match(out, /\[x\] Search finds a product/);
  assert.match(out, /\[~\] Filter by price +tested on the version before/);
  assert.match(out, /\[ \] Sort by newest/);
  assert.match(out, /– {2}Payment +cannot be tested here: no test card/);
  assert.match(out, /Tab to the detail · Space tick · o open · y copy/);
});

test('a narrow pane: Enter shows the server on the whole pane, Esc goes back to the list', () => {
  const snap = snapOf(EIGHT);
  const at = {cursorId: idOf(snap, 'fix-login')};
  assert.match(frame(snap, 60, 30, at), /Enter shows the detail/);
  const out = frame(snap, 60, 30, {...at, mode: 'detail'});
  assert.match(out, /local - fix-login +× down/);
  assert.match(out, /the port refuses the connection/);
  assert.doesNotMatch(out, /SERVERS \(8\)/, 'no list above it');
  assert.match(out, /Esc back · Space tick · o open · y copy/);
  const p = panel(snap, 60);
  p.pick('fix-login');
  p.key('', {return: true});
  assert.equal(p.state.mode, 'detail');
  p.key('', {escape: true});
  assert.equal(p.state.mode, 'list');
  assert.equal(p.ctx().rows[p.at()]?.kind, 'server', 'the cursor stays');
});

test('no item and no link: the detail says so; a long item wraps, a long link is cut before its buttons', () => {
  const bare = srv('ephemeral', 'bare', {links: [], items: []});
  const long = srv('ephemeral', 'long', {links: [{label: 'app', url: `https://h.test/${'x'.repeat(200)}`, check: false}], items: [item(1, `${'word '.repeat(30)}end`)]});
  const snap = snapOf([bare, long]);
  const one = frame(snap, 60, 30, {cursorId: idOf(snap, 'bare'), mode: 'detail'});
  assert.match(one, /no link/);
  assert.match(one, /nothing to test yet/);
  const two = frame(snap, 60, 30, {cursorId: idOf(snap, 'long'), mode: 'detail'});
  assert.match(two, /https:\/\/h\.test\/x+… +\[open\] \[copy\]/);
  assert.match(two, /word end/);
});

test('in the detail: Space ticks and unticks, with the version on the screen; the arrows step the links and the items', () => {
  const p = panel(snapOf(EIGHT), 60);
  p.pick('feat-search');
  assert.equal(p.key(' '), null, 'in the list Space ticks nothing');
  p.key('', {return: true});
  assert.equal(p.key(' '), null, 'on a link Space ticks nothing');
  assert.match(p.state.message, /select an item/);
  p.key('j'); p.key('j');
  assert.deepEqual(p.key(' '), {type: 'serverTick', server: SEARCH, item: 1, text: 'Search finds a product', on: false});
  p.key('j');
  const again = p.key(' ');
  assert.ok(again?.type === 'serverTick' && again.on && again.item === 2, 'a tick of the version before is ticked again');
  p.key('j'); p.key('j');
  assert.equal(p.key(' '), null);
  assert.match(p.state.message, /cannot be tested here: no test card/);
  p.key('j');
  assert.equal(p.state.serverAt, 5, 'the cursor stops at the last item');
});

test('o opens and y copies the link at the cursor; on an item, the link that gives the state', () => {
  const p = panel(snapOf(EIGHT), 60);
  p.pick('feat-search');
  assert.equal(p.key('y'), null, 'in the list y copies nothing');
  p.key('', {return: true});
  p.key('j');
  assert.deepEqual(p.key('o'), {type: 'openUrl', url: 'https://git.example.test/shop/pull/12', web: true});
  assert.deepEqual(p.key('y'), {type: 'copyText', text: 'https://git.example.test/shop/pull/12', what: 'pull request'});
  p.key('G');
  assert.deepEqual(p.key('o'), {type: 'openUrl', url: 'http://127.0.0.1:3000', web: true});
  const none = panel(snapOf([DEMO]), 60);
  none.pick('demo-7');
  none.key('', {return: true});
  assert.equal(none.key('o'), null);
  assert.match(none.state.message, /no link/);
});

test('clicks: [open], [copy] and a box act, also in the wide preview; the pointer shows there', () => {
  const p = panel(snapOf(EIGHT), 120);
  p.pick('feat-search');
  assert.deepEqual(p.click('[open]', 1), {type: 'openUrl', url: 'https://git.example.test/shop/pull/12', web: true});
  assert.deepEqual(p.click('[copy]'), {type: 'copyText', text: 'http://127.0.0.1:3000', what: 'app'});
  const t = p.click('[ ]');
  assert.ok(t?.type === 'serverTick' && t.item === 3 && t.on);
  assert.equal(p.click('Filter by price'), null, 'a click on the text selects the item');
  assert.equal(p.state.serverAt, 3);
  const box = p.cell('[ ]');
  assert.equal(interactiveAt(p.state, box.line, box.col, p.ctx()), true);
  const title = p.cell('LINKS');
  assert.equal(interactiveAt(p.state, title.line, title.col, p.ctx()), false);
});

/** The list row of a server as drawn, and a click on a text of it. */
const rowText = (snap: ViewSnapshot, id: string, columns: number, more: Partial<PanelState> = {}): string => {
  const line = frame(snap, columns, 30, more).split('\n').find((l) => l.includes(`- ${id.slice(0, 8)}`));
  assert.ok(line !== undefined, `no row ${id}`);
  return line;
};
const link = (label: string, url: string): Server['links'][number] => ({label, url, check: false});
const PORTS = srv('local', 'my-feature', {links: [link('pull request', 'https://git.example.test:8443/1'), link('app', 'http://localhost:4300'), link('docs', 'http://localhost:4300/docs'), link('api', 'http://127.0.0.1:4301'), link('db', 'http://192.168.1.5:4302')],
  items: [item(1, 'a')]});

test('the ports of a local server: each one time, with its first link; none of another host; none when it is not local', () => {
  assert.deepEqual(serverPorts(PORTS), [{port: 4300, url: 'http://localhost:4300'}, {port: 4301, url: 'http://127.0.0.1:4301'}, {port: 4302, url: 'http://192.168.1.5:4302'}]);
  assert.deepEqual(serverPorts({...PORTS, type: 'staging'}), []);
  assert.deepEqual(serverPorts(DEMO), []);
  const of = (url: string): number[] => serverPorts(srv('local', 'x', {links: [link('a', url)]})).map((p) => p.port);
  assert.deepEqual(of('http://localhost/x'), [80], 'the port of the scheme');
  assert.deepEqual(of('HTTPS://LOCALHOST?x'), [443]);
  for (const h of ['[::1]', '[fd00::1]', '0.0.0.0', 'app.localhost', '10.1.2.3', '172.16.0.1', '172.31.0.1', '169.254.1.1']) assert.deepEqual(of(`http://${h}:81`), [81], h);
  for (const h of ['172.32.0.1', '11.0.0.1', 'localhost.example.test', '10.example.test']) assert.deepEqual(of(`http://${h}:81`), [], h);
  assert.deepEqual([...of('http://localhost:0'), ...of('http://localhost:70000')], [], 'no port has that number');
});

test('the row shows the ports; the last ones become +N; the name wins on a narrow panel', () => {
  const snap = snapOf([PORTS, PR], []);
  assert.match(rowText(snap, 'my-feature', 60), /\? local - my-feature {2}:4300 :4301 :4302 +0\/1/);
  assert.match(rowText(snap, 'my-feature', 40), /\? local - my-feature {2}:4300 \+2 +0\/1/);
  const narrow = rowText(snap, 'my-feature', 32);
  assert.match(narrow, /local - my-feature +0\/1/);
  assert.doesNotMatch(narrow, /[:+]\d/);
  assert.doesNotMatch(rowText(snap, 'pr-1234', 60), /:\d/);
  for (let w = 30; w < 70; w++) assert.doesNotMatch(rowText(snap, 'my-feature', w), /my-f\S*… +[:+]\d/, `no port beside a cut name: ${w}`);
});

test('one press on a port opens its first link at once; another part of the row does what it did; o opens the first link', () => {
  const p = panel(snapOf([PORTS, FIX, PR], []), 60);
  const at = (id: string, text: string): {line: number; col: number} => {
    const c = p.ctx();
    const r = c.rows.findIndex((x) => x.kind === 'server' && x.server.id === id);
    const col = `  ? ${serverName((c.rows[r] as Extract<Row, {kind: 'server'}>).server)}  :4300 :4301 :4302`.indexOf(text);
    assert.ok(r >= 0 && col >= 0);
    return {line: c.layout.listTop + r, col};
  };
  p.pick('fix-login');
  assert.deepEqual(p.send({type: 'click', ...at('my-feature', ':4300')}), {type: 'openUrl', url: 'http://localhost:4300', web: true}, 'also on a row that is not selected');
  assert.equal(p.state.mode, 'list', 'no detail screen');
  assert.deepEqual(p.send({type: 'click', ...at('my-feature', ':4301')}), {type: 'openUrl', url: 'http://127.0.0.1:4301', web: true});
  p.send({type: 'hover', ...at('my-feature', ':4301')});
  assert.equal(p.state.hoverLink, 'http://127.0.0.1:4301', 'the port shows that it can be pressed');
  p.send({type: 'hover', ...at('my-feature', 'my-f')});
  assert.equal(p.state.hoverLink, null);
  p.pick('fix-login');
  assert.equal(p.send({type: 'click', ...at('my-feature', 'my-f')}), null, 'the first click on the name selects');
  assert.equal(p.state.mode, 'list');
  assert.deepEqual(p.key('o'), {type: 'openUrl', url: 'https://git.example.test:8443/1', web: true});
  assert.equal(p.state.mode, 'list');
  p.send({type: 'click', ...at('my-feature', 'my-f')});
  assert.equal(p.state.mode, 'detail', 'the second one opens the detail');
  p.key('', {escape: true});
  assert.equal(p.send({type: 'click', line: at('pr-1234', 'pr-1').line, col: 26}), null, 'a server that is not local has no port to press');
  const none = panel(snapOf([DEMO]), 60);
  none.pick('demo-7');
  assert.equal(none.key('o'), null);
  assert.match(none.state.message, /no link/);
});

test('a row that asks for its deletion: a press on a port that shows opens it, one on a hidden port only cancels', () => {
  const press = (columns: number, col: number): readonly [Effect | null, string | null] => {
    const p = panel(snapOf([PORTS], []), columns);
    p.pick('my-feature');
    p.key('x');
    const e = p.send({type: 'click', line: p.ctx().layout.listTop + p.at(), col});
    return [e, p.state.noteArmed];
  };
  const col = '  ? local - my-feature  '.length;
  assert.deepEqual(press(70, col), [{type: 'openUrl', url: 'http://localhost:4300', web: true}, null]);
  assert.deepEqual(press(46, col), [null, null]);
});

const GAME = srv('local', 'game', {links: [], ports: [{label: 'game', host: '127.0.0.1', port: 4000, proto: 'udp', check: false}, {label: 'admin', host: '[::1]', port: 4001, proto: 'tcp', check: false}], items: [item(1, 'Two players join')]});
const gameRes = (state: ServerResult['state'], why: string): ServerResult => ({how: 'socket', url: 'udp://127.0.0.1:4000', state, why, at: AT, denied: false});

test('a server that is not a web page: its ports are read, a bad one is left out, and an old file has none', () => {
  const [s, old] = parseServers(JSON.stringify({v: 1, servers: [{type: 'local', id: 'game', links: [], items: [], ports: [{label: 'game', host: '127.0.0.1', port: 4000, proto: 'udp', check: true},
    {label: 'a', host: '127.0.0.1', port: 0, proto: 'udp'}, {label: 'b', host: 'h; rm', port: 1, proto: 'udp'}, {label: 'c', host: 'h', port: 1, proto: 'icmp'}, {label: 'd', host: 'h', port: '1', proto: 'tcp'}, 5]}, {type: 'local', id: 'old', links: [], items: []}]}));
  assert.deepEqual(s?.ports, [{label: 'game', host: '127.0.0.1', port: 4000, proto: 'udp', check: true}]);
  assert.equal(old?.ports, undefined);
  assert.deepEqual(parseResults(JSON.stringify({v: 1, results: [gameRes('up', '')]})).map((r) => r.how), ['socket']);
});

test('the state of a server that is not a web page: up, down and unknown, in the row and in the detail', () => {
  const at = Date.parse(NOW);
  assert.equal(serverState(GAME, [gameRes('up', '')], at).state, 'up');
  assert.equal(serverState(GAME, [{...gameRes('up', ''), how: 'port'}], at).why, 'not checked yet', 'a result of a link is not one of a port');
  const both = {...GAME, links: [link('stats', 'http://localhost:4300')]};
  assert.equal(serverState(both, [gameRes('up', '')], at).why, 'not checked yet', 'the first link comes before the first port');
  assert.equal(serverState({...both, ports: (both.ports ?? []).map((p, i) => ({...p, check: i === 0}))}, [gameRes('up', '')], at).state, 'up', 'the one with the check gives the state');
  const shown = (state: ServerResult['state'], why: string): string => {
    const snap = snapOf([GAME], [gameRes(state, why)]);
    assert.match(rowText(snap, 'game', 60), new RegExp(`${{up: '●', down: '×', unknown: '\\?'}[state]} local - game {2}:4000 udp :4001 tcp +0/1`));
    return frame(snap, 60, 30, {cursorId: idOf(snap, 'game'), mode: 'detail'});
  };
  assert.match(shown('up', ''), /local - game +● up 0\/1/);
  const down = shown('down', 'no program listens on udp port 4000');
  assert.match(down, /× down/);
  assert.match(down, /no program listens on udp port 4000/);
  const unknown = shown('unknown', 'the sockets of Windows cannot be read');
  assert.match(unknown, /the sockets of Windows cannot be read · r checks again/);
  assert.match(unknown, /PORTS/);
  assert.match(unknown, /game +127\.0\.0\.1:4000 udp +\[copy\]/);
  assert.doesNotMatch(unknown, /LINKS|\[open\]|:\/\//);
});

test('a server that started again: a result for an earlier start does not count', () => {
  const at = Date.parse(NOW);
  const again = {...GAME, started: AT};
  assert.equal(serverState(again, [gameRes('up', '')], at).why, 'not checked yet');
  assert.equal(serverState(again, [{...gameRes('up', ''), started: '2026-12-22T09:58:59Z'}], at).why, 'not checked yet');
  assert.equal(serverState(again, [{...gameRes('up', ''), started: AT}], at).state, 'up');
});

test('a port is never opened: a press selects, o says why, y copies host:port', () => {
  const p = panel(snapOf([FIX, GAME], []), 60);
  p.pick('fix-login');
  const r = p.ctx().rows.findIndex((x) => x.kind === 'server' && x.server.id === 'game');
  assert.equal(p.send({type: 'click', line: p.ctx().layout.listTop + r, col: '  ? local - game  :4'.length}), null);
  assert.equal(p.ctx().rows[p.at()]?.id, serverRowId(GAME));
  assert.equal(p.key('o'), null);
  assert.match(p.state.message, /127\.0\.0\.1:4000 udp is not a web page/);
  p.key('', {return: true});
  assert.deepEqual(p.key('y'), {type: 'copyText', text: '127.0.0.1:4000', what: 'game'});
  assert.deepEqual(p.click('[copy]', 1), {type: 'copyText', text: '[::1]:4001', what: 'admin'});
  assert.equal(p.key('', {return: true}), null, 'Enter opens nothing');
  p.key('G');
  assert.ok(p.key(' ')?.type === 'serverTick', 'the items come after the ports');
  assert.deepEqual(p.key('y'), {type: 'copyText', text: '127.0.0.1:4000', what: 'game'}, 'on an item: what gives the state');
});

test('delete takes two steps, by x or by its button; any other key cancels it', () => {
  const p = panel(snapOf(EIGHT), 60);
  p.pick('fix-login');
  assert.equal(p.key('x'), null);
  assert.match(p.state.message, /delete server "local - fix-login"\?/);
  p.key('j');
  assert.equal(p.state.noteArmed, null);
  p.key('k');
  p.key('x');
  assert.deepEqual(p.key('x'), {type: 'serverDelete', server: FIX});
  p.key('', {return: true});
  assert.equal(p.click('[delete]'), null);
  assert.deepEqual(p.click('[confirm deletion?]'), {type: 'serverDelete', server: FIX});
});

test('a wheel and a short pane: the item at the cursor stays on the screen', () => {
  const many = srv('ephemeral', 'many', {items: Array.from({length: 40}, (_, i) => item(i + 1, `item number ${i + 1}`))});
  const p = panel(snapOf([many]), 60, 20);
  p.pick('many');
  p.key('', {return: true});
  p.key('G');
  assert.equal(p.state.serverAt, 40);
  const {state} = p;
  assert.match(frame(snapOf([many]), 60, 20, {cursorId: state.cursorId, mode: 'detail', detailScroll: state.detailScroll, serverAt: state.serverAt}), /item number 40/);
  p.key('g');
  assert.equal(p.state.detailScroll, 0);
  p.send({type: 'wheel', lines: 1});
  assert.ok(p.state.detailScroll > 0);
});

test('a server that leaves the list while its detail is open: the list shows again, with the reason', () => {
  const snap = snapOf([FIX, PR]);
  const store = createStore({...INITIAL, cursorId: idOf(snap, 'fix-login'), mode: 'detail'}, () => { throw new Error('not used'); }, mockEffects);
  store.reconcile(snap);
  assert.equal(store.getState().mode, 'detail');
  store.reconcile(snapOf([PR]));
  assert.equal(store.getState().mode, 'list');
  assert.match(store.getState().message, /left the list/);
});

// ---- the section folds as NEEDS YOU does ------------------------------------------------------

const servers = (p: ReturnType<typeof panel>): number => p.ctx().rows.filter((r) => r.kind === 'server').length;
/** A click on the SERVERS header, on its title. */
const clickHead = (p: ReturnType<typeof panel>): Effect | null => {
  const c = p.ctx();
  return p.send({type: 'click', line: c.layout.listTop + c.rows.findIndex((r) => r.id === SERVERS_HEADER_ID), col: 3});
};
const SAVE = (open: boolean): Effect => ({type: 'saveSectionFold', section: 'servers', open});

test('the section starts open; folded it is one line with the number and the counts, in a wide and a narrow pane', () => {
  assert.equal(INITIAL.serversOpen, true);
  for (const columns of [120, 60]) {
    const out = frame(snapOf(EIGHT), columns, 30, {serversOpen: false});
    assert.match(out, /SERVERS \(8\) ▸ +4 up · 1 down · 2 unknown · 1 ended/);
    assert.doesNotMatch(out, /feat-search|fix-login/);
  }
  assert.doesNotMatch(frame(snapOf([]), 60, 30, {serversOpen: false}), /add one/, 'no server: the line that says how to add one folds too');
});

test('the counts: a down server keeps its colour, and it is the last count to go when the line is narrow', () => {
  const row = {kind: 'servershead', id: SERVERS_HEADER_ID, count: 8, states: {up: 4, down: 1, unknown: 2, ended: 1}, fold: 'folded'} as const;
  const text = (w: number, selected = false): string => serversHeadLine(row, w, selected).map((s) => s.text).join('');
  for (let w = 22; w <= 70; w++) {
    for (const selected of [false, true]) {
      const line = serversHeadLine(row, w, selected);
      assert.ok(text(w, selected).length <= w, `${w}`);
      assert.equal(line.find((s) => s.text === '1 down')?.color, 'red', `${w}`);
    }
  }
  assert.match(text(40), /▸ +4 up · 1 down · 2 unknown$/);
  assert.match(text(24), /▸ +1 down$/);
  assert.ok(text(60, true).startsWith('› SERVERS (8) ▸'), 'the cursor on the header shows as on NEEDS YOU');
});

test('Space, Enter, ← →, - + and a click on the header fold and unfold the section; each is saved', () => {
  const p = panel(snapOf(EIGHT), 60);
  p.pick('fix-login');
  assert.deepEqual(p.key('-'), SAVE(false), '- on a server folds the section');
  assert.deepEqual([servers(p), p.state.cursorId], [0, SERVERS_HEADER_ID], 'the selection goes to the header');
  assert.deepEqual(p.key(' '), SAVE(true));
  assert.deepEqual([servers(p), p.state.cursorId], [8, SERVERS_HEADER_ID]);
  assert.deepEqual(p.key(' '), SAVE(false));
  assert.deepEqual(p.key('', {return: true}), SAVE(true), 'Enter opens it');
  assert.deepEqual(p.key('', {leftArrow: true}), SAVE(false));
  assert.equal(p.key('', {leftArrow: true}), null, 'folded already');
  assert.deepEqual(p.key('', {rightArrow: true}), SAVE(true));
  p.key('-');
  assert.deepEqual(p.key('+'), SAVE(true));
  assert.deepEqual(clickHead(p), SAVE(false));
  assert.deepEqual(clickHead(p), SAVE(true));
  assert.equal(p.state.needsOpen, INITIAL.needsOpen, 'NEEDS YOU keeps its own fold');
});

test('the cursor stops on the folded header, and j goes from the open header to the first server', () => {
  const p = panel(snapOf(EIGHT), 60);
  clickHead(p);
  p.send({type: 'edge', to: 'last'});
  assert.equal(p.state.cursorId, SERVERS_HEADER_ID);
  assert.match(frame(snapOf(EIGHT), 60, 30, {serversOpen: false, cursorId: SERVERS_HEADER_ID}), /› SERVERS \(8\) ▸/);
  p.key(' ');
  p.key('j');
  assert.equal(p.ctx().rows[p.at()]?.kind, 'server');
});

test('an open server detail is not lost: - and a click on the header keep it and say how to close it', () => {
  const p = panel(snapOf(EIGHT), 120);
  p.pick('fix-login');
  p.key('', {return: true});
  const on = p.state.cursorId;
  for (const act of [() => clickHead(p), () => p.key('-')]) {
    assert.equal(act(), null);
    assert.deepEqual([p.state.mode, p.state.cursorId, p.state.serversOpen], ['detail', on, true]);
    assert.notEqual(p.state.message, '');
  }
  clickHead(p);
  assert.match(p.state.message, /Esc closes the detail/);
  p.key('', {escape: true});
  assert.deepEqual(clickHead(p), SAVE(false));
  assert.equal(p.state.mode, 'list');
});

test('a click on the header while the detail of a lane is open gives the keys back to the list', () => {
  const lane = FIXTURE.lanes[0] as Lane;
  const p = panel({...snapOf(EIGHT), lanes: [{...lane, section: 'working'}]}, 120);
  p.key('j');
  p.key('', {return: true});
  assert.equal(p.state.mode, 'detail');
  assert.deepEqual(clickHead(p), SAVE(false));
  assert.deepEqual([p.state.mode, p.state.cursorId], ['list', SERVERS_HEADER_ID]);
});

test('a fold from deep in a long section shows the header', () => {
  const many = Array.from({length: 40}, (_, i) => srv('local', `s-${i}`));
  const notes = Array.from({length: 30}, (_, i) => ({session: 'g', name: `n${i}`, entries: []}));
  const p = panel({...snapOf(many), notes}, 60, 20);
  p.pick('s-39');
  assert.ok(p.ctx().rows.findIndex((r) => r.id === SERVERS_HEADER_ID) < p.state.scroll, 'the header is above the screen');
  p.key('-');
  const c = p.ctx();
  const top = listScroll(p.state, c);
  assert.ok(p.at() >= top && p.at() < top + c.layout.listRows, `row ${p.at()} is not on the screen from ${top}`);
});

test('- on a note does not fold SERVERS above it', () => {
  const p = panel({...snapOf(EIGHT), notes: [{session: 'g', name: 'n', entries: []}]}, 60);
  p.send({type: 'edge', to: 'last'});
  assert.equal(p.ctx().rows[p.at()]?.kind, 'note');
  assert.equal(p.key('-'), null);
  assert.equal(p.state.serversOpen, true);
});

test('the fold survives a restart (panel-ui.json); other writes keep it, and a bad value means open', async () => {
  const home = join(root, 'fold');
  const file = join(home, 'herdr-graph', 'panel-ui.json');
  assert.equal(readServersOpen(file), true, 'no file: open');
  assert.equal((await real({XDG_STATE_HOME: home}).run({type: 'saveSectionFold', section: 'servers', open: false})).ok, true);
  assert.equal(readServersOpen(file), false);
  writeGraphView(file, 'time');
  writeNeedsOpen(file, true);
  assert.deepEqual([readServersOpen(file), readNeedsOpen(file)], [false, true]);
  writeServersOpen(file, true);
  assert.deepEqual([readServersOpen(file), readNeedsOpen(file)], [true, true]);
  writeFileSync(file, '{"servers_open":"no"}');
  assert.equal(readServersOpen(file), true);
});

test('the key help names the fold of SERVERS', () => {
  const help = new Map(KEY_HELP);
  assert.match(help.get('← → Space') ?? '', /NEEDS YOU or SERVERS header/);
  assert.match(help.get('SERVERS') ?? '', /folds the section/);
});

// ---- the real effects, with stubs -------------------------------------------------------------

const bin = join(root, 'bin');
const scripts = join(root, 'scripts');
const state = join(root, 'state', 'herdr-graph');
const calls = join(root, 'calls');
for (const d of [bin, scripts, join(state, 'sessions')]) mkdirSync(d, {recursive: true});
const stub = (path: string, body: string): void => { writeFileSync(path, `#!/bin/sh\n${body}\n`); chmodSync(path, 0o755); };
const pane = livePane(scripts);
const said = (): string => { const t = existsSync(calls) ? readFileSync(calls, 'utf8') : ''; rmSync(calls, {force: true}); return t; };
const real = (env: NodeJS.ProcessEnv = {}, write: (s: string) => void = () => { throw new Error('OSC 52 not expected'); }) =>
  realEffects({scriptsDir: scripts, sessionDir: join(state, 'sessions'), env: {PATH: `${bin}:/usr/bin:/bin`, HOME: root, HERDR_GRAPH_TEST_RUN: '1', ...pane, ...env}, clipboards: ['clip-stub', 'clip-two'], terminal: write});

test('a tick runs servers.sh with the version on the screen and the exact server; a late tick says why', async () => {
  stub(join(scripts, 'servers.sh'), `printf '[%s]' "$@" >>"${calls}"\n[ ! -f "${root}/late" ] || { echo "NOT TICKED: local - feat-search has a new version now (b2); look at it again" >&2; exit 6; }\necho TICKED`);
  const e = real();
  const run = (server: Server, on: boolean): Promise<Outcome> => e.run({type: 'serverTick', server, item: 3, text: 'Sort by newest', on});
  assert.deepEqual(await run(SEARCH, true), {ok: true, message: 'ticked "Sort by newest"'});
  assert.equal(said(), '[item][tick][--type][local][--id][feat-search][--repo][/r/shop][--item][3][--version][a1b2c3]');
  await run({...PR, project: ''}, false);
  assert.equal(said(), '[item][untick][--type][ephemeral][--id][pr-1234][--project][][--item][3][--version][v1]');
  writeFileSync(join(root, 'late'), '');
  const late = await run(SEARCH, true);
  rmSync(join(root, 'late'));
  assert.equal(late.ok, false);
  assert.match(late.message, /has a new version now \(b2\)/);
  said();
  assert.equal((await e.run({type: 'serverDelete', server: FIX})).ok, true);
  assert.equal(said(), '[del][--type][local][--id][fix-login][--repo][/r/shop]');
});

test('wide, decomposed and emoji texts: a command gets them as stored, the screen shows them cleaned', async () => {
  const accent = 'cafe\u0301';
  const wide = parseServers(JSON.stringify({v: 1, servers: [
    {type: 'ephemeral', id: '検索', project: '商店', version: 'v🚀1', links: [], items: [{id: 1, text: 'x', tick: {version: 'v🚀1', at: AT}}, {id: 2, text: 'y', tick: {version: 'v🎉1', at: AT}}]},
    {type: 'ephemeral', id: '検査', project: '商店', version: '', links: [], items: []},
    {type: '環境', id: accent, project: accent, version: accent, links: [], items: [{id: 1, text: 'x', tick: null}]}]}));
  const [a, b, c] = wide as [Server, Server, Server];
  assert.notEqual(serverRowId(a), serverRowId(b), 'two ids are two rows');
  assert.deepEqual(a.items.map((i) => itemMark(a, i)), ['done', 'before'], 'two versions that look the same are two versions');
  stub(join(scripts, 'servers.sh'), `printf '[%s]' "$@" >>"${calls}"\n[ ! -f "${root}/late" ] || { echo "NOT TICKED: ephemeral - 検索 has a new version now" >&2; exit 6; }`);
  const e = real();
  await e.run({type: 'serverTick', server: a, item: 2, text: 'y', on: true});
  assert.equal(said(), '[item][tick][--type][ephemeral][--id][検索][--project][商店][--item][2][--version][v🚀1]');
  await e.run({type: 'serverTick', server: c, item: 1, text: 'x', on: true});
  assert.equal(said(), `[item][tick][--type][環境][--id][${accent}][--project][${accent}][--item][1][--version][${accent}]`);
  assert.equal((await e.run({type: 'serverDelete', server: a})).message, 'deleted server "ephemeral - □□"');
  assert.equal(said(), '[del][--type][ephemeral][--id][検索][--project][商店]');
  writeFileSync(join(root, 'late'), '');
  const late = await e.run({type: 'serverTick', server: a, item: 2, text: 'y', on: true});
  const kept = await e.run({type: 'serverDelete', server: a});
  rmSync(join(root, 'late'));
  said();
  assert.equal(late.message, 'NOT TICKED: ephemeral - □□ has a new version now');
  assert.match(kept.message, /could not delete server "ephemeral - □□" \(exit 6\): NOT TICKED: ephemeral - □□ has/);
  const snap = snapOf(wide);
  const out = frame(snap, 60, 30, {cursorId: idOf(snap, '検索'), mode: 'detail'});
  assert.match(out, /ephemeral - □□ /);
  assert.match(out, /□□ · no lane · version v□1/);
  assert.doesNotMatch(out, /[検索商店🚀]/u);
  assert.match(frame(snap, 60, 30, {cursorId: idOf(snap, accent), mode: 'detail'}), /□□ - café .*\n.*café · no lane · version café/);
  const p = panel(snap, 60);
  p.pick('検索');
  p.key('x');
  assert.match(p.state.message, /delete server "ephemeral - □□"/);
  const store = createStore({...INITIAL, cursorId: serverRowId(a), mode: 'detail'}, () => { throw new Error('not used'); }, mockEffects);
  store.reconcile(snapOf([b]));
  assert.equal(store.getState().message, 'ephemeral - □□ left the list');
  const mock = await mockEffects.run({type: 'serverTick', server: a, item: 2, text: 'y', on: true});
  assert.match(mock.message, /--id □□ --project □□ --item 2 --version v□1/);
});

test('r asks for a refresh and starts the check of the servers, only when there are servers', async () => {
  stub(join(scripts, 'ghfacts.sh'), 'echo REQUESTED');
  const e = real();
  rmSync(join(state, 'servers.json'), {force: true});
  await e.run({type: 'refresh'});
  await new Promise((r) => { setTimeout(r, 100); });
  assert.equal(said(), '');
  writeFileSync(join(state, 'servers.json'), '{"v":1,"servers":[]}');
  assert.equal((await e.run({type: 'refresh'})).ok, true);
  for (let i = 0; i < 100 && !existsSync(calls); i++) await new Promise((r) => { setTimeout(r, 20); });
  assert.equal(said(), '[check][--now]');
});

test('copy: the first clipboard program that works gets the link; with none, the terminal gets it and the link shows', async () => {
  const text = 'http://127.0.0.1:3000/?a=1&b=2';
  const copy = {type: 'copyText', text, what: 'app'} as const;
  stub(join(bin, 'clip-stub'), 'exit 1');
  stub(join(bin, 'clip-two'), `cat >"${root}/clipboard"`);
  const good = await real().run(copy);
  assert.deepEqual([good.ok, good.message], [true, `copied app: ${text}`]);
  assert.equal(readFileSync(join(root, 'clipboard'), 'utf8'), text, 'the exact link, with no line end');
  rmSync(join(bin, 'clip-two'));
  let osc = '';
  const none = await real({}, (s) => { osc += s; }).run(copy);
  assert.equal(osc, `\x1b]52;c;${Buffer.from(text).toString('base64')}\x07`);
  assert.equal(none.ok, true);
  assert.ok(none.message.includes(text) && /no clipboard program/.test(none.message), none.message);
});

test('copy: host:port of a port goes to the clipboard as it is; another text does not', async () => {
  stub(join(bin, 'clip-stub'), `cat >"${root}/clipboard"`);
  for (const text of ['127.0.0.1:4000', '[::1]:4001', 'game.example.test:4000']) {
    assert.equal((await real().run({type: 'copyText', text, what: 'game'})).ok, true, text);
    assert.equal(readFileSync(join(root, 'clipboard'), 'utf8'), text);
  }
  assert.equal((await real().run({type: 'copyText', text: 'h; rm:1', what: 'game'})).ok, false);
});

test('open: a server link goes to the web browser of browser-cmd.sh; a link that is no web link is refused', async () => {
  stub(join(bin, 'web'), `printf 'web %s' "$1" >>"${calls}"`);
  stub(join(scripts, 'browser-cmd.sh'), `printf '%s\\n' "${join(bin, 'web')}" "$1"`);
  // GRAPH_BROWSER unset is refused under the tests: HERDR_GRAPH_TEST_RUN empty, the opener is a stub anyway
  const e = real({HERDR_GRAPH_TEST_RUN: ''});
  assert.equal((await e.run({type: 'openUrl', url: "http://127.0.0.1:3000/$(x)", web: true})).ok, true);
  assert.equal(said(), 'web http://127.0.0.1:3000/%24%28x%29');
  const bad = await e.run({type: 'openUrl', url: 'file:///etc/hosts', web: true});
  assert.equal(bad.ok, false);
  assert.equal(said(), '');
});

test('two effects on two items have two targets; one item has one', () => {
  const t = (server: Server, n: number, on = true): string => effectTarget({type: 'serverTick', server, item: n, text: '', on});
  assert.notEqual(t(SEARCH, 1), t(SEARCH, 2));
  assert.equal(t(SEARCH, 1), t(SEARCH, 1, false));
  assert.notEqual(t(SEARCH, 1), t({...SEARCH, repo: '/r/blog'}, 1));
});

test('the files: a change shows, a file that cannot be read keeps the last list and says so, a removed file empties it', async () => {
  const dir = join(root, 'live');
  mkdirSync(join(dir, 'sessions'), {recursive: true});
  const file = join(dir, 'servers.json');
  const put = (path: string, text: string): void => { writeFileSync(`${path}.tmp`, text); renameSync(`${path}.tmp`, path); };
  put(file, JSON.stringify({v: 1, servers: [PR]}));
  const live = new LiveSource({laneDirs: [], sessionDir: join(dir, 'sessions'), ghStatusPath: join(dir, 'gh', 'status.json'), sessionToJson: async () => '{}', pollMs: 30, debounceMs: 5, watch: false, clockMs: 60_000,
    serversPath: file, serversStatePath: join(dir, 'servers-state.json')});
  const ids = (): string => (live.current().servers?.servers ?? []).map((s) => s.id).join(' ');
  const until = async (ok: () => boolean, what: string): Promise<void> => { for (let i = 0; i < 200; i++) { if (ok()) return; await new Promise((r) => { setTimeout(r, 20); }); } assert.fail(what); };
  try {
    assert.equal(ids(), 'pr-1234', 'the first snapshot has them');
    put(file, JSON.stringify({v: 1, servers: [PR, FIX]}));
    await until(() => ids() === 'pr-1234 fix-login', 'the new server shows');
    put(join(dir, 'servers-state.json'), JSON.stringify({v: 1, results: [res(PR, 'up')]}));
    await until(() => live.current().servers?.results.length === 1, 'the state shows');
    put(file, '{"v":1,"serv');
    await until(() => (live.current().problems ?? []).some((p) => p.includes('servers.json')), 'the problem shows');
    assert.equal(ids(), 'pr-1234 fix-login', 'the last good list stays');
    rmSync(file);
    await until(() => ids() === '' && !(live.current().problems ?? []).some((p) => p.includes('servers.json')), 'the list is empty');
  } finally { live.close(); }
});
