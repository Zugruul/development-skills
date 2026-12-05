// The data pane (node dist/panel.mjs --data): a monitor's data streams beside the graph panel, in a
// Herdr pane of its own (plan section 1; addendum for S2: an All tab, then one tab per monitor).
// It follows its graph panel's selection file (the selected monitor's tab; a repository change switches
// the feed), and persists nothing of its own: focus, zoom, window and filter stay in memory.

import {Box, Text, useApp, useInput} from 'ink';
import {useEffect, useMemo, useRef, useState} from 'react';
import {
  effectiveTab, flagsText, freezeLanes, gridLines, helpLines, laneHeader, LEVELS, rowScroll, shownStreams, tabBar, tabNames, zoomLines,
  type DataViewState, type Level,
} from '../model/data-view.js';
import {seg, type Line} from '../model/lines.js';
import {WINDOWS} from '../model/stream-history.js';
import type {DataFeed, DataSnapshot} from '../source/repo-streams.js';
import type {SelectFeed, Selection} from '../source/select-source.js';
import {SegText} from './LinesView.js';
import {theme} from './theme.js';
import {useTermSize, type Size} from './useTermSize.js';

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
  /** D or x: close the pane (panel-action.sh data-toggle). */
  readonly onClose: () => void;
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

export function DataApp({repo: firstRepo, feedFor, select, initialLane, size: fixedSize, onClose}: DataAppProps) {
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
  const [snap, setSnap] = useState<DataSnapshot>(() => feed.current());
  const pausedRef = useRef(paused);
  pausedRef.current = paused;
  const scrollRef = useRef(0);

  // the feed of the repository shown: started here, stopped when the repository changes
  useEffect(() => {
    setSnap(feed.current());
    const off = feed.subscribe(() => { if (!pausedRef.current) setSnap(feed.current()); });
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

  const lanes = snap.lanes;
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

  useInput((input, key) => {
    if (typing) {
      if (key.escape) { setTyping(false); setView((s) => ({...s, filter: ''})); return; }
      if (key.return) { setTyping(false); return; }
      if (key.backspace || key.delete) { setView((s) => ({...s, filter: s.filter.slice(0, -1)})); return; }
      if (input && !key.ctrl && !key.meta) setView((s) => ({...s, filter: (s.filter + input).slice(0, 64)}));
      return;
    }
    if (key.ctrl && input === 'c') { exit(); return; }
    if (help) { if (input === '?' || key.escape) setHelp(false); return; }
    if (key.tab) { stepTab(key.shift ? -1 : 1); return; }
    if (key.escape) { setView((s) => ({...s, zoom: false, rowScroll: 0})); return; }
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
      case 'p': setPaused((p) => !p); return;
      case '/': setTyping(true); setView((s) => ({...s, filter: ''})); return;
      case 'L': setView((s) => ({...s, minLevel: LEVELS[(LEVELS.indexOf(s.minLevel) + 1) % LEVELS.length] as Level})); return;
      case 'F': setView((s) => ({...s, follow: !s.follow})); return;
      case 'g': setView((s) => ({...s, follow: false, rowScroll: 0})); return;
      case 'G': setView((s) => ({...s, follow: true, rowScroll: Number.MAX_SAFE_INTEGER})); return;
      case '?': setHelp(true); return;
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
  if (help) body = helpLines(size.columns);
  else if (v.zoom && shown[focus]) {
    body = zoomLines(shown[focus], v, now, size.columns, bodyH);
    visible = [shown[focus].lane.lane];
  } else {
    const grid = gridLines(lanes, v, now, size.columns, bodyH);
    const scroll = rowScroll(grid, focus, scrollRef.current, bodyH);
    scrollRef.current = scroll;
    body = grid.lines.slice(scroll, scroll + bodyH);
    visible = tab !== 'all' ? [tab]
      : [...new Set(shown.filter((_, i) => { const sp = grid.spans[i]; return sp !== undefined && sp[1] >= scroll && sp[0] < scroll + bodyH; }).map((x) => x.lane.lane))];
  }
  const visibleKey = visible ? visible.join('\t') : null;
  useEffect(() => {
    if (visibleKey !== null) feed.setShown?.(visibleKey ? visibleKey.split('\t') : []);
  }, [feed, visibleKey]);
  const footer = typing
    ? `/ ${view.filter}▏  (Enter keeps it, Esc clears)`
    : `${flagsText(v, paused)} │ ${message || 'j k focus · Enter zoom · Tab monitor · / filter · ? keys · D close'}`;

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
