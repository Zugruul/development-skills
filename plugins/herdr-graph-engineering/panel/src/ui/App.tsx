// The panel: one long-lived process. It holds the state, maps input to
// intents, and draws. Data arrives from the ViewSource; nothing here spawns
// a process or reads a file in the render path.

import {Box, Text, useInput, useStdin, useStdout, type DOMElement} from 'ink';
import {useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore, type ReactNode} from 'react';
import {applyAddressed} from '../model/addressed.js';
import {applyStandupShared} from '../model/standup.js';
import {NO_SHARE, standupShareable} from '../model/standup-summary.js';
import {laneKey, laneSignatures} from '../model/derive.js';
import {buttonOff} from '../model/button-state.js';
import {itemButtons, needsTarget, reportFiles} from '../model/targets.js';
import {laneArmKey} from '../state/lane-action.js';
import {choiceRowButtons, draftView, laneHeadStart, laneRowButton} from '../model/targets-cells.js';
import type {PlacedButton} from '../model/approval-cells.js';
import type {ReportDoc} from '../model/report-doc.js';
import {ReportReader} from '../source/report-reader.js';
import {EVENTS_MAX, readTail} from '../source/bounded-read.js';
import {factsStatus} from '../model/facts.js';
import {frameRows, popupTextWidth, splitWidth} from '../model/layout.js';
import {isPaused} from '../model/pause.js';
import {overviewLine} from '../model/stats-cells.js';
import {createRowsCache} from '../model/rows-cache.js';
import type {EpicsShow, Lane, ViewSnapshot} from '../model/types.js';
import type {NextKind} from '../model/next-move.js';
import {NextMove} from './NextMove.js';
import type {PanelLayout} from '../model/layout.js';
import {keyToIntent, splitKeys, type KeyMode} from '../input/keys.js';
import {isMouseReport, MOUSE_OFF, MOUSE_ON, mouseIntents} from '../input/mouse.js';
import {createMouseQueue} from '../input/mouse-queue.js';
import {createPointer, pointerEnabled, type Pointer} from '../input/pointer.js';
import type {Effects} from '../source/effects.js';
import {resolveRealPaths} from '../source/real-paths.js';
import {resolveReasonLinks} from '../source/reason-links.js';
import type {ReasonLink} from '../model/reason.js';
import {nodeFiles} from '../source/node-files.js';
import type {NodeFile} from '../model/node-file.js';
import type {ViewSource} from '../source/view-source.js';
import {holdSnapshots, type Held} from '../source/hold.js';
import {createScreenState} from '../state/screen-state.js';
import {useTextKeys} from './useTextKeys.js';
import type {Intent} from '../state/intent.js';
import {conflictShown} from '../state/conflict-shown.js';
import {createContextCache, messageRowsOf, stripRows, type Inputs} from '../state/context.js';
import {createStore} from '../state/store.js';
import {update, type ServerPart} from '../state/hit.js';
import {ServerView} from './ServerView.js';
import {SERVER_LIST_HINT} from '../model/servers-cells.js';
import {chosenNode, closedMarksOf, cursorIndex, dismissTarget, INITIAL, isTextPopup, listScroll, type Context, type Effect, type PanelState} from '../state/update.js';
import type {RowMark} from './RowView.js';
import {DetailView} from './DetailView.js';
import {linkHint} from '../model/lines.js';
import {Footer} from './Footer.js';
import {ListView} from './ListView.js';
import {Popup} from './Popup.js';
import {EpicsView} from './EpicsView.js';
import {StandupView, TopTabs} from './StandupView.js';
import {openFirst} from '../model/epics.js';
import {gateFrames} from './frame-gate.js';
import {useLateDetails} from './late-details.js';
import {noteCause, noteFrame} from './render-log.js';
import {color, colorLevel, theme} from './theme.js';
import {lookKey, setDrawLook, SPIN_MS} from '../model/look-cells.js';
import {useTermSize, type Size} from './useTermSize.js';
import type {LaneStreams} from '../source/lane-streams.js';
import type {TabData} from '../model/data-tab.js';
import {commonDirOf, type SelectionWriter} from '../source/select-source.js';
import {actionText, noteAction} from '../source/crash-log.js';

/** How long the open CLOSED lanes must stay the same before the source reads their full records. */
export const WANT_REST_MS = 150;


/** The terminal's colour depth, once: the Look's area and ramp need 256 colours (ui/theme.ts). */
const LEVEL = colorLevel();

/** `prev` when `next` holds the same entries, else `next`. */
function sameMap<V>(prev: ReadonlyMap<string, V>, next: ReadonlyMap<string, V>): ReadonlyMap<string, V> {
  return prev.size === next.size && [...next].every(([k, v]) => JSON.stringify(prev.get(k)) === JSON.stringify(v)) ? prev : next;
}

const NO_SUBSCRIBE = (): (() => void) => () => {};
const NO_STREAMS = (): undefined => undefined;

/** A text box takes the keys: the filter, the answer, the request of [set up epics]. */
const inText = (s: PanelState): boolean => s.filterEditing || isTextPopup(s.popup);
const keyMode = (s: PanelState): KeyMode => (s.popup?.kind === 'look' ? 'look' : s.popup?.kind === 'epicsConfig' ? 'epicsConfig' : s.popup ? 'popup' : 'list');

const running = (l: Lane): boolean => !isPaused(l) && l.nodes.some((n) => n.status === 'running' || n.status === 'starting');

export interface AppProps {
  readonly source: ViewSource;
  readonly effects: Effects;
  readonly size?: Size;
  readonly initial?: Partial<PanelState>;
  readonly mouse?: boolean;
  readonly showTimings?: boolean;
  /** Called with each effect as it starts (tests). */
  readonly onEffect?: (effect: Effect) => void;
  /** The report tab's file reader; one is made when not given. */
  readonly reports?: ReportReader;
  /** The notification log (events.jsonl) the observability tab's events sub-tab reads; none: not read. */
  readonly eventsPath?: string | null;
  /** Its reader (its last bytes); one is made when not given. */
  readonly eventsReader?: ReportReader;
  /** The files of a graph node (tests mock it); default source/node-files.ts. */
  readonly filesOf?: (lane: Lane, node: string) => readonly NodeFile[];
  /** Writes this panel's selection for its data pane (source/select-source.ts); none in --mock. */
  readonly selection?: SelectionWriter | null;
  /** Reads the streams of the monitor whose data tab shows (source/lane-streams.ts); none in --mock. */
  readonly streams?: Pick<LaneStreams, 'want' | 'subscribe' | 'current'> | null;
  /** The Herdr actions next-blocked, next-failed, next-done (source/jump.ts): checked on each poll of the source. */
  readonly jump?: {readonly check: () => Promise<NextKind | null>} | null;
}

export function App({source, effects, size: fixedSize, initial, mouse = true, showTimings = false, onEffect, reports: givenReports, eventsPath = null, eventsReader: givenEvents, filesOf: givenFilesOf, selection = null, streams = null, jump = null}: AppProps) {
  const size = useTermSize(fixedSize);
  const [snap, setSnap] = useState<ViewSnapshot>(() => source.current());
  // new data waits while keys arrive in a text box (source/hold.ts)
  const held = useRef<Held | null>(null);
  useEffect(() => {
    const h = holdSnapshots(source, (s) => { noteCause('snapshot'); setSnap(s); });
    held.current = h;
    return () => h.stop();
  }, [source]);
  // the report tab's file: read when shown, then one stat of it on each poll of the source
  const reports = useMemo(() => givenReports ?? new ReportReader(), [givenReports]);
  const report = useSyncExternalStore(reports.subscribe, reports.current);
  useEffect(() => source.onPoll?.(() => reports.check()), [source, reports]);
  // the notification log: its last bytes, read while the events sub-tab shows it, then one stat on each poll
  const eventsReader = useMemo(() => givenEvents ?? new ReportReader({max: EVENTS_MAX, read: readTail}), [givenEvents]);
  const eventLog = useSyncExternalStore(eventsReader.subscribe, eventsReader.current);
  useEffect(() => source.onPoll?.(() => eventsReader.check()), [source, eventsReader]);
  // the data tab's streams: read only while the tab shows them
  const laneData = useSyncExternalStore(streams?.subscribe ?? NO_SUBSCRIBE, streams?.current ?? NO_STREAMS);
  // the approval banner's real paths: resolved once per new snapshot, after its render, never in the render path
  const [real, setReal] = useState<ReadonlyMap<string, string>>(() => new Map());
  // and the links of the card's Reason, in the same render
  const [links, setLinks] = useState<ReadonlyMap<string, ReasonLink>>(() => new Map());
  // the same map while nothing changed: a new one would build the context and the screen a second time
  useEffect(() => { setReal((prev) => sameMap(prev, resolveRealPaths(snap))); setLinks((prev) => sameMap(prev, resolveReasonLinks(snap, prev))); }, [snap]);

  const listWidth = splitWidth(size.columns).list;
  // never a frame as tall as the pane: Ink would clear the whole screen on each render (model/layout.ts)
  const rowsDrawn = frameRows(size.rows);
  noteFrame(rowsDrawn);

  // What the store needs on every intent, kept current without a render.
  const rowsFor = useMemo(() => createRowsCache(), []);
  const contextFor = useMemo(() => createContextCache(), []);
  const lanes = useMemo(() => openFirst(snap.lanes), [snap]);
  // the graph tab's node files: looked up once per snapshot and node, never on each key (a stat on a slow
  // disk costs); the same array while they stay the same, so the detail's lines stay cached
  const filesCache = useRef(new Map<string, {snap: ViewSnapshot; files: readonly NodeFile[]}>());
  const filesOf = useCallback((l: Lane, node: string): readonly NodeFile[] => {
    const k = `${laneKey(l)}\n${node}`;
    const prev = filesCache.current.get(k);
    if (prev && prev.snap === snap) return prev.files;
    const found = (givenFilesOf ?? nodeFiles)(l, node);
    const files = prev && JSON.stringify(prev.files) === JSON.stringify(found) ? prev.files : found;
    filesCache.current.set(k, {snap, files});
    return files;
  }, [givenFilesOf, snap]);
  const inputs: Inputs = {snap, lanes, columns: size.columns, paneRows: rowsDrawn, listWidth, rowsFor, report, real, links, events: eventLog, streams: laneData, filesOf};
  const live = useRef(inputs);
  live.current = inputs;

  // the snapshot as shown: addressed NEEDS YOU items hidden until the engine agrees (model/addressed.ts);
  // cached by snapshot, map and a 5 s slot, so the rows cache keeps working
  // and each lane's standup marker as the panel last wrote it, until the view agrees (model/standup.ts)
  const shownCache = useRef<{snap: ViewSnapshot; addressed: PanelState['addressed']; standupShared: PanelState['standupShared']; slot: number; shown: ViewSnapshot; lanes: ReadonlyMap<string, Lane>} | null>(null);
  const shownFor = useCallback((st: PanelState, inp: Inputs): Inputs => {
    if (!st.addressed.size && !st.standupShared.size) return inp;
    const now = Date.now();
    const slot = Math.floor(now / 5000);
    let c = shownCache.current;
    if (!c || c.snap !== inp.snap || c.addressed !== st.addressed || c.standupShared !== st.standupShared || c.slot !== slot) {
      const shown = applyStandupShared(applyAddressed(inp.snap, st.addressed, now), st.standupShared, now);
      c = {snap: inp.snap, addressed: st.addressed, standupShared: st.standupShared, slot, shown, lanes: openFirst(shown.lanes)};
      shownCache.current = c;
    }
    return {...inp, snap: c.shown, lanes: c.lanes};
  }, []);

  const store = useMemo(() => createStore({...INITIAL, seen: laneSignatures(source.current().lanes), ...initial}, (st) => contextFor(st, shownFor(st, live.current)), effects, (effect) => { if (effect.type === 'refresh') source.refresh?.(); onEffect?.(effect); }, {update}),
    [effects]); // eslint-disable-line react-hooks/exhaustive-deps -- one store for the app's life
  // the answer box draws its own text (ui/DraftView.tsx): this draws again only when the box needs other rows
  const boxSpace = useRef({width: 1, max: 1});
  const typing = useMemo(() => createScreenState(store, (p) => `${draftView(p, boxSpace.current.max, boxSpace.current.width).rows.length} ${p.draft.trim() !== ''}`), [store]);
  const now = useSyncExternalStore(typing.subscribe, typing.screen);
  // a click on another task draws its selection first, its details in the next frame
  const state = useLateDetails(now, lanes);
  useEffect(() => store.reconcile(snap), [snap, store]);
  // the Look the renderers draw with (model/look-cells.ts), before any line of this render is drawn
  const [frame, setFrame] = useState(0);
  setDrawLook(state.look, LEVEL, frame);
  const view = shownFor(state, inputs);
  const ctx = contextFor(state, view);
  // the changes and days with standup updates not shared yet: each shows [share] on the standup screen
  const shareable = state.screen === 'standup' ? standupShareable(view.snap.standup, view.lanes) : NO_SHARE;
  const {rows, listHeight, alerts, alertsAll, layout} = ctx;
  boxSpace.current = {width: popupTextWidth(size.columns), max: ctx.popup.draftMax ?? 1};

  // --timings: input to React layout only. Ink writes the frame after this
  // and at most 60 times a second; bench/pty-bench.mjs measures to terminal output.
  const t0 = useRef<number | null>(null);
  const [layoutMs, setLayoutMs] = useState<number | null>(null);
  useLayoutEffect(() => {
    if (t0.current === null) return;
    const ms = performance.now() - t0.current;
    t0.current = null;
    if (showTimings) setLayoutMs(ms);
  });

  const apply = useCallback((intent: Intent) => {
    t0.current = performance.now();
    noteCause(intent.type === 'hover' ? 'hover' : 'intent');
    store.dispatch(intent);
    if (intent.type !== 'hover') noteAction(actionText(intent, store.getState().cursorId));
  }, [store]);
  // a Herdr action (next-blocked, next-failed, next-done) for this tab: on the next poll the cursor jumps
  useEffect(() => source.onPoll?.(() => {
    jump?.check().then((kind) => { if (kind) apply({type: 'nextKind', kind, delta: 1}); }, () => undefined);
  }), [source, jump, apply]);

  // A stdin that is not a terminal (a pipe, /dev/null) has no raw mode: the panel draws and reads no input.
  const {stdin, internal_eventEmitter: events, isRawModeSupported: rawMode} = useStdin();
  const isRawModeSupported = rawMode === true; // stdin.isTTY is undefined, not false, for a pipe
  // the mouse reports of one turn, applied together (input/mouse-queue.ts)
  const mouseQueue = useMemo(() => createMouseQueue(apply), [apply]);
  const text = useTextKeys(() => inText(store.getState()), inText(state), (intent) => { held.current?.typed(); mouseQueue.flushWheel(); apply(intent); });
  useInput((input, key) => {
    // the mouse handler reads it; never a key, never text: a click that opened a text box is not its text
    if (isMouseReport(input)) return;
    if (text.took.current) return;
    const keys = splitKeys(input, key);
    for (const [i, [one, k]] of keys.entries()) {
      // a key of this burst opened a text box: the rest is its text
      if (inText(store.getState())) { text.feed(keys.slice(i).map(([ch]) => ch).join('')); return; }
      const intent = keyToIntent(one, k, keyMode(store.getState()));
      if (intent) { mouseQueue.flushWheel(); apply(intent); }
    }
  }, {isActive: isRawModeSupported});

  // The mouse: SGR reports straight from stdin, one batch per chunk.
  const {stdout} = useStdout();
  // The pointer shape (input/pointer.ts): only with the mouse on; 'default' again on exit and when the mouse goes off.
  const pointer = useRef<Pointer | null>(null);
  useEffect(() => {
    if (!mouse || !stdout.isTTY || !isRawModeSupported) return undefined;
    stdout.write(MOUSE_ON);
    const ptr = pointerEnabled(process.env) ? createPointer((s) => stdout.write(s)) : null;
    pointer.current = ptr;
    ptr?.set(store.getState().pointer);
    const onExit = (): void => ptr?.reset();
    process.once('exit', onExit);
    const onInput = (chunk: string): void => {
      for (const i of mouseIntents(String(chunk), 1)) mouseQueue.push(i);
    };
    events.on('input', onInput);
    return () => {
      events.off('input', onInput);
      mouseQueue.stop();
      process.off('exit', onExit);
      ptr?.reset();
      pointer.current = null;
      stdout.write(MOUSE_OFF);
    };
  }, [mouse, stdin, stdout, events, mouseQueue, isRawModeSupported, store]);
  useEffect(() => pointer.current?.set(state.pointer), [state.pointer]);

  const cursor = cursorIndex(state, rows);
  // the lane of the detail: the selected one, or the one whose details are open on the epics or the standup screen
  const lane = ctx.detailLane;
  const dataKey = ctx.dataLane ? laneKey(ctx.dataLane) : '';
  useEffect(() => streams?.want(ctx.dataLane), [streams, dataKey]); // eslint-disable-line react-hooks/exhaustive-deps -- another lane, not its new record
  useEffect(() => () => streams?.want(null), [streams]);
  // the motion spinner: one timer, only while the style is spinner and the selected lane runs a node on the
  // screen (its row in the list window, or its detail); the motion budget's fallbacks (2 frames a second,
  // the selected lane only: chart-styles plan, section 4)
  const top = listScroll(state, ctx);
  const spinning = state.look.motion === 'spinner' && (state.screen === 'control' || ctx.placed !== undefined) && Boolean(lane && running(lane))
    && (!ctx.placed && cursor >= top && cursor < top + layout.listRows || Boolean(layout.detail));
  useEffect(() => {
    if (!spinning) return undefined;
    const t = setInterval(() => setFrame((f) => (f + 1) % 1000), SPIN_MS);
    return () => clearInterval(t);
  }, [spinning]);
  // the data pane follows this panel's selected monitor (its repository, its name, a rename too) and
  // the order of the monitors of that repository (a new monitor in the list is written too)
  const at = ctx.cursorLane;
  const monitorOrder = at?.monitor
    ? [...new Set(rows.flatMap((r) => (r.kind === 'lane' && r.lane.monitor && r.lane.root === at.root ? [r.lane.lane] : [])))]
    : [];
  const monitorSel = at?.monitor ? `${commonDirOf(at)}\t${at.lane}\t${monitorOrder.join(',')}` : '';
  useEffect(() => {
    if (!selection || !monitorSel || !at) return;
    selection.select({repo: commonDirOf(at), lane: at.lane, lanes: monitorOrder});
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only a change of the selected monitor or of the order writes
  }, [selection, monitorSel]);
  // no monitor selected and no selection file yet: the first monitor's repository (the selected lane's
  // when it has monitors) with no lane, so a data pane opened now reads that repository and shows All
  const monitors = at?.monitor ? [] : view.snap.lanes.filter((l) => l.monitor && l.section !== 'closed');
  const home = monitors.find((l) => lane && l.root === lane.root) ?? monitors[0];
  const homeOrder = home ? [...new Set(monitors.filter((l) => l.root === home.root).map((l) => l.lane))] : [];
  const defaultSel = home ? `${commonDirOf(home)}\t${homeOrder.join(',')}` : '';
  useEffect(() => {
    if (!selection || !defaultSel || !home) return;
    selection.selectDefault({repo: commonDirOf(home), lane: '', lanes: homeOrder});
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only a change of the default repository or order writes
  }, [selection, defaultSel]);
  // the closed lanes the user has open (the selected one, the unfolded ones): the source gives them
  // their full record, the rest stay summaries (view-panel.json)
  const openClosed = [...new Set([...(lane?.section === 'closed' ? [laneKey(lane)] : []),
    ...rows.flatMap((r) => (r.kind === 'lane' && !r.folded && r.lane.section === 'closed' ? [r.key] : []))])].join('\n');
  // only once the open set rests for WANT_REST_MS: a cursor run over CLOSED rows reads view.json once
  useEffect(() => {
    const t = setTimeout(() => source.want?.(openClosed ? openClosed.split('\n') : []), WANT_REST_MS);
    return () => clearTimeout(t);
  }, [source, openClosed]);
  const files = state.tab === 'report' && lane ? reportFiles(lane) : [];
  const wanted = files[Math.max(0, Math.min(state.fileCursor, files.length - 1))]?.path ?? null;
  useEffect(() => reports.want(wanted), [reports, wanted]);
  const eventsWanted = state.tab === 'observe' && state.obsTab === 'events' && lane ? eventsPath : null;
  useEffect(() => eventsReader.want(eventsWanted), [eventsReader, eventsWanted]);
  const popupLane = state.popup && 'key' in state.popup ? lanes.get(state.popup.key) ?? null : null;
  const needCount = view.snap.lanes.filter((l) => l.section === 'needs').length + view.snap.needs.length;
  // one look for each new view or state, not for each draw
  const conflict = useMemo(() => conflictShown(state, ctx, snap), [state, ctx, snap]);
  const facts = useMemo(() => factsStatus(snap.lanes, snap.now), [snap.lanes, snap.now]);

  // A commit that leaves the screen as it is draws no Ink frame (ui/frame-gate.ts): a clock tick
  // that moves no duration, a rewrite with the same lanes. Keys, new snapshots and resizes draw.
  const rootBox = useRef<DOMElement>(null);
  useLayoutEffect(() => {
    const gate = rootBox.current ? gateFrames(rootBox.current, stdout) : null;
    return () => gate?.remove();
  }, []);

  // the list of the epics or the standup screen; with details open it has the place of control's list
  const width = ctx.placed ? layout.listWidth : size.columns - 2;
  const height = ctx.placed ? layout.listRows : listHeight;
  const own = state.screen === 'standup'
    ? <StandupView summary={snap.standup} width={width} height={height} cursor={state.standupCursor} scroll={ctx.standup?.top ?? state.standupScroll} hoverOpen={state.hoverLink} collapsed={state.standupCollapsed} error={snap.standupError} shareable={shareable} />
    : ctx.epicsDrawn ? <EpicsView lines={ctx.epicsDrawn} monitors={ctx.epics?.monitors ?? []} selected={ctx.epicsMonitor} width={width} height={height} scroll={ctx.epics?.top ?? state.epicsScroll} hoverOpen={state.hoverLink} /> : null;

  return (
    <Box ref={rootBox} flexDirection="column" width={size.columns} height={rowsDrawn} paddingX={1}>
      <TopTabs screen={state.screen} summary={snap.standup} width={size.columns - 2} />
      {stripRows(state, rowsDrawn) > 0 && <Strip snap={view.snap} width={size.columns - 2} />}
      {ctx.card.rows > 0 && <NextMove lines={ctx.card.lines} />}
      {own && !ctx.placed ? own
        : <ListArea own={own} state={ctx.detailState} lanes={view.lanes} real={real} rows={rows} cursor={cursor} scroll={listScroll(state, ctx)} lane={lane} now={snap.now} layout={layout} listHeight={listHeight} peers={view.snap.lanes} report={report} events={eventLog} files={ctx.nodeFiles} streams={laneData} epics={view.snap.epics?.data ?? null} server={ctx.server ?? null} />}
      <Footer width={size.columns - 2} messageRows={messageRowsOf(state, size.columns - 2)} message={state.message || linkHint(state.hoverLink) || (!layout.detail && rows[cursor]?.kind === 'server' && state.screen === 'control' ? SERVER_LIST_HINT : '')} filter={state.filter} filterEditing={state.filterEditing} filterCursor={state.filterCursor}
        writtenAt={snap.writtenAt} facts={facts} needs={needCount} off={ctx.chipsOff} focus={ctx.focusChip} alerts={alerts} more={alertsAll.length > alerts.length} conflict={conflict}
        layoutMs={showTimings ? layoutMs : null} />
      {state.popup && <Popup popup={state.popup} lane={popupLane} columns={size.columns} listHeight={listHeight}
        alertsAll={alertsAll} message={state.message} snap={view.snap} headings={ctx.headings} real={real} hoverLink={state.hoverLink} look={state.look} epicsConfig={state.epicsConfig} typing={typing} />}
    </Box>
  );
}
/** The overview strip (m): the section counts and the oldest ask, one line above the list (model/stats-cells.ts). */
function Strip({snap, width}: {readonly snap: ViewSnapshot; readonly width: number}) {
  const line = useMemo(() => overviewLine(snap, width), [snap, width]);
  return (
    <Text wrap="truncate-end">
      {line.map((s, i) => <Text key={i} color={color(s.color)} bold={s.bold}>{s.text}</Text>)}
    </Text>
  );
}

/** Each title row's [x] mark, from the store's pending effects and last outcomes. */
function rowMarks(rows: Context['rows'], pending: PanelState['pending'], outcomes: PanelState['outcomes']): ReadonlyMap<string, RowMark> {
  const marks = new Map<string, RowMark>();
  if (!pending.size && !outcomes.size) return marks;
  for (const r of rows) {
    if (r.kind !== 'title') continue;
    const key = dismissTarget(r.dismiss);
    const o = outcomes.get(key);
    if (pending.has(key)) marks.set(r.id, {state: 'pending'});
    else if (o) marks.set(r.id, o.ok ? {state: 'done'} : {state: 'failed', error: o.message});
  }
  return marks;
}

/** The [start] text of each row that has one (NEEDS YOU titles, NEEDS YOU lanes with no question), with its mark. */
function startTexts(rows: Context['rows'], width: number, pending: PanelState['pending'], outcomes: PanelState['outcomes']): ReadonlyMap<string, string> {
  const out = new Map<string, string>();
  for (const r of rows) {
    if (r.kind === 'title') out.set(r.id, itemButtons(r, pending, outcomes).find((b) => b.intent.type === 'start')?.text ?? '');
    else if (r.kind === 'lane') {
      const s = laneHeadStart(r.lane, width, pending, outcomes);
      if (s?.text) out.set(r.id, s.text);
    }
  }
  return out;
}

/** The rows whose [start] does nothing now: no orchestrator owns the lane, or it has the item already. */
function startsOffOf(rows: Context['rows'], lanes: ReadonlyMap<string, Lane>, handed: PanelState['handed']): ReadonlySet<string> {
  const out = new Set<string>();
  for (const r of rows) {
    const lane = r.kind === 'lane' ? r.lane : r.kind === 'title' && r.dismiss.kind !== 'orch' && r.open === undefined ? lanes.get(r.dismiss.key) : undefined;
    if (lane && buttonOff({act: 'start', lane, handed: r.kind === 'lane' && handed.has(needsTarget(laneKey(lane)))})) out.add(r.id);
  }
  return out;
}

/** The option buttons of each NEEDS YOU choices row (a plan approval question), with their columns. */
function choiceTexts(rows: Context['rows'], lanes: ReadonlyMap<string, Lane>, width: number, pending: PanelState['pending'], outcomes: PanelState['outcomes']): ReadonlyMap<string, readonly PlacedButton[]> {
  const out = new Map<string, readonly PlacedButton[]>();
  for (const r of rows) if (r.kind === 'choices') out.set(r.id, choiceRowButtons(lanes.get(r.key), r, width, pending, outcomes));
  return out;
}

interface ListAreaProps {
  /** The list of another screen in the place of control's list: its details are open there. */
  readonly own: ReactNode;
  readonly state: PanelState;
  readonly lanes: ReadonlyMap<string, Lane>;
  readonly real: ReadonlyMap<string, string>;
  readonly rows: Context['rows'];
  readonly cursor: number;
  readonly scroll: number;
  readonly lane: Lane | null;
  readonly now: string;
  readonly layout: PanelLayout;
  readonly listHeight: number;
  /** The lanes shown: the slow-node mark compares a node with the same node of the others. */
  readonly peers: readonly Lane[];
  readonly report: ReportDoc | null;
  readonly events: ReportDoc | null;
  readonly files?: readonly NodeFile[];
  readonly streams?: TabData | null | undefined;
  /** The epics as read: the epic and initiative names of an ingest board's task. */
  readonly epics?: EpicsShow | null;
  /** The detail of the selected server, in the place of a lane's detail. */
  readonly server?: ServerPart | null;
}

/**
 * The list and the detail. A wide pane: side by side, the detail (or the
 * preview) on the right. A narrow pane in the detail: the list on top, a
 * divider, the detail below, so the lanes stay in view.
 */
function ListArea({own, state, lanes, real, rows, cursor, scroll, lane, now, layout, listHeight, peers, report, events, files, streams, epics = null, server = null}: ListAreaProps) {
  const d = layout.detail;
  const open = state.mode === 'detail';
  const marks = useMemo(() => rowMarks(rows, state.pending, state.outcomes), [rows, state.pending, state.outcomes]);
  const closedMarks = useMemo(() => closedMarksOf(state), [state.armed, state.pending, state.outcomes]);
  const starts = useMemo(() => startTexts(rows, layout.listWidth, state.pending, state.outcomes), [rows, layout.listWidth, state.pending, state.outcomes]);
  // the selected lane row's own button, over the ones above: they stay cached while the cursor moves
  const sel = rows[cursor];
  const rowButton = sel?.kind === 'lane' ? laneRowButton(sel.lane, layout.listWidth, state.noteArmed === laneArmKey(sel), state.pending, state.outcomes) : null;
  const choices = useMemo(() => choiceTexts(rows, lanes, layout.listWidth, state.pending, state.outcomes), [rows, lanes, layout.listWidth, state.pending, state.outcomes]);
  const drawKey = lookKey();
  const startsOff = useMemo(() => startsOffOf(rows, lanes, state.handed), [rows, lanes, state.handed]);
  const list = layout.listRows > 0 && (own ?? <ListView rows={rows} scroll={scroll} height={layout.listRows} cursor={cursor} width={layout.listWidth} marks={marks} seen={state.seen} starts={starts} startsOff={startsOff} button={rowButton?.text} buttonOff={rowButton?.off === true} choices={choices} hoverId={state.hoverId} hoverLink={state.hoverLink} closed={closedMarks} noteArmed={state.noteArmed} drawKey={drawKey} />);
  const detail = d && server ? <ServerView drawn={server} width={d.width} height={d.height} scroll={open ? state.detailScroll : 0} rows={server.rows} hoverLink={state.hoverLink} />
    : d && <DetailView lane={lane} tab={state.tab} now={now} width={d.width} height={d.height} preview={!open} scroll={open ? state.detailScroll : 0} fileCursor={state.fileCursor} report={report}
    graphView={state.graphView} mapLayout={state.mapLayout} graphNode={chosenNode(state, lane)} station={state.station} mermaidSource={state.mermaidSource} peers={peers}
    narrow={d.left === 0} pending={state.pending} outcomes={state.outcomes} real={real}
    obsTab={state.obsTab} auditFilter={state.auditFilter} events={events} streams={streams} dataWindowMs={state.dataWindowMs} hoverLink={state.hoverLink} drawKey={drawKey} board={state.board} epics={epics} {...(files ? {files} : {})} />;
  if (d && d.left > 0) {
    return (
      <Box flexDirection="row" height={listHeight}>
        {list}
        <Box marginLeft={1} paddingLeft={1} borderStyle="single" borderTop={false} borderBottom={false} borderRight={false} borderColor="gray">
          {detail}
        </Box>
      </Box>
    );
  }
  return (
    <Box flexDirection="column" height={listHeight}>
      {list}
      {d && layout.listRows > 0 && <Text color={theme.grey}>{'─'.repeat(d.width)}</Text>}
      {detail}
    </Box>
  );
}

