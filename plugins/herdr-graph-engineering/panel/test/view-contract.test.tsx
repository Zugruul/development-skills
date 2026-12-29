// The view contract (references/view-contract.md, references/view.schema.json) against the panel's
// own typed copy (src/model/types.ts) and the fixture the Ink tests use (src/model/fixture.ts).
// The panel reads view.json through parse-view.ts, which may convert a field (queue "queue 2/5" to
// {place, of}); so this test compares names, not types. tests/section-panel.sh checks the types of a
// real view.json, view-panel.json, view-repos.json and the stream files against the same schema.
import assert from 'node:assert/strict';
import {readFileSync, realpathSync} from 'node:fs';
import {test} from 'node:test';
import {fileURLToPath} from 'node:url';
import ts from 'typescript';
import {FIXTURE} from '../src/model/fixture.js';

// through the node_modules link to the real panel folder: the gate runs the tests in a copy of panel/ that has no references/
const PLUGIN_DIR = new URL('../../', `file://${realpathSync(new URL('../node_modules', import.meta.url))}/`);
const SCHEMA_FILE = fileURLToPath(new URL('references/view.schema.json', PLUGIN_DIR));
const TYPES_FILE = fileURLToPath(new URL('../src/model/types.ts', import.meta.url));

interface Def {
  readonly properties?: Record<string, unknown>;
}
const schema = JSON.parse(readFileSync(SCHEMA_FILE, 'utf8')) as {$defs: Record<string, Def>};

/** Each interface of types.ts that types a part of a view file, and the schema definitions that hold its fields. */
const MAPPED: Record<string, readonly string[]> = {
  Lane: ['lane', 'laneSlim'],
  GraphNode: ['node'],
  Loop: ['loop'],
  Run: ['run'],
  StateSpan: ['stateSpan'],
  FlowCheck: ['flowCheck'],
  PostEvent: ['postEvent'],
  FlowPost: ['flowPost'],
  Flow: ['flow'],
  MonitorFacts: ['monitorFacts'],
  MonitorCheckFailed: ['monitorCheckFailed'],
  IngestFacts: ['ingestFacts'],
  IngestBoard: ['ingestBoard'],
  BoardTask: ['ingestBoardTask'],
  BoardSection: ['ingestBoardSection'],
  LaneLifecycle: ['lifecycle'],
  LifecycleStage: ['lifecycleStage'],
  StatsWindow: ['statsWindow'],
  AnswerStats: ['answerStats'],
  Entered: ['entered'],
  Check: ['check'],
  PullRequest: ['pullRequest'],
  Question: ['question'],
  UiAsk: ['uiAsk'],
  LiveAsk: ['ask'],
  Block: ['block'],
  Goal: ['goal'],
  LaneFinish: ['finish'],
  Standup: ['standup'],
  StandupEntry: ['standupEntry'],
  StandupSummary: ['standupSummary'],
  StandupGoing: ['standupGoing'],
  StandupDay: ['standupDay'],
  StandupGroup: ['standupGroup'],
  StandupArchiveCounts: ['standupArchiveCounts'],
  StandupDone: ['standupDone'],
  StandupPr: ['standupPr'],
  StandupLaneRef: ['standupLane'],
  GhFacts: ['ghFacts'],
  Pause: ['paused'],
  StartWhen: ['start'],
  Orchestrator: ['orchestrator'],
  Decision: ['decision'],
  ReviewFinding: ['reviewFinding'],
  ReviewSummary: ['review'],
  // the output of epic.sh show --json, which model/epics.ts reads
  EpicOpen: ['epicOpen'],
  EpicRepo: ['epicRepo'],
  EpicLane: ['epicLane'],
  EpicGroup: ['showGroup'],
  Epic: ['showEpic'],
  Initiative: ['showInitiative'],
  EpicsShow: ['epicsShow'],
};

/** The interfaces that are no copy of a view file part, and why (references/view-contract.md, "The panel's types"). */
const NOT_MAPPED: Record<string, string> = {
  GateView: 'parse-view.ts toGateView builds it from the gate heartbeat (schema gateFacts)',
  RepoFacts: 'parse-view.ts builds it from view-repos.json (schema viewRepos)',
  Tokens: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  CostSum: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  CostRun: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  CostLoop: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  CostMissing: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  LaneCosts: 'parse-view.ts toCosts converts the costs cache (schema costs)',
  OrchestratorNeed: 'from the session files, not from a view file',
  UserNote: 'from the session files, not from a view file',
  ServerLink: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  ServerPortEntry: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  ServerItem: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  Server: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  ServerResult: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  ServersRead: 'from servers.json and servers-state.json as model/servers.ts reads them ($defs serversFile, serversState; tests/section-servers.sh checks the files)',
  Terminal: 'from terminals.json as model/terminals.ts reads it ($defs terminalsFile; tests/section-terminals.sh checks the file)',
  AlertRef: 'the panel names its own alerts (live-source.ts), from no view file',
  AlertDetail: 'the facts of a panel alert, from gh/status.json (source/gh-stale.ts), no view file',
  EpicsRead: 'the last read of epic.sh show --json and why it failed (source/epics-source.ts), from no view file',
  ViewSnapshot: 'the panel read of every view file and session file together',
};

/** Fields the panel adds itself: they are in no view file. */
const PANEL_ONLY: Record<string, readonly string[]> = {
  Lane: ['addressedNote'],
  // the repository of the lane folder whose view-standup.json it came from (source/file-source.ts)
  StandupGoing: ['root'],
  StandupDone: ['root'],
  StandupSummary: ['roots'],
  // the items of the group, which the panel files under it itself (model/standup-summary.ts standupGroups)
  StandupGroup: ['still_going', 'days'],
};

/** Fields parse-view.ts renames: the panel's name and the name in the view file. */
const RENAMED: Record<string, Readonly<Record<string, string>>> = {
  Lane: {history_total: 'history'},
};

/** The name of a panel field in the view file. */
function rawName(iface: string, field: string): string {
  return RENAMED[iface]?.[field] ?? field;
}

/** Every interface of types.ts with the names of its own fields (an `extends` adds the base's later). */
function interfaces(): Map<string, string[]> {
  const src = ts.createSourceFile(TYPES_FILE, readFileSync(TYPES_FILE, 'utf8'), ts.ScriptTarget.Latest, true);
  const out = new Map<string, string[]>();
  src.forEachChild((n) => {
    if (!ts.isInterfaceDeclaration(n)) return;
    const names: string[] = [];
    for (const m of n.members) {
      if (ts.isPropertySignature(m) && m.name && (ts.isIdentifier(m.name) || ts.isStringLiteral(m.name))) names.push(m.name.text);
    }
    out.set(n.name.text, names);
  });
  return out;
}

function schemaNames(defs: readonly string[]): Set<string> {
  const names = new Set<string>();
  for (const d of defs) {
    const def = schema.$defs[d];
    assert.ok(def, `the schema defines ${d}`);
    for (const k of Object.keys(def.properties ?? {})) names.add(k);
  }
  return names;
}

test('every interface of types.ts is mapped to the schema or named as not a view file part', () => {
  for (const name of interfaces().keys()) {
    assert.ok(name in MAPPED || name in NOT_MAPPED, `types.ts ${name}: add it to MAPPED or NOT_MAPPED`);
  }
  for (const name of [...Object.keys(MAPPED), ...Object.keys(NOT_MAPPED)]) {
    assert.ok(interfaces().has(name), `types.ts has no interface ${name}`);
  }
});

test('every field of a mapped interface is a field of its schema definition', () => {
  const all = interfaces();
  for (const [name, defs] of Object.entries(MAPPED)) {
    const names = schemaNames(defs);
    const own = new Set(PANEL_ONLY[name] ?? []);
    const missing = (all.get(name) ?? []).filter((f) => !names.has(rawName(name, f)) && !own.has(f));
    assert.deepEqual(missing, [], `types.ts ${name}: fields not in the schema (${defs.join(', ')})`);
  }
});

test('the panel-only fields are really not in the schema', () => {
  for (const [name, fields] of Object.entries(PANEL_ONLY)) {
    const names = schemaNames(MAPPED[name] ?? []);
    for (const f of fields) assert.ok(!names.has(f), `${name}.${f} is in the schema: remove it from PANEL_ONLY`);
  }
});

test('every field of the fixture the Ink tests use is named in the schema', () => {
  const lane = schemaNames(MAPPED['Lane'] ?? []);
  const node = schemaNames(['node']);
  const question = schemaNames(['question']);
  const pr = schemaNames(['pullRequest']);
  const own = new Set(PANEL_ONLY['Lane'] ?? []);
  const extra = new Set<string>();
  for (const l of FIXTURE.lanes) {
    for (const k of Object.keys(l)) if (!lane.has(rawName('Lane', k)) && !own.has(k)) extra.add(`lane.${k}`);
    for (const n of l.nodes) for (const k of Object.keys(n)) if (!node.has(k)) extra.add(`node.${k}`);
    for (const q of l.questions) for (const k of Object.keys(q)) if (!question.has(k)) extra.add(`question.${k}`);
    for (const p of l.prs) for (const k of Object.keys(p)) if (!pr.has(k)) extra.add(`pr.${k}`);
  }
  assert.deepEqual([...extra].sort(), []);
});

test('the schema is for view_version 1, the version the panel reads', () => {
  const lane = schema.$defs['lane']?.properties?.['view_version'] as {const?: number} | undefined;
  assert.equal(lane?.const, 1);
});
