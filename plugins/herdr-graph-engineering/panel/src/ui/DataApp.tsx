// The data pane (node dist/panel.mjs --data): a monitor's data streams beside the graph panel, in a
// Herdr pane of its own (plan section 1; addendum for S2: an All tab, then one tab per monitor).
// It follows its graph panel's selection file (the selected monitor's tab; a repository change switches
// the feed), and persists nothing of its own: focus, zoom, window and filter stay in memory. It reads the
// Look (panel-ui.json, the graph panel's Look popup) at start and on each change (source/look-source.ts).

import {PCTL_WINDOWS, pctlKinds} from '../model/pctl.js';
import {Box, Text, useApp, useInput, useStdin, useStdout} from 'ink';
import {useEffect, useMemo, useReducer, useRef, useState} from 'react';
import {
  cardAt, cardLogKeyAt, isLocked, protectionOf, REVEAL_MS, openAt, effectiveTab, gridCols, seeAllCols, toggleExpanded, zoomLogKeyAt, flagsText, focusInView, freezeLanes, gridLines, helpLines, laneHeader, LEVELS, rowScroll, shownStreams, tabAt, tabBar,
  tabNames, wheelScroll, withLocks, zoomLines, zoomWindow, type DataViewState, type GridView, type Level,
} from '../model/data-view.js';
import {isMouseReport, MOUSE_OFF, MOUSE_ON, mouseIntents} from '../input/mouse.js';
import {createMouseQueue, type MouseQueue} from '../input/mouse-queue.js';
import {applyEdit} from '../model/editor.js';
import {caretLine} from '../model/editor-cells.js';
import type {Intent} from '../state/intent.js';
import {seg, type Line} from '../model/lines.js';
import {WINDOWS} from '../model/stream-history.js';
import type {DataFeed, DataSnapshot} from '../source/repo-streams.js';
import type {SelectFeed, Selection} from '../source/select-source.js';
import {FILTER_HINT} from './Footer.js';
import {SegText} from './LinesView.js';
import {useTextKeys} from './useTextKeys.js';
import {colorLevel, theme} from './theme.js';
import {setDrawLook} from '../model/look-cells.js';
import {TODAY, type Look} from '../model/look.js';
import {useTermSize, type Size} from './useTermSize.js';

/** A reveal of a protected stream (the data rules, phase 5): the pane tells it so the reveal file is written. */
export interface Reveal {
  readonly lane: string;
  readonly stream: string;
  readonly until: number;
}

export interface DataAppProps {
  /** The repository's git common dir (DATA_REPO). */
  readonly repo: string;
  /** The feed of a repository's streams; called again when the selection names another repository. */
  readonly feedFor: (repo: string) => DataFeed;
  /** The graph panel's selection file (DATA_SOURCE); null: the pane keeps its lane. */
  readonly select: SelectFeed | null;
  /** The monitor the pane opens on (DATA_LANE); null, or no monitor with data: All. */
  readonly initialLane: string | null;
  readonly size?: Size;
  /** Esc (on the grid), D or x: close the pane (panel-action.sh data-toggle). */
  readonly onClose: () => void;
  /** SGR mouse reports: a click on a tab or a card, the wheel (default on; --no-mouse turns it off). */
  readonly mouse?: boolean;
  /** A [report] button: open the file; resolves with the line the footer shows. */
  readonly onOpen?: (path: string) => Promise<string>;
  /** r revealed a protected stream (a Reveal), or the reveal ended (null): main.tsx writes or removes the reveal file. */
  readonly onReveal?: (r: Reveal | null) => void;
  /** The Look the graph panel saved (source/look-source.ts); none: today's look. */
  readonly look?: {readonly current: () => Look; readonly start: (cb: (l: Look) => void) => void; readonly stop: () => void} | null;
  /** The terminal's colour depth (ui/theme.ts colorLevel); default: from the environment. */
  readonly level?: number;
}

const INITIAL_VIEW: DataViewState = {tab: 'all', focus: 0, zoom: false, windowMs: Number.POSITIVE_INFINITY, filter: '', minLevel: 'debug', follow: true, rowScroll: 0};

function Lines({lines}: {readonly lines: readonly Line[]}) {
  return (
    <>
      {lines.map((line, i) => (
        <Text key={i} wrap="truncate-end">{line.length ? line.map((s, j) => <SegText key={j} s={s} />) : ' '}</Text>
      ))}
    </>
  );
}

export function DataApp({repo: firstRepo, feedFor, select, initialLane, size: fixedSize, onClose, mouse = true, onOpen, onReveal, look: lookSource = null, level = colorLevel()}: DataAppProps) {
  const size = useTermSize(fixedSize);
  const {exit} = useApp();
  // the first repository and tab: the graph panel's selection file when it names a monitor (the Herdr
  // action passes no lane), else DATA_LANE, else All
  const [opened] = useState(() => select?.current() ?? null);
  const [repo, setRepo] = useState(opened?.repo || firstRepo);
  const [view, setView] = useState<DataViewState>({...INITIAL_VIEW, tab: opened?.lane || initialLane || 'all'});
  const [paused, setPaused] = useState(false);
  const [help, setHelp] = useState(false);
  const [typing, setTyping] = useState(false);
  const [message, setMessage] = useState('');
  const feed = useMemo(() => feedFor(repo), [feedFor, repo]);
  // the Look: read at start and on each change of panel-ui.json; set before any card of this render is drawn
  const [look, setLook] = useState<Look>(() => lookSource?.current() ?? TODAY);
  useEffect(() => {
    if (!lookSource) return undefined;
    setLook(lookSource.current());
    lookSource.start(setLook);
    return () => lookSource.stop();
  }, [lookSource]);
  setDrawLook(look, level);
  const [snap, setSnap] = useState<DataSnapshot>(() => feed.current());
  const pausedRef = useRef(paused);
  pausedRef.current = paused;
  const scrollRef = useRef(0);
  // the wheel moves scrollRef alone: a redraw without a state change
  const [, redraw] = useReducer((n: number) => n + 1, 0);
  // the mouse handler of the last render: it reads that render's layout (tab rows, grid, body height)
  const onMouse = useRef<(i: Intent) => void>(() => {});
  // the mouse reports of one turn (input/mouse-queue.ts); a key first runs the scroll that came before it
  const queue = useRef<MouseQueue | null>(null);

  // the mouse (as the graph panel, ui/App.tsx): SGR reports straight from stdin, one batch per chunk.
  // Herdr passes them only to a pane app that asks for them, so the pane asks while it runs.
  const {internal_eventEmitter: events, isRawModeSupported} = useStdin();
  const {stdout} = useStdout();
  useEffect(() => {
    if (!mouse || isRawModeSupported !== true) return undefined;
    const tty = stdout.isTTY === true;
    if (tty) stdout.write(MOUSE_ON);
    const q = createMouseQueue((i) => onMouse.current(i));
    queue.current = q;
    const onInput = (chunk: string): void => {
      for (const i of mouseIntents(String(chunk), 1, 1)) q.push(i);
    };
    events.on('input', onInput);
    return () => {
      events.off('input', onInput);
      q.stop();
      queue.current = null;
      if (tty) stdout.write(MOUSE_OFF);
    };
  }, [mouse, isRawModeSupported, events, stdout]);

  // the feed of the repository shown: started here, stopped when the repository changes
  useEffect(() => {
    setSnap(feed.current());
    // in pause the data stays, but a new lock comes in at once, and stays when its lane goes
    const off = feed.subscribe(() => setSnap((s) => {
      if (!pausedRef.current) return feed.current();
      const locked = withLocks(s.lanes, feed.current().lanes);
      return locked === s.lanes ? s : {lanes: locked};
    }));
    feed.start();
    return () => { off(); feed.stop(); };
  }, [feed]);
  // pause draws a frozen copy: the reader changes its histories in place, so the live snapshot would
  // show new records on any key press
  useEffect(() => { setSnap(paused ? {lanes: freezeLanes(feed.current().lanes)} : feed.current()); }, [paused, feed]);

  // the graph panel's selection: its monitor's tab, also in another repository; the lane order
  useEffect(() => {
    if (!select) return;
    const take = (s: Selection | null): void => {
      if (!s) return;
      if (s.repo && s.repo !== repo) setRepo(s.repo);
      setView((v) => ({...v, tab: s.lane, focus: 0, zoom: false, rowScroll: 0}));
    };
    const first = select.current();
    if (first?.lanes) feed.setOrder(first.lanes);
    select.start((s) => { if (s?.lanes) feedFor(s.repo).setOrder(s.lanes); take(s); });
    return () => select.stop();
  }, [select, repo, feed, feedFor]);

  // a reveal ends by itself after REVEAL_MS: the stream locks again and the reveal file goes
  const revealUntil = view.revealed?.until ?? 0;
  useEffect(() => {
    if (!revealUntil) return undefined;
    const t = setTimeout(() => { setView((s) => ({...s, revealed: undefined})); onReveal?.(null); }, Math.max(0, revealUntil - Date.now()));
    return () => clearTimeout(t);
  }, [revealUntil, onReveal]);

  const lanes = paused ? withLocks(snap.lanes, feed.current().lanes) : snap.lanes;
  const tab = effectiveTab(view.tab, lanes);
  const tabs = tabNames(lanes);
  const shown = shownStreams(view.tab, lanes);
  const focus = Math.max(0, Math.min(view.focus, shown.length - 1));
  const v: DataViewState = {...view, tab, focus};
  const now = Date.now();
  const tabRows = tabBar(tabs, tab, lanes, size.columns);
  const bodyH = Math.max(3, size.rows - 2 - tabRows.length);

  const move = (to: number): void => setView((s) => ({...s, focus: Math.max(0, Math.min(to, shown.length - 1)), rowScroll: 0}));
  const stepTab = (d: number): void => {
    const i = tabs.indexOf(tab);
    const next = tabs[(i + d + tabs.length) % tabs.length] ?? 'all';
    setView((s) => ({...s, tab: next, focus: 0, zoom: false, rowScroll: 0}));
  };

  // the filter: the same text box as the graph panel's (model/editor.ts), one line of at most 64 characters
  const typingNow = useRef(typing);
  typingNow.current = typing;
  const text = useTextKeys(() => typingNow.current, typing, (i) => {
    queue.current?.flushWheel();
    if (i.type === 'submit') { setTyping(false); return; }
    if (i.type === 'back') { setTyping(false); setView((s) => ({...s, filter: ''})); return; }
    setView((s) => {
      const now = applyEdit({text: s.filter, cursor: s.filterCursor ?? s.filter.length}, i.type === 'text' ? {...i, text: i.text.replace(/[\r\n]+/g, ' ')} : i);
      if (!now) return s;
      const filter = now.text.slice(0, 64);
      return {...s, filter, filterCursor: Math.min(now.cursor, filter.length)};
    });
  });
  useInput((input, key) => {
    if (isMouseReport(input)) return; // the mouse handler reads it; never a key, never filter text
    if (text.took.current) return;
    queue.current?.flushWheel();
    if (key.ctrl && input === 'c') { exit(); return; }
    if (help) { if (input === '?' || key.escape) setHelp(false); return; }
    if (key.tab) { stepTab(key.shift ? -1 : 1); return; }
    // Esc: a zoomed stream gives the grid back; on the grid it closes the pane, as D does
    if (key.escape) {
      if (view.zoom) { setView((s) => ({...s, zoom: false, rowScroll: 0})); return; }
      setMessage('closing the data pane…'); onClose(); return;
    }
    if (key.return) { if (shown.length) setView((s) => ({...s, zoom: true, rowScroll: 0})); return; }
    if (key.downArrow) { move(focus + 1); return; }
    if (key.upArrow) { move(focus - 1); return; }
    switch (input) {
      case 'j': move(focus + 1); return;
      case 'k': move(focus - 1); return;
      case '[': stepTab(-1); return;
      case ']': stepTab(1); return;
      case '0': setView((s) => ({...s, tab: 'all', focus: 0, zoom: false, rowScroll: 0})); return;
      case 'w': {
        const i = WINDOWS.findIndex((w) => w.ms === view.windowMs);
        setView((s) => ({...s, windowMs: WINDOWS[(i + 1) % WINDOWS.length]?.ms ?? Number.POSITIVE_INFINITY}));
        return;
      }
      case 'J':
      case 'K': {
        // the focused command time table (pctl): the next or previous row
        const x = shown[focus];
        if (!x || x.stream.kind !== 'pctl') return;
        const n = pctlKinds(x.stream.pctl, view.pctlWin ?? '1h').length;
        if (n) setView((s) => ({...s, pctlRow: ((s.pctlRow ?? 0) + (input === 'J' ? 1 : n - 1)) % n}));
        return;
      }
      case 'h': setView((s) => ({...s, pctlWin: PCTL_WINDOWS[(PCTL_WINDOWS.indexOf(s.pctlWin ?? '1h') + 1) % PCTL_WINDOWS.length]})); return;
      case 'p': setPaused((p) => !p); return;
      case '/': setTyping(true); setView((s) => ({...s, filter: '', filterCursor: 0})); return;
      case 'L': setView((s) => ({...s, minLevel: LEVELS[(LEVELS.indexOf(s.minLevel) + 1) % LEVELS.length] as Level})); return;
      case 'F': setView((s) => ({...s, follow: !s.follow})); return;
      case 'g': setView((s) => ({...s, follow: false, rowScroll: 0})); return;
      case 'G': setView((s) => ({...s, follow: true, rowScroll: Number.MAX_SAFE_INTEGER})); return;
      case '?': setHelp(true); return;
      case 'r': {
        // the data rules, phase 5: reveal the focused protected stream for 5 minutes, or lock it again
        const x = shown[focus];
        if (!x || protectionOf(x)?.cls !== 'protected') return;
        if (!isLocked(x, v, Date.now())) { setView((s) => ({...s, revealed: undefined})); onReveal?.(null); setMessage('locked again'); return; }
        const r: Reveal = {lane: x.lane.lane, stream: x.stream.id, until: Date.now() + REVEAL_MS};
        // the reveal file first: when it cannot be written, the stream stays locked
        try { onReveal?.(r); } catch { setMessage('the reveal file could not be written: the stream stays locked'); return; }
        setView((s) => ({...s, revealed: r}));
        setMessage('revealed for 5 minutes · no panel: probe reads the screen meanwhile');
        return;
      }
      case 'D':
      case 'x': setMessage('closing the data pane…'); onClose(); return;
      default:
        if (/^[1-9]$/.test(input)) move(Number(input) - 1);
    }
  });

  const lane = lanes.find((l) => l.lane === tab);
  const head: Line = tab === 'all'
    ? [seg(`All · ${lanes.length} monitor${lanes.length === 1 ? '' : 's'} · ${lanes.reduce((n, l) => n + l.streams.length, 0)} streams`, 'grey')]
    : [seg(lane ? laneHeader(lane) : '', lane?.closed || lane?.gone ? 'dim' : 'grey')];

  let body: Line[];
  // the lanes on screen: a slow lane that is not polls every 2 s (StreamSource.setShown); null: no change
  let visible: string[] | null = null;
  let grid: GridView | null = null;
  if (help) body = helpLines(size.columns);
  else if (v.zoom && shown[focus]) {
    body = zoomLines(shown[focus], v, now, size.columns, bodyH);
    visible = [shown[focus].lane.lane];
  } else {
    const g = gridLines(lanes, v, now, size.columns, bodyH);
    grid = g;
    const scroll = rowScroll(g, focus, scrollRef.current, bodyH);
    scrollRef.current = scroll;
    body = g.lines.slice(scroll, scroll + bodyH);
    visible = tab !== 'all' ? [tab]
      : [...new Set(shown.filter((_, i) => { const sp = g.spans[i]; return sp !== undefined && sp[1] >= scroll && sp[0] < scroll + bodyH; }).map((x) => x.lane.lane))];
  }

  // the mouse, by screen line (0-based): the tab rows, the header, the body, the footer
  const bodyTop = tabRows.length + 1;
  onMouse.current = (i: Intent): void => {
    if (typing || help) return;
    if (i.type === 'click') {
      if (i.line < tabRows.length) {
        const to = tabAt(tabs, tab, lanes, size.columns, i.line, i.col);
        if (to !== null) setView((s) => ({...s, tab: to, focus: 0, zoom: false, rowScroll: 0}));
        return;
      }
      if (i.line < bodyTop || i.line >= bodyTop + bodyH) return;
      // a [report] button on a log line opens its file
      const file = openAt(grid ? grid.lines[i.line - bodyTop + scrollRef.current] : body[i.line - bodyTop], i.col);
      if (file !== null) {
        setMessage(`opening ${file}…`);
        void onOpen?.(file).then((m) => setMessage(m));
        return;
      }
      const zoomedLog = v.zoom ? shown[focus] : undefined;
      if (zoomedLog) {
        // a zoomed log: a click on a line expands or collapses it
        const key = zoomLogKeyAt(zoomedLog, v, now, size.columns, bodyH, i.line - bodyTop);
        if (key !== null) setView((s) => ({...s, expanded: toggleExpanded(s.expanded, key)}));
        return;
      }
      if (!grid) return;
      const gl = i.line - bodyTop + scrollRef.current;
      const at = cardAt(grid, gl, i.col, size.columns);
      if (at < 0) return;
      const x = shown[at];
      const span = grid.spans[at];
      if (x && span && seeAllCols(x.stream) && !isLocked(x, v, now)) {
        // a log card: [see all] zooms it, a click on a line expands or collapses only that line
        const twoCols = gridCols(size.columns) === 2;
        const colW = twoCols ? Math.floor((size.columns - 2) / 2) : size.columns;
        const col = twoCols && i.col >= colW ? i.col - colW - 2 : i.col;
        const btn = seeAllCols(x.stream);
        if (gl === span[0]) {
          if (btn && col >= btn.from && col < btn.to) setView((s) => ({...s, focus: at, zoom: true, rowScroll: 0}));
          else if (at !== focus) move(at);
          return;
        }
        const key = cardLogKeyAt(x, v, now, colW, grid.heights?.[at] ?? span[1] - span[0] + 1, gl - span[0] - 1);
        if (key !== null) setView((s) => ({...s, focus: at, expanded: toggleExpanded(s.expanded, key)}));
        else if (at !== focus) move(at);
        return;
      }
      if (at === focus) setView((s) => ({...s, zoom: true, rowScroll: 0}));
      else move(at);
      return;
    }
    if (i.type !== 'wheel') return;
    const zoomed = v.zoom ? shown[focus] : undefined;
    if (zoomed) {
      // a zoomed log or table: line by line, 3 a notch; up turns a log's follow off, the end turns it on again
      const {first, max} = zoomWindow(zoomed, v, now, size.columns, bodyH);
      const next = Math.max(0, Math.min(max, first + i.lines * 3));
      const log = zoomed.stream.kind === 'log' || zoomed.stream.kind === 'trace';
      setView((s) => ({...s, rowScroll: next, follow: log ? next >= max : s.follow}));
      return;
    }
    if (!grid) return;
    const top = wheelScroll(grid, scrollRef.current, bodyH, i.lines);
    if (top === scrollRef.current) return;
    scrollRef.current = top;
    const f = focusInView(grid, focus, top, bodyH);
    if (f !== focus) setView((s) => ({...s, focus: f}));
    else redraw();
  };
  const visibleKey = visible ? visible.join('\t') : null;
  useEffect(() => {
    if (visibleKey !== null) feed.setShown?.(visibleKey ? visibleKey.split('\t') : []);
  }, [feed, visibleKey]);
  const footer = typing
    ? `/ ${caretLine({text: view.filter, cursor: view.filterCursor ?? view.filter.length}, size.columns - FILTER_HINT.length - 2)}${FILTER_HINT}`
    : `${flagsText(v, paused)} │ ${message || 'Esc close · j k focus · Enter zoom · Tab monitor · / filter · ? keys'}`;

  return (
    <Box flexDirection="column" width={size.columns} height={size.rows}>
      {tabRows.map((r, j) => <Text key={j} wrap="truncate-end">{r.map((s, i) => <SegText key={i} s={s} />)}</Text>)}
      <Text wrap="truncate-end">{head.map((s, i) => <SegText key={i} s={s} />)}</Text>
      <Box flexDirection="column" height={bodyH}>
        <Lines lines={body} />
      </Box>
      <Text color={typing ? theme.fg : theme.grey} wrap="truncate-end">{footer}</Text>
    </Box>
  );
}
