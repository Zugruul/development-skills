import {Box, Text} from 'ink';
import {memo, useMemo} from 'react';
import {detailLines} from '../model/detail-lines.js';
import type {GraphView} from '../model/flow.js';
import type {MapLayout} from '../source/ui-state.js';
import {detailBodyRows} from '../model/layout.js';
import {actionBarLine, actionButtons, tabSegments} from '../model/targets-cells.js';
import type {ReportDoc} from '../model/report-doc.js';
import type {TabData} from '../model/data-tab.js';
import type {EpicsShow, Lane} from '../model/types.js';
import {NO_BOARD_UI, type BoardUi} from '../model/ingest-board.js';
import type {DetailTab} from '../state/intent.js';
import type {PanelState} from '../state/update.js';
import {ButtonText} from './ButtonText.js';
import {LinesView} from './LinesView.js';
import {ConflictMark} from './PrLink.js';
import {color, sectionColor, theme} from './theme.js';
import {type AuditFilter, type ObsTab} from '../model/observe.js';
import {obsSegments} from '../model/observe-cells.js';
import {NO_FILES, type NodeFile} from '../model/node-file.js';

/** The observability tab's sub-tab row, under the tab bar, from the same segments a click is tested against. */
function SubTabs({tab, width}: {readonly tab: ObsTab; readonly width: number}) {
  return (
    <Text wrap="truncate-end">
      {obsSegments(tab, width).map((s, i) => (s.active ? <Text key={i} bold inverse>{s.text}</Text> : <Text key={i} color={theme.blue}>{s.text}</Text>))}
    </Text>
  );
}

interface Props {
  readonly lane: Lane | null;
  readonly tab: DetailTab;
  readonly now: string;
  readonly width: number;
  readonly height: number;
  /** A preview beside the list (wide pane) rather than the whole pane. */
  readonly preview: boolean;
  /** First body line on screen (state.detailScroll); the preview always starts at 0. */
  readonly scroll: number;
  /** A narrow pane (the detail under the list): the action bar offers zoom. */
  readonly narrow: boolean;
  readonly pending: PanelState['pending'];
  readonly outcomes: PanelState['outcomes'];
  /** The report tab's selected file. */
  readonly fileCursor?: number;
  /** The report tab's shown file as read. */
  readonly report?: ReportDoc | null;
  /** Real paths for the report tab's approval banner (source/real-paths.ts). */
  readonly real?: ReadonlyMap<string, string>;
  /** The graph tab's view (t) and the lanes shown (the slow-node median). */
  readonly graphView?: GraphView;
  readonly mapLayout?: MapLayout;
  readonly peers?: readonly Lane[];
  /** The node selected in the graph tab's boxes (click, < >); null: the current or last-run node. */
  readonly graphNode?: string | null;
  /** The map's station cursor (↑↓ or ←→ in the graph tab). */
  readonly station?: number;
  /** The report tab shows mermaid source, not drawings (v). */
  readonly mermaidSource?: boolean;
  /** The observability tab's sub-tab, audit filter and notification log. */
  readonly obsTab?: ObsTab;
  readonly auditFilter?: AuditFilter;
  readonly events?: ReportDoc | null;
  /** The data tab: the monitor's streams as read, and the time window. */
  readonly streams?: TabData | null | undefined;
  readonly dataWindowMs?: number;
  /** The graph tab: the selected node's files (source/node-files.ts). */
  readonly files?: readonly NodeFile[];
  /** The link target under the mouse pointer (PanelState.hoverLink). */
  readonly hoverLink?: string | null;
  /** The Look as drawn (model/look-cells.ts lookKey): a change draws the lines again. */
  readonly drawKey?: unknown;
  /** What the user opened or chose on an ingest lane's board, and the epics as read (the epic and initiative of a task). */
  readonly board?: BoardUi;
  readonly epics?: EpicsShow | null;
}

const NO_PEERS: readonly Lane[] = [];

/** The tab bar, from the same segments a click is tested against (model/targets-cells.ts). */
function Tabs({lane, tab, width}: {readonly lane: Lane; readonly tab: DetailTab; readonly width: number}) {
  return (
    <Text wrap="truncate-end">
      {tabSegments(lane, tab, width).map((s, i) => {
        if (s.active) return <Text key={i} bold inverse>{s.text}</Text>;
        if (s.step) return <Text key={i} color={theme.blue}>{s.text}</Text>;
        const text = s.dot ? s.text.replace('●', '') : s.text;
        return (
          <Text key={i} color={theme.grey}>
            {s.dot ? text.trimEnd() : text}{s.dot ? <Text color={theme.red}>●</Text> : null}{s.dot ? ' ' : ''}
          </Text>
        );
      })}
    </Text>
  );
}

/** The detail's last row: the buttons that apply to the lane, from the same model a click is tested against. */
function ActionBar({lane, narrow, pending, outcomes, width}: {readonly lane: Lane; readonly narrow: boolean; readonly pending: PanelState['pending']; readonly outcomes: PanelState['outcomes']; readonly width: number}) {
  const line = actionBarLine(actionButtons(lane, narrow, pending, outcomes, width), width);
  return (
    <Text wrap="truncate-end">
      {line.map((s, i) => (s.star ? <ConflictMark key={i} /> : s.button ? <ButtonText key={i} text={s.text} of={s.button.text} off={s.button.off !== undefined} color={color(s.color)} /> : <Text key={i}>{s.text}</Text>))}
    </Text>
  );
}

const NO_REAL: ReadonlyMap<string, string> = new Map<string, string>();

/** One lane: header, tabs, a scrolling window of the tab's lines, and the action bar. */
export const DetailView = memo(function DetailView({lane, tab, now, width, height, preview, scroll, narrow, pending, outcomes, fileCursor = 0, report = null, graphView = 'map', mapLayout = 'auto', mermaidSource = false, peers = NO_PEERS, real = NO_REAL, station = -1, graphNode = null, obsTab = 'metrics', auditFilter = 'all', events = null, streams, dataWindowMs = Number.POSITIVE_INFINITY, hoverLink = null, files = NO_FILES, drawKey = null, board = NO_BOARD_UI, epics = null}: Props) {
  const rows = detailBodyRows(height);
  const lines = useMemo(() => (lane ? detailLines(lane, tab, now, width, fileCursor, {graphView, mapLayout, mermaidSource, peers, report, real, pending, outcomes, height: rows, station: preview ? -1 : station, graphNode, obsTab, auditFilter, events, files, streams, dataWindowMs, board, epics}) : []),
    // eslint-disable-next-line react-hooks/exhaustive-deps -- drawKey: the Look the renderers read (model/look-cells.ts)
    [lane, tab, now, width, fileCursor, graphView, mapLayout, mermaidSource, peers, report, real, pending, outcomes, rows, station, preview, graphNode, obsTab, auditFilter, events, files, streams, dataWindowMs, drawKey, board, epics]);
  if (!lane) return <Box width={width} height={height}><Text color={theme.grey}>Select a lane to see its detail.</Text></Box>;
  return (
    <Box flexDirection="column" width={width} height={height} overflow="hidden">
      <Text wrap="truncate-end">
        <Text bold color={sectionColor[lane.section]}>{lane.lane}</Text>
        <Text color={theme.grey}>  {lane.section} · {lane.pattern_name}{preview ? '' : '  (Esc: back)'}</Text>
      </Text>
      <Tabs lane={lane} tab={tab} width={width} />
      {tab === 'observe' ? <SubTabs tab={obsTab} width={width} /> : null}
      <Box flexDirection="column" marginTop={tab === 'observe' ? 0 : 1}>
        <LinesView lines={lines} scroll={scroll} rows={rows} hoverOpen={hoverLink} keys={preview ? 'Enter: detail' : tab === 'report' ? 'PgUp PgDn ↑↓ { } t , .' : tab === 'graph' && graphView === 'map' ? 'stations ↑↓ ←→ Enter w l · t time' : tab === 'graph' && graphView === 'time' ? 'PgUp PgDn ↑↓ · t map' : tab === 'observe' ? `← → sub-tabs${obsTab === 'audit' ? ' · < > filter' : ''} · PgUp PgDn ↑↓` : tab === 'data' ? 'PgUp PgDn ↑↓ · w window' : 'PgUp PgDn ↑↓ wheel'} />
      </Box>
      <Box flexGrow={1} />
      <ActionBar lane={lane} narrow={narrow} pending={pending} outcomes={outcomes} width={width} />
    </Box>
  );
});
