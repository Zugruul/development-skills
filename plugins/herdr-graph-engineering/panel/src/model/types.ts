// The data contract with the engine: one entry of <lane folder>/view.json, as
// engine.sh write_view gives it (src/view.sh view_build). Only the fields the
// panel reads are typed; the engine may add more, and the panel ignores them.

/** The engine's shown state of a lane (src/state.sh), in display order. */
export type Section =
  | 'needs'
  | 'paused'
  | 'planning'
  | 'working'
  | 'reviewing'
  | 'landable'
  | 'queued'
  | 'merged'
  | 'done'
  | 'closed';

export type NodeStatus = 'waiting' | 'running' | 'done' | 'failed' | 'blocked' | 'skipped';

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
  readonly ref: string;
  readonly human: string | null;
  readonly gate: GateView | null;
  readonly progress: string;
  /** When the node's last run started and ended (view.json, from the lane history); null when unknown. */
  readonly started_at?: string | null;
  readonly ended_at?: string | null;
  /** The last 10 runs, newest first (view.json, for the time view bars only); missing in an older view. */
  readonly runs?: readonly Run[];
  /** Every run in the lane history (the engine counts it); more than runs.length: "+n earlier runs". */
  readonly runs_total?: number;
}

/** One run of a node: a "<node> running" history line and the end line after it (src/view.sh). */
export interface Run {
  readonly s: string | null;
  readonly e: string | null;
  /** pass, fail, changes, done, failed, skipped, running, or unknown (no end recorded). */
  readonly result: string;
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
}

export interface PullRequest {
  readonly number: number;
  readonly url: string;
  readonly state: PrState;
  readonly isDraft: boolean;
  readonly reviewDecision: '' | 'APPROVED' | 'CHANGES_REQUESTED' | 'REVIEW_REQUIRED';
  readonly mergedAt: string | null;
  /** The mock's CI roll-up, or the facts cache's list of checks. */
  readonly checks?: 'pass' | 'fail' | 'pending' | readonly Check[] | null;
  readonly error?: string;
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
}

/** A live ask of an agent (its screen or its Stop hook): a reason of its own, beside the recorded questions. */
export interface LiveAsk {
  readonly node: string;
  readonly agent: string;
  readonly text: string;
  /** The ask's generation (src/view.sh: a hash of its text, the agent's run and its Herdr state seq):
   * a new ask of the same agent has a new one. An older view.json has none (model/requests.ts askGen). */
  readonly gen?: string;
}

export interface Goal {
  readonly state: 'current' | 'last';
  readonly node: string;
  readonly text: string;
}

/** The GitHub facts block of a view.json entry, copied from the facts cache (gh-facts.json). */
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

export interface Lane {
  readonly lane: string;
  readonly repo: string;
  readonly root: string;
  readonly pattern_name: string;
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
  readonly state_since: string | null;
  /** Each live ask of an agent (view.json asks[]); missing in an older view. */
  readonly asks?: readonly LiveAsk[];
  /** The section without needs (view.json): where the lane goes once nothing waits for the user. */
  readonly base_section?: Section;
  /** Panel only (model/addressed.ts): "answer sent 12s ago" until the engine agrees. */
  readonly addressedNote?: string;
  readonly closed: string | null;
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
  /** The newest review summary of the lane (view.json "review", from the reviewer's <report>.summary.json); null or missing: none. */
  readonly review?: ReviewSummary | null;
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
}

/** One read of every repository's view.json, plus the session needs. */
export interface ViewSnapshot {
  readonly lanes: readonly Lane[];
  readonly needs: readonly OrchestratorNeed[];
  /** When the engine wrote the newest view.json (ISO time). */
  readonly writtenAt: string;
  /** Mocked "now", so the fixture's durations stay stable in captures. */
  readonly now: string;
  /** Files that could not be read or parsed; their last good lanes stay. */
  readonly problems?: readonly string[];
  /** "GitHub facts stale since ..." while the facts fetcher is stale, else empty or missing. */
  readonly ghStale?: string;
}
