// The data contract with the engine: one entry of <lane folder>/view.json, as
// engine.sh write_view gives it (src/view.sh view_build). Only the fields the
// panel reads are typed; the engine may add more, and the panel ignores them.

/** The engine's shown state of a lane (src/state.sh), in display order. */
import type {FileRef} from './file-refs.js';

export type Section =
  | 'needs'
  | 'monitoring'
  /** An ingest lane in its open state (view.json section monitoring, pattern ingest): the panel's own group. */
  | 'ingestion'
  | 'paused'
  | 'planning'
  | 'working'
  | 'reviewing'
  | 'landable'
  | 'queued'
  | 'merged'
  | 'done'
  | 'closed';

/** 'starting': the engine claimed the node and its agent is starting (lane.sh); drawn as running.
 * 'paused': panel only (model/pause.ts shownLane), a running node of a paused lane; view.json never has it. */
export type NodeStatus = 'waiting' | 'starting' | 'running' | 'paused' | 'done' | 'failed' | 'blocked' | 'skipped';

/**
 * A gate run as the panel shows it, from the engine's heartbeat (scripts/gate.sh,
 * src/gatefile.sh gate_facts): counts so far, no total. parse-view.ts toGateView
 * is the only reader of the raw gate.
 */
export interface GateView {
  readonly ok: number;
  readonly fail: number;
  /** Seconds the gate ran (or runs); null when unknown. */
  readonly elapsedS: number | null;
  readonly finished: boolean;
  /** The gate command's exit code once finished, else null. */
  readonly exit: number | null;
  /** The last line of the gate log. */
  readonly last: string;
  /** The failing test names, at most 20. */
  readonly failedNames: readonly string[];
  /** The log is quiet but the gate uses the CPU. */
  readonly busy: boolean;
}

export interface GraphNode {
  readonly node: string;
  readonly status: NodeStatus;
  readonly result: string;
  readonly retries: number;
  readonly needs: readonly string[];
  readonly when: string;
  readonly retry: { readonly to: string; readonly on: string } | null;
  readonly agent: string;
  readonly live: string;
  /** the agent is idle or done, but a screen showed work of its own in the background (drift.sh judge_busy) */
  readonly background?: boolean;
  readonly ref: string;
  readonly human: string | null;
  readonly gate: GateView | null;
  readonly progress: string;
  /** Since when the node's agent start runs (view.json, a job of the engine); null when none runs. */
  readonly starting_at?: string | null;
  /** When the node's last run started and ended (view.json, from the lane history); null when unknown. */
  readonly started_at?: string | null;
  readonly ended_at?: string | null;
  /** The last 10 runs, newest first (view.json, for the time view bars only); missing in an older view. */
  readonly runs?: readonly Run[];
  /** Every run in the lane history (the engine counts it); more than runs.length: "+n earlier runs". */
  readonly runs_total?: number;
  /** The graph role (view.json, PR 6): implementer, reviewer, planner, gate, human, ...; missing in an older view. */
  readonly role?: string;
  /** a step node's run mode (agent, command, wait, user; references/steps.md), else absent or null */
  readonly mode?: string | null;
  /** A plan node (src/state.sh isplan), for the PLANNING heading; missing in an older view. */
  readonly plan?: boolean;
  /** One entry per retry edge from this node (view.json, PR 6); missing in an older view: "n/a: engine too old". */
  readonly loops?: readonly Loop[];
}

/** A retry edge from a node and what its history recorded (src/view.sh, panel-ux PR 6). */
export interface Loop {
  readonly to: string;
  readonly on: string;
  /** Only the history lines of a successful lane.sh retry on this edge: never a result or a limit stop. */
  readonly taken: number;
  readonly last_at: string | null;
  /** The source asked for a retry the engine has not run yet. */
  readonly pending: boolean;
  /** The edge's max stopped it; its retry-limit question is open. */
  readonly stopped: {readonly at: string; readonly max: number} | null;
}

/** A lane-state span of the history (view.json flow.states). */
export interface StateSpan {
  readonly state: string;
  readonly since: string | null;
  readonly until: string | null;
}

/** A CI check of the PR's head commit (view.json flow.post.checks); a missing time is null. */
export interface FlowCheck {
  readonly name: string;
  readonly state: string;
  readonly conclusion: string | null;
  readonly url: string;
  readonly started_at: string | null;
  readonly completed_at: string | null;
  /** A status context has one time: when it was created. */
  readonly created_at: string | null;
}

/** A post-PR change the engine saw (view.json flow.post.events): the time is when its facts read saw it. */
export interface PostEvent {
  readonly kind: string;
  readonly at: string;
  readonly detail: string;
}

/** The steps after the PR (view.json flow.post): each from the facts cache or the lane file, bounded with totals. */
export interface FlowPost {
  readonly pr: {readonly number: number; readonly url: string; readonly draft: boolean; readonly state: string; readonly opened_at: string | null; readonly merged_at: string | null; readonly conflict?: boolean} | null;
  /** The facts read failed (.facts.pr.error). */
  readonly error: string | null;
  readonly events: readonly PostEvent[];
  readonly events_total: number;
  readonly checks: readonly FlowCheck[];
  /** Every check of the head commit (GitHub's totalCount); null when the cache has no total. */
  readonly checks_total: number | null;
  /** The head commit's rollup state over every check (SUCCESS, FAILURE, ERROR, PENDING, EXPECTED); null when not read. */
  readonly ci_state?: string | null;
  readonly reviews: {
    readonly decision: string;
    readonly by: readonly {readonly login: string; readonly state: string; readonly at: string | null}[];
    /** Every fetched review, oldest first, at most 30 (src/view.sh); absent in an older view.json. */
    readonly events?: readonly {readonly login: string; readonly state: string; readonly at: string | null}[];
    /** null: the review list was not read (no facts cache entry). */
    readonly reviewers_total: number | null;
    readonly reviews_fetched: number | null;
    readonly reviews_total: number | null;
  } | null;
  readonly threads: {readonly unresolved: number; readonly total: number; readonly fetched: number} | null;
  readonly ready: {readonly draft: boolean | null; readonly waits: string} | null;
  readonly queue: {readonly pos: number; readonly of: number} | null;
  readonly bump: {readonly state: string; readonly level: string | null} | null;
  readonly merge: {readonly auto: boolean; readonly waits: string} | null;
}

/** The lane flow data (view.json flow, panel-ux PR 6). */
export interface Flow {
  readonly states: readonly StateSpan[];
  readonly states_total: number;
  readonly post: FlowPost;
}

/** A monitor lane's row facts (view.json monitor): what it watches, its last check, its open
 * findings (the findings file, never the lane's questions), its until and whether the user stopped it. */
export interface MonitorFacts {
  readonly targets: string;
  readonly last_check: string | null;
  readonly findings_open: number;
  readonly stopped: boolean;
  readonly until: {readonly text: string; readonly ends_at: string | null; readonly left_s: number | null};
  /** Its data streams (src/stream.sh stream_list), for the row's "▤ N streams"; missing in an older view. */
  readonly streams?: number;
  /** The file it is based on (src/view.sh monitor_source): a preset, session-monitor.sh or the pattern; missing when none is known. */
  readonly source?: string;
  /** On WSL, the Windows form of source (wslpath -w); missing elsewhere. */
  readonly source_win?: string;
  /** A failed check (view.json monitor.check_failed, src/view.sh): one card item with [why] and [fix]; missing while no check failed. */
  readonly check_failed?: MonitorCheckFailed;
}

/** A failed monitor check as one item: under NEXT (tier next) or NEEDS YOU (tier needs); fix: the one safe recovery, sent to the orchestrator. */
export interface MonitorCheckFailed {
  readonly node: string;
  readonly agent: string;
  readonly check: string;
  /** The report path the step named; '' when none. */
  readonly ref: string;
  readonly at: string;
  /** The report's last "check <n>: <ok|warn|fail>, ..." line; '' when the report has none. */
  readonly summary: string;
  readonly fails: number;
  /** The newest open finding id, or ''. */
  readonly finding: string;
  readonly tier: 'next' | 'needs';
  readonly fix: {readonly kind: 'route' | 'rerun'; readonly text: string};
}

/** An ingest lane's row facts (view.json ingest, src/view.sh from its status.json, references/ingest.md). */
export interface IngestFacts {
  readonly source: string;
  readonly preset: string;
  readonly instance: string;
  readonly scope: string;
  readonly query: string;
  readonly mode: string;
  readonly stopped: boolean;
  readonly buffer: {readonly count: number; readonly size: number; readonly refill_below: number};
  /** Items consumed today (UTC day). */
  readonly today: number;
  /** The lanes it fed that still hold their item in consumed/. */
  readonly fed: readonly {readonly lane: string; readonly id: string}[];
  /** The open proposal (mode propose), or null. */
  readonly proposal: {readonly id: string; readonly title: string; readonly question: number} | null;
  readonly last_fetch: string | null;
  readonly next_fetch: string | null;
  readonly error: {readonly text: string; readonly fails: number} | null;
  /** Every task of the last fetch by upstream status (view.json ingest.board); absent from an older engine. */
  readonly board?: IngestBoard;
  /** Who writes its tasks' statuses back (the writeback setting): the repository's lifecycle, or none; absent from an older engine. */
  readonly writes?: {readonly mode: 'lifecycle' | 'none'; readonly lifecycle?: string; readonly why?: string};
}

/** One task of an ingest board: sanitized fields only (references/ingest.md "The board"). */
export interface BoardTask {
  readonly id: string;
  readonly title: string;
  readonly url: string;
  /** The upstream status name (a ClickUp or Jira status), or null when the adapter gives none. */
  readonly status: string | null;
  /** open or closed. */
  readonly state: string;
  /** The names of the lanes that work on it: the lane it fed and every linked lane. */
  readonly lanes: readonly string[];
  /** The upstream handles of its assignees; empty when none or from an older engine. */
  readonly assignees: readonly string[];
  /** The group of its status (not-started, active, done, closed), or null when none is known. */
  readonly group: string | null;
}

/** A section of an ingest board: a label, its group and the upstream statuses it holds, in the order of the board. */
export interface BoardSection {
  readonly label: string;
  readonly group: string | null;
  readonly statuses: readonly string[];
}

/** An ingest lane's board (view.json ingest.board). statuses: the ones to show, in order; empty: every status present. */
export interface IngestBoard {
  readonly statuses: readonly string[];
  readonly at: string | null;
  readonly items: readonly BoardTask[];
  /** The handle of the user on the source (the owner filter's me), or null. */
  readonly me: string | null;
  /** The finished tasks the fetch keeps: those of the last done_days days, or null. */
  readonly done_days: number | null;
  /** The workflow file the sections come from, or null. */
  readonly workflow: string | null;
  /** The sections in order; absent: one per status of `statuses`. */
  readonly sections?: readonly BoardSection[];
}

/** One run of a node: a "<node> running" history line and the end line after it (src/view.sh). */
export interface Run {
  readonly s: string | null;
  readonly e: string | null;
  /** pass, fail, changes, done, failed, skipped, running, or unknown (no end recorded); panel only: paused (model/pause.ts). */
  readonly result: string;
  /** The run's number in the node's whole history (PR 6); missing in an older view. */
  readonly n?: number;
  /** Its failure ref or the review's note (PR 6); "" when none. */
  readonly cause?: string;
}

/** The engine's day and hour boundaries for the stats (view.json stats_window, epoch seconds). */
export interface StatsWindow {
  readonly day_start: number;
  readonly hour_start: number;
  readonly hours: number;
}

/** Today's answers of a lane, counted by the engine over every question of the lane file (view.json answer_stats). */
export interface AnswerStats {
  readonly answered_user: number;
  readonly answered_afk: number;
  /** Answers with no author recorded (before lane.sh answer --by). */
  readonly answered_unknown: number;
  readonly withdrawn: number;
  /** The waits of the user's answers, in seconds, sorted (at most 500). */
  readonly wait_s_user: readonly number[];
  /** Present when wait_s_user holds fewer values than answers: the median is incomplete. */
  readonly wait_total?: number;
}

/** An end state the lane entered today (view.json entered_today, from its history). */
export interface Entered {
  readonly to: string;
  readonly at: string;
}

export type PrState = 'OPEN' | 'MERGED' | 'CLOSED';

/** One check of the facts cache: a CheckRun {name, status, conclusion} or a StatusContext {context, state}. */
export interface Check {
  readonly name?: string;
  readonly context?: string;
  readonly status?: string;
  readonly conclusion?: string | null;
  readonly state?: string;
  /** Its page on GitHub or of its CI: a CheckRun has detailsUrl, a StatusContext targetUrl. */
  readonly detailsUrl?: string | null;
  readonly completedAt?: string | null;
  readonly targetUrl?: string | null;
}

/** What a pull request waits for (view.json merge_status, src/prconflict.sh pr_status): ready is open, no draft and mergeable now; blocked is open, no draft, with a conflict, checks or a review in the way. */
export type MergeStatus = 'ready' | 'blocked' | 'draft' | 'merged' | 'closed';

export interface PullRequest {
  readonly number: number;
  readonly url: string;
  readonly state: PrState;
  readonly isDraft: boolean;
  readonly reviewDecision: '' | 'APPROVED' | 'CHANGES_REQUESTED' | 'REVIEW_REQUIRED';
  readonly mergedAt: string | null;
  /** It is open and conflicts with its base (view.json): a red * after its number (model/pr-mark.ts). */
  readonly conflict?: boolean;
  /** Null: not known. Missing: an older engine, or the summary of a closed lane. */
  readonly merge_status?: MergeStatus | null;
  /** The mock's CI roll-up, or the facts cache's list of checks. */
  readonly checks?: 'pass' | 'fail' | 'pending' | readonly Check[] | null;
  readonly error?: string;
  /** The commit its branch is at; missing on a mentioned pull request. */
  readonly headRefOid?: string;
}

export interface Question {
  readonly id: number;
  readonly node: string;
  readonly kind: string;
  readonly asked_at: string | null;
  /** When it was recorded (view.json); asked_at is when it was put to the user. */
  readonly at?: string | null;
  /** A few words for the NEEDS YOU title line (view.json: the question's title, else the first words of its text). */
  readonly title?: string;
  /** The whole question; its first line is the question, the lines after it its detail. */
  readonly text?: string;
  /** AFK decides it (view.json): it waits for nobody. */
  readonly afk?: boolean;
  /** The engine's one rule (view.json, waits_for_user in src/state.sh): it waits for the user. */
  readonly waits?: boolean;
  /** "plan-approval": the plan approval question (lane.sh ask --purpose plan-approval); missing on any other. */
  readonly purpose?: string;
  /** view.json: true only while the question has that purpose and its node is still a plan approval node. */
  readonly approval_ok?: boolean;
  /** The file the question is about (lane.sh ask --ref): for the approval, the plan's Markdown file. */
  readonly ref?: string;
  /** Its answer options (lane.sh ask --option), in their order: the panel offers them as buttons. */
  readonly options?: readonly string[];
  /** The files it is about (lane.sh ask --file), with their open buttons (model/file-refs.ts). */
  readonly files?: readonly FileRef[];
}

/** An agent that waits for the user in its own pane (view.json blocks): the panel only goes there; it sends and answers nothing. */
export interface Block {
  readonly node: string;
  readonly agent: string;
  /** refused: the client's own check stopped an action; permission: a permission prompt is open; dialog: another dialog is open. */
  readonly kind: 'refused' | 'permission' | 'dialog';
  /** The action in plain words ('' for a dialog) and what the check said: text of an agent and of a check, never a command. */
  readonly action: string;
  readonly reason: string;
  /** false: the check gave no verdict. */
  readonly judged: boolean;
  readonly at: string;
  /** The refused actions of the turn. */
  readonly count: number;
  readonly gen: string;
}

/** A ui-design hub decision a lane waits on (src/uiasks.sh): the hub card, the hub page of its port, its ask time (epoch s). */
export interface UiAsk {
  readonly id: string;
  readonly title: string;
  readonly url: string;
  readonly created: number;
}

/** A live ask of an agent (its screen or its Stop hook): a reason of its own, beside the recorded questions. */
export interface LiveAsk {
  readonly node: string;
  readonly agent: string;
  readonly text: string;
  /** The ask's generation (src/view.sh: a hash of its text, the agent's run and its Herdr state seq):
   * a new ask of the same agent has a new one. An older view.json has none (model/requests.ts askGen). */
  readonly gen?: string;
  /** The files it is about (the agent's FILE lines). */
  readonly files?: readonly FileRef[];
}

export interface Goal {
  readonly state: 'current' | 'last';
  readonly node: string;
  readonly text: string;
}

/** The types of a standup entry (scripts/src/standup.sh STANDUP_TYPES); In progress is no entry. */
export type StandupType = 'started' | 'main' | 'scope' | 'review' | 'blocker' | 'in_review' | 'done';

/** One standup entry (view.json standup.entries[]). */
export interface StandupEntry {
  readonly id: number;
  readonly type: StandupType;
  readonly at: string | null;
  readonly text: string;
  readonly by?: 'engine' | 'orchestrator' | 'agent';
  readonly node?: string;
  /** The human reviewer of a review entry. */
  readonly reviewer?: string;
  readonly ref?: string;
  /** The user left it out of the standup (lane.sh standup exclude): kept, dimmed, out of A, B and the badge. */
  readonly excluded?: boolean;
}

/** A lane's standup timeline (view.json standup): its entries, the pinned In progress line, the shared marker. */
export interface Standup {
  readonly entries: readonly StandupEntry[];
  readonly in_progress: {readonly at: string | null; readonly text: string} | null;
  /** The id of the newest entry the user marked shared, or null. */
  readonly shared: number | null;
  /** The engine's count of the entries after shared (every entry when null). */
  readonly unshared: number;
}


/** view-standup.json (src/standup.sh su_summary): the standup summary of every lane of a repository. */
export type StandupStatus = 'in_progress' | 'in_review' | 'blocked' | 'needs_you';
export interface StandupPr {
  /** Missing: not known. */
  readonly merge_status?: MergeStatus;
  /** It is open and conflicts with its base. */
  readonly conflict?: true;
  readonly n: number;
  readonly url: string;
}
export interface StandupLaneRef {
  readonly lane: string;
  /** The lane file's folder only: open, closed or cleared. */
  readonly where: 'open' | 'closed' | 'cleared';
}
/** An item that is not done: two lines on the standup screen. */
export interface StandupGoing {
  readonly key: string;
  readonly name: string;
  readonly status: StandupStatus;
  readonly started: string | null;
  readonly age_days: number;
  readonly now: string;
  readonly pr: StandupPr | null;
  readonly lanes: readonly StandupLaneRef[];
  /** The repository of the summary it came from. */
  readonly root: string;
  /** The name of its repository (su_group); '' in a file of an older engine: the name of root's folder counts. */
  readonly repo: string;
  /** Its project in a monorepo (the PR title's scope, else the one plugin or package folder it changes); null: the repository alone. */
  readonly project: string | null;
}
/** One finished change: one line under its day. */
export interface StandupDone {
  readonly key: string;
  readonly name: string;
  readonly pr: StandupPr | null;
  readonly lanes: readonly StandupLaneRef[];
  readonly at: string;
  readonly root: string;
  readonly repo: string;
  readonly project: string | null;
}
export interface StandupDay {
  readonly day: string;
  readonly done: readonly StandupDone[];
}
/** One repository of the standup screen (model/standup-summary.ts standupGroups): its heading, then its Still going, then its days, its items by project. */
export interface StandupGroup {
  readonly repo: string;
  /** Always null: the screen shows no project heading (kept for the view contract). */
  readonly project: string | null;
  /** The heading: the repository. */
  readonly label: string;
  readonly still_going: readonly StandupGoing[];
  readonly days: readonly StandupDay[];
}
/** The counts of the standup archive (view-standup.json archive): entries, days, and the window start of the newest run. */
export interface StandupArchiveCounts {
  readonly entries: number;
  readonly days: number;
  readonly through: string | null;
}
export interface StandupSummary {
  readonly since: string;
  readonly today: string;
  /** The plain summary on top (1 to 3 sentences, written by the engine); absent in a file of an older engine. */
  readonly summary?: string;
  readonly still_going: readonly StandupGoing[];
  readonly days: readonly StandupDay[];
  /** What the standup archive holds (lane.sh standup archive): absent before the first archive run. */
  readonly archive?: StandupArchiveCounts;
  /** The repositories it holds (one summary per lane folder, merged). */
  readonly roots: readonly string[];
}
/** The GitHub facts block of view-repos.json, copied from the facts cache (gh-facts.json); an older engine has it in each view.json entry. */
export interface GhFacts {
  readonly fetched_at: string | null;
  readonly ok_at: string | null;
  readonly stale_since: string | null;
  readonly backoff_until: string | null;
  readonly error: string | null;
}

/** The start condition of a queued lane (view.json .start). */
export interface StartWhen {
  readonly after: string;
  readonly text: string;
  readonly brief: string;
  readonly error: string;
}

/** A live orchestrator (an agent named graph or graph-N), with the session that names it, its pane and tab. */
export interface Orchestrator {
  readonly name: string;
  readonly session: string;
  readonly status: string;
  readonly pane: string;
  readonly tab: string;
  /** Its session's AFK is on (src/afk.sh afk_json): the AFK card shows (model/afk.ts). Missing in an older view: off. */
  readonly afk?: boolean;
  /** Its unseen digest lines for the user (decide.sh, class needs-person; never a NEEDS YOU item): the number on the AFK card. Missing in an older view: 0. */
  readonly digest?: number;
}

/** view-repos.json (engine.sh write_view): the live orchestrators and each repository's closed-keep, with or without lanes. */
export interface RepoFacts {
  readonly orchestrators: readonly Orchestrator[];
  readonly keeps: readonly {readonly root: string; readonly value: string; readonly from: string}[];
  /** The facts cache state of the folder's repository; missing from an older engine: each lane has its copy. */
  readonly gh?: GhFacts;
}

/** The pause of a lane (view.json paused): who set it ('' when not known), its reason, its time, and the lane or pull request it waits for. */
export interface Pause {
  readonly by: string;
  readonly text: string;
  readonly at: string;
  readonly until?: {readonly lane?: string; readonly pr?: string};
}

/** Who moves a merged or done lane on (view.json finish, src/afk.sh finish_owner). */
export interface LaneFinish {
  readonly by: 'engine' | 'user';
  readonly why: string;
}

export interface Lane {
  readonly lane: string;
  readonly repo: string;
  readonly root: string;
  readonly pattern_name: string;
  /** The type as every view shows it: "solo", "custom: <name>"; missing in an older view. */
  readonly pattern?: string;
  /** Why the lane has this type (lane.sh new --why); missing when none is recorded. */
  readonly type_why?: string;
  /** The words of the user that name the type (lane.sh new --words); missing when none. */
  readonly type_words?: string;
  readonly section: Section;
  readonly branch: string;
  readonly idea: string;
  readonly owner: string;
  readonly question: string;
  readonly question_live: boolean;
  readonly questions: readonly Question[];
  readonly attention: readonly string[];
  readonly recent: readonly string[];
  readonly prs: readonly PullRequest[];
  readonly nodes: readonly GraphNode[];
  readonly goal: Goal | null;
  /** The standup timeline (view.json standup); missing in an older view or a CLOSED summary. */
  readonly standup?: Standup;
  readonly state_since: string | null;
  /** Each live ask of an agent (view.json asks[]); missing in an older view. */
  readonly asks?: readonly LiveAsk[];
  /** Each agent that waits for the user in its own pane (view.json blocks[]); missing in an older view. */
  readonly blocks?: readonly Block[];
  /** Each ui-design hub decision an agent of the lane waits on (view.json ui_asks[]): its card id and title,
   * its hub page and when it was asked; missing in an older view. */
  readonly ui_asks?: readonly UiAsk[];
  /** The lane is paused (view.json paused); missing when it is not, or in an older view. */
  readonly paused?: Pause | undefined;
  /** The section without needs (view.json): where the lane goes once nothing waits for the user. */
  readonly base_section?: Section;
  /** Who finishes a merged or done lane (view.json finish); missing in an older view (the lane is then the user's). */
  readonly finish?: LaneFinish | null;
  /** Panel only (model/addressed.ts): "answer sent 12s ago" until the engine agrees. */
  readonly addressedNote?: string;
  readonly closed: string | null;
  /** The id of the lane's last close (view.json close_id; lane.sh close writes it): the CLOSED snapshot hash. */
  readonly close_id?: string;
  /** The id of the lane's epic (view.json epic); missing when it has none, or in an older view. */
  readonly epic?: string;
  /** When the lane was made (view.json created); missing in an older view. */
  readonly created?: string;
  /** The lane's priority: emergency, high, normal or low (view.json priority); missing when none is set, or in an older view. */
  readonly priority?: string;
  /** The open lane whose work this lane redoes (view.json replaces); missing when none, or in an older view. */
  readonly replaces?: string;
  /** The open lanes that replace this one (view.json replaced_by); missing when none, or in an older view. */
  readonly replaced_by?: readonly string[];
  /** The live orchestrators (view.json orchestrators, the same list on every entry); missing in an older view. */
  readonly orchestrators?: readonly Orchestrator[];
  /** The repository's closed-keep, {value: all or N, from}; missing in an older view: all. */
  readonly closed_keep?: {readonly value: string; readonly from: string};
  /** A CLOSED lane read from view-panel.json: its summary only (src/view.sh view_slim); FileSource.want loads the full record. */
  readonly slim?: boolean;
  readonly finished?: boolean;
  readonly manual?: boolean;
  readonly queue?: { readonly place: number; readonly of: number } | null;
  /** A queued lane's start condition (lane.sh new --queued): its condition, as words, its brief, a failed start. */
  readonly start?: StartWhen | null;
  /** The facts cache state for this lane's repository; the panel never calls gh itself. */
  readonly gh?: GhFacts | null;
  /** The stats fields (panel-ux PR 4); each is missing in an older view.json: "n/a: engine too old". */
  readonly stats_window?: StatsWindow;
  /** The runs started in each of the last 12 hours, oldest first, over the whole history. */
  readonly runs_hourly?: readonly number[];
  readonly answer_stats?: AnswerStats;
  readonly entered_today?: readonly Entered[];
  /** The lane flow fields (panel-ux PR 6); each is missing in an older view.json: "n/a: engine too old". */
  readonly flow?: Flow;
  /** The stored lane state (view.json state). */
  readonly state?: string;
  /** A monitor lane's row facts (view.json monitor, src/view.sh); absent for every other lane. */
  readonly monitor?: MonitorFacts;
  /** An ingest lane's row facts (view.json ingest); absent for every other lane. */
  readonly ingest?: IngestFacts;
  /** The ingest lane and item a lane was fed from (view.json ingest_from); absent for every other lane. */
  readonly ingest_from?: {readonly lane: string; readonly id: string};
  /** The session needs linked to the lane that wait while it works (view.json waiting_needs, src/view.sh WAITING_NEEDS_JQ): not under NEEDS YOU until it settles. */
  readonly waiting_needs?: readonly {readonly session: string; readonly id: number; readonly title: string}[];
  /** The lane's lifecycle (view.json lifecycle, model/lifecycle.ts); absent when the lane joined none. */
  readonly lifecycle?: LaneLifecycle;
  /** The line engine.sh why prints, as the engine computed it. */
  readonly why?: string;
  /** The first unmet step on the way to MERGED. kind: "node", a graph node, or "post", a step after the pull request (a node may be named pr); absent from an older engine. */
  readonly next_step?: {readonly station: string; readonly kind?: 'node' | 'post'; readonly waits_for: string} | null;
  /** The lane file's absolute path, for [open lane history]. */
  readonly lane_file?: string;
  /** A failed or running GitHub check does not block the lane's merge (view.json ci_ignored: ignore-ci, or the gate policy). */
  readonly ci_ignored?: boolean;
  /** After how many seconds with no work a problem of the lane is stuck (view.json stuck_after). */
  readonly stuck_after?: number;
  /** The lane's open pull request has a merge conflict with its base (view.json conflict). */
  readonly conflict?: boolean;
  /** The cards of this lane the user dismissed, by what they are about (model/lane-next.ts cardId; ui-asks.sh dismiss-card). */
  readonly dismissed_cards?: readonly string[];
  /** What the merge waits for (merge.sh's last check). */
  readonly waiting_merge?: string;
  /** The newest review summary of the lane (view.json "review", from the reviewer's <report>.summary.json); null or missing: none. */
  readonly review?: ReviewSummary | null;
  /** The observability tab (src/view.sh): the last 200 history lines, oldest first; missing in an older view. */
  readonly audit?: readonly string[];
  /** Every history line of the lane file (view.json history): more than audit.length means older lines are not sent. */
  readonly history_total?: number;
  /** The decide.sh records of the lane (the session files), the last 50 by time; missing in an older view. */
  readonly decisions?: readonly Decision[];
  readonly decisions_total?: number;
  /** The estimated cost and tokens of the lane (view.json "costs", from costs.sh); missing: not collected yet. */
  readonly costs?: LaneCosts;
}

/** Tokens of one sum (costs.sh). */
export interface Tokens {
  readonly input: number;
  readonly output: number;
  readonly cache_read: number;
  readonly cache_write: number;
}

/** One sum of usage lines: its tokens, its estimated cost (US dollars; models without a price add none: unpriced), the messages counted. */
export interface CostSum {
  readonly tokens: Tokens;
  readonly cost: number;
  readonly unpriced: readonly string[];
  readonly messages: number;
}

/** One node run (costs.sh): unknown when its agent's transcript cannot be read (cost null), partial when one of its agents cannot. */
export interface CostRun extends Omit<CostSum, 'cost'> {
  readonly cost: number | null;
  readonly node: string;
  readonly n: number;
  readonly kind: string;
  readonly start: string | null;
  readonly unknown: boolean;
  readonly partial: boolean;
}

/** A graph loop that ran more than once (costs.sh): the retry edge from -> to, how often it fired, the nodes on its path. */
export interface CostLoop {
  readonly from: string;
  readonly to: string;
  readonly fired: number;
  readonly nodes: readonly string[];
}

/** An agent whose usage could not be read, and why. */
export interface CostMissing {
  readonly name: string;
  readonly node: string;
  readonly kind: string;
  readonly why: string;
}

/** The cost cache of a lane (<lane dir>/costs/<lane>.json, schema 1). Every $ is an estimate. */
export interface LaneCosts {
  readonly at: string;
  readonly until: string | null;
  readonly prices: {readonly date: string; readonly source: string};
  readonly runs: readonly CostRun[];
  /** The usage after the last agent run ended, up to DONE (merge, bump, ...); in the total. Zero in an older cache. */
  readonly rest: CostSum;
  /** Each retry edge that fired: fired times, so the loop ran fired + 1 rounds over its nodes. Empty in an older cache. */
  readonly loops: readonly CostLoop[];
  readonly missing: readonly CostMissing[];
  readonly afterDone: {readonly tokens: Tokens; readonly cost: number};
  readonly orchestrator: {readonly sessions: number; readonly lane: CostSum; readonly shared: CostSum; readonly rule: string};
  readonly total: {readonly tokens: Tokens; readonly cost: number; readonly unknown: boolean; readonly unpriced: readonly string[];
    readonly withOrchestrator: {readonly tokens: Tokens; readonly cost: number}};
}

/** One decide.sh record: tier orchestrator (older: 1 or 2) is a decision of the orchestrator; merge, lane-close, auto-record, agent-dispose are the engine's own. */
export interface Decision {
  readonly id: number | null;
  readonly at: string;
  readonly tier: string;
  readonly class: string;
  readonly node: string;
  readonly what: string;
  readonly why: string;
  /** The user's recorded words the decision follows from (decide.sh --source). */
  readonly source: string;
}

/** One finding row of a review summary (references/review-brief.md, "Summary table"). */
export interface ReviewFinding {
  readonly n: number | null;
  readonly severity: string;
  readonly title: string;
}

/** A lane's last review: its node, round, verdict, target, findings and the earlier rounds' verdicts. */
export interface ReviewSummary {
  readonly node: string;
  readonly round: number | null;
  readonly verdict: string;
  readonly pr: string;
  readonly file: string;
  readonly head: string;
  /** The summary's counts per severity (view.sh: its "counts", else counted from all findings); null: count the findings. */
  readonly counts: {readonly critical: number; readonly major: number; readonly minor: number} | null;
  readonly findings: readonly ReviewFinding[];
  readonly earlier: readonly {readonly n: number | null; readonly title: string; readonly verdict: string}[];
}

/** What the orchestrators need from the user (session.sh add --list needs). */
export interface OrchestratorNeed {
  readonly session: string;
  readonly id: number;
  /** A few words for the title line (session.sh add --list needs --title); missing in an old entry. */
  readonly title?: string;
  readonly text: string;
  readonly prompts: readonly string[];
  /** A grouped entry (session.sh add --group: a lane's action items): folded by default, one line per prompt with [send]. */
  readonly group?: boolean;
  /** When it was added, its lane and repository (session.sh add --lane --repo), and the session's orchestrator. */
  readonly at?: string;
  readonly lane?: string;
  readonly repo?: string;
  readonly orchestrator?: string;
  /** The pane of a step of the user that terminal.sh or setup.sh opened (session.sh refuses each other one): [focus] switches Herdr to it. */
  readonly pane?: string;
  /** The prepared terminal it is about (terminal.sh): the user acts in its pane below the chat, so Enter, s and f show that pane, and no orchestrator is asked. */
  readonly terminal?: number;
  /** The files it is about (session.sh add --list needs --file). */
  readonly files?: readonly FileRef[];
  /** A panel alert, not an orchestrator's entry (source/live-source.ts): [why], [fix] and [dismiss] on the card (model/alert-why.ts). */
  readonly alert?: AlertRef;
}

/** An alert and its occurrence: a dismissal hides this occurrence only (source/ui-state.ts). */
export interface AlertRef {
  readonly key: string;
  readonly of: string;
  /** What the fetcher got, for [why] and [fix] (model/alert-why.ts); only the stale GitHub facts have it. */
  readonly detail?: AlertDetail;
}

/** The facts of a GitHub fetch fault (gh/status.json): the raw error texts and the times of the tries. */
export interface AlertDetail {
  readonly error: string;
  readonly firstError?: string;
  readonly kind?: string;
  readonly since?: string;
  readonly nextAt?: string;
  readonly tries?: readonly {readonly at: string; readonly error: string}[];
}

/** A note of the user's (the note skill, session.sh idea): a name and its entries, oldest first. Not a lane. */
export interface UserNote {
  readonly session: string;
  readonly name: string;
  readonly at?: string;
  readonly entries: readonly {readonly text: string; readonly at: string}[];
}

/** A link of a server; check: this one gives the state. */
export interface ServerLink {
  readonly label: string;
  readonly url: string;
  readonly check: boolean;
}

/** A port of a server that is not a web page: nothing opens it, a copy gives host:port; check: this one gives the state. */
export interface ServerPortEntry {
  readonly label: string;
  readonly host: string;
  readonly port: number;
  readonly proto: 'udp' | 'tcp';
  readonly check: boolean;
}

/** A line of a server's test list. cannot: why it cannot be tested here, else null; tick: the version it was tested on, and when. */
export interface ServerItem {
  readonly id: number;
  readonly text: string;
  readonly cannot: string | null;
  readonly tick: {readonly version: string; readonly at: string} | null;
}

export type TerminalState = 'waiting' | 'running' | 'done' | 'failed' | 'declined' | 'lost';
/** A prepared terminal of terminals.json (scripts/terminal.sh, the only writer): one command in its pane below the chat that only the user starts. pane: '' when it has no usable one. */
export interface Terminal {
  readonly id: number;
  readonly title: string;
  readonly lane: string;
  readonly pane: string;
  /** A side pane beside the agent of its lane (terminal.sh side): never restaged. */
  readonly side?: boolean;
  readonly state: TerminalState;
  /** The exit code of the command, once it ended. */
  readonly exit: number | null;
}

/** A server of servers.json (scripts/servers.sh, the only writer). A local one is known by type, id and repo, each other one by type, id and project. type, id, project, repo, worktree and version are as stored, not safe to draw: a command names the server with them (model/servers.ts serverName, serverProject and serverVersion draw them). */
export interface Server {
  readonly type: string;
  readonly id: string;
  readonly project: string;
  readonly repo: string;
  readonly worktree: string;
  readonly lane: string;
  readonly version: string;
  /** Its end time (ISO), or empty. */
  readonly until: string;
  readonly links: readonly ServerLink[];
  /** Absent: it has none. */
  readonly ports?: readonly ServerPortEntry[];
  /** When it was started again (ISO): a result for an earlier start does not count. */
  readonly started?: string;
  readonly items: readonly ServerItem[];
}

/** One check result of servers-state.json: of an address (url), by its port, by HTTP, or by the listening sockets of this computer (socket: url is udp://HOST:PORT or tcp://HOST:PORT). denied: the host waits for servers.sh allow. */
export interface ServerResult {
  readonly how: 'port' | 'http' | 'socket';
  /** The start of the server that it is for (Server.started). */
  readonly started?: string;
  readonly url: string;
  readonly state: 'up' | 'down' | 'unknown';
  readonly why: string;
  readonly at: string;
  readonly denied: boolean;
}

export interface ServersRead {
  readonly servers: readonly Server[];
  readonly results: readonly ServerResult[];
}

/** The top tabs of the panel: the lanes, the epics, the standup. */
export type Screen = 'control' | 'epics' | 'standup';

/** The state of an epic's work, from its open lanes (view.schema.json epicWork); close: every lane is closed. */
export type EpicWork = 'needs' | 'working' | 'landable' | 'queued' | 'quiet' | 'close';

/** The open and queued lanes of a group, by what their work is. */
export interface EpicOpen {
  readonly needs: number;
  readonly working: number;
  readonly landable: number;
  readonly queued: number;
  readonly quiet: number;
}

export interface EpicRepo {
  readonly root: string;
  readonly repo: string;
}

/** A lane as epic.sh show --json names it in its epic. */
export interface EpicLane {
  readonly lane: string;
  readonly place: string;
  readonly work: string;
  readonly section: string;
  readonly root: string;
  readonly repo: string;
}

/** The counts of an epic, or of the lanes with no epic, over every repository (epic.sh show --json). */
export interface EpicGroup {
  readonly id: string;
  readonly name: string;
  readonly work: EpicWork;
  readonly work_text: string;
  readonly total: number;
  readonly closed: number;
  readonly open: EpicOpen;
  readonly repos: readonly EpicRepo[];
  readonly lanes: readonly EpicLane[];
}

/** One epic: its counts and what the user decided. done: the "done when" sentence; initiative: an id, empty when none. */
export interface Epic extends EpicGroup {
  readonly done: string;
  readonly initiative: string;
  readonly state: 'open' | 'parked' | 'closed';
  readonly closed_at: string;
  /** False: an id of a lane that the list of epics does not have. */
  readonly known: boolean;
}

export interface Initiative {
  readonly id: string;
  readonly name: string;
}

/** The output of epic.sh show --json, as far as the panel reads it. The lists are in the order of the user. */
export interface EpicsShow {
  readonly warning: string;
  readonly missing: readonly string[];
  /** The short names of the repositories that the user set (session.sh setting pr-abbrev), by repository name: model/pr-abbrev.ts. */
  readonly pr_abbrevs?: Readonly<Record<string, string>>;
  readonly initiatives: readonly Initiative[];
  readonly epics: readonly Epic[];
  readonly none: EpicGroup;
}

/** The panel's last read of the epics (source/epics-source.ts): data null until the first good one; error: why the last read failed, else empty. */
export interface EpicsRead {
  readonly data: EpicsShow | null;
  readonly error: string;
}

/** One read of every repository's view.json, plus the session needs. */
export interface ViewSnapshot {
  readonly lanes: readonly Lane[];
  readonly needs: readonly OrchestratorNeed[];
  /** The user's notes of every session file (`ideas`): the NOTES group, after CLOSED. */
  readonly notes?: readonly UserNote[];
  /** The prepared terminals: the TERMINALS group, before SERVERS; missing: the source gives none. */
  readonly terminals?: readonly Terminal[];
  /** The servers and their check results: the SERVERS group, before NOTES; missing: the source gives none. */
  readonly servers?: ServersRead;
  /** When the engine wrote the newest view.json (ISO time). */
  readonly writtenAt: string;
  /** Mocked "now", so the fixture's durations stay stable in captures. */
  readonly now: string;
  /** Files that could not be read or parsed; their last good lanes stay. */
  readonly problems?: readonly string[];
  /** The newest view_version this panel does not know, while a view.json has one (its line is in `problems`). */
  readonly viewNewer?: number;
  /** "GitHub facts stale since ..." while the facts fetcher is stale, else empty or missing. */
  readonly ghStale?: string;
  /** The repository facts of every lane folder (view-repos.json); missing from an older engine: the lanes' copies. */
  readonly repos?: RepoFacts;
  /** The standup summary of every lane folder (view-standup.json, merged); undefined: no folder has it yet (an older engine). */
  readonly standup?: StandupSummary;
  /** Why the engine could not build the standup summary (view-standup.error), else missing. */
  readonly standupError?: string;
  /** The epics; missing when nothing gives them (an older engine, no file of the epics yet). */
  readonly epics?: EpicsRead;
}

/** One stage of a lane's lifecycle (view.json lifecycle.stages). */
export interface LifecycleStage {
  readonly id: string;
  readonly on: string;
  readonly by: 'plugin' | 'me';
  readonly status: string | null;
  readonly manual: boolean;
  readonly lane: 'done' | 'closed' | null;
  readonly done: boolean;
  /** When the lane entered it, and who moved it (plugin, me, catch-up). */
  readonly at: string | null;
  readonly who: string | null;
}

/** A lane's lifecycle (view.json lifecycle, references/lifecycle.md). */
export interface LaneLifecycle {
  readonly name: string;
  readonly file: string | null;
  readonly items: readonly string[];
  readonly stage: string | null;
  readonly status: string | null;
  readonly lane: 'done' | 'closed' | null;
  /** When the lane entered its stage: a stage may take days. */
  readonly since: string | null;
  readonly stages: readonly LifecycleStage[];
  readonly next: {readonly id: string; readonly on: string; readonly by: 'plugin' | 'me'; readonly status: string | null} | null;
  readonly problem: {readonly stage: string; readonly at: string | null} | null;
  readonly deploy_window: string | null;
}
