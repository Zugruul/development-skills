// Mocked data shaped like view.json: open lanes in every section, two that need
// the user, an orchestrator need, closed lanes, pull requests in every state.
// Names and URLs are made up; nothing here comes from a real lane.

import type {CostRun, GraphNode, Lane, PullRequest, Tokens, ViewSnapshot} from './types.js';

const NOW = '2026-11-30T21:50:00Z';
const REPO_A = '/work/example-app';
const REPO_B = '/work/example-lib';

function node(name: string, status: GraphNode['status'], extra: Partial<GraphNode> = {}): GraphNode {
  return withRuns({
    node: name,
    status,
    result: status === 'done' ? 'pass' : '',
    retries: 0,
    needs: [],
    when: '',
    retry: null,
    agent: '',
    live: '',
    ref: '',
    human: null,
    gate: null,
    progress: '',
    started_at: null,
    ended_at: null,
    ...extra,
  });
}

/** The engine's runs of a mock node (view.json nodes[].runs): its last run, from its times, unless the node gives its own. */
function withRuns(n: GraphNode): GraphNode {
  if (n.runs) return n;
  const result = n.status === 'running' || n.status === 'blocked' ? 'running' : n.status === 'done' ? n.result || 'done' : n.status;
  const runs = n.started_at ? [{s: n.started_at, e: n.ended_at ?? null, result}] : [];
  return {...n, runs, runs_total: runs.length};
}

/** The stats fields of view.json (src/view.sh) for a mock lane: the day of NOW, in UTC. */
const STATS: Partial<Lane> = {
  stats_window: {day_start: Date.parse('2026-11-30T00:00:00Z') / 1000, hour_start: Date.parse('2026-11-30T21:00:00Z') / 1000, hours: 12},
  runs_hourly: [0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 1, 1],
  answer_stats: {answered_user: 1, answered_afk: 0, answered_unknown: 0, withdrawn: 0, wait_s_user: [420]},
  entered_today: [],
};

function pr(number: number, extra: Partial<PullRequest> = {}): PullRequest {
  return {
    number,
    url: `https://github.com/example/app/pull/${number}`,
    state: 'OPEN',
    isDraft: false,
    reviewDecision: '',
    mergedAt: null,
    checks: null,
    ...extra,
  };
}

function lane(name: string, section: Lane['section'], extra: Partial<Lane> = {}): Lane {
  return {
    lane: name,
    repo: REPO_A,
    root: REPO_A,
    pattern_name: 'pair',
    section,
    branch: `feat/${name}`,
    idea: `Mock idea for ${name}.`,
    owner: 'graph',
    question: '',
    question_live: false,
    questions: [],
    attention: [],
    recent: [],
    prs: [],
    nodes: [],
    goal: null,
    state_since: '2026-11-30T20:10:00Z',
    closed: null,
    gh: {fetched_at: '2026-11-30T21:47:00Z', ok_at: '2026-11-30T21:47:00Z', stale_since: null, backoff_until: null, error: null},
    ...STATS,
    ...extra,
  };
}

/** The standard chain impl → tests → review → land, with times. */
function pairChain(at: 'impl' | 'tests' | 'review' | 'land' | 'all'): GraphNode[] {
  const order = ['impl', 'tests', 'review', 'land'] as const;
  const idx = at === 'all' ? order.length : order.indexOf(at);
  const t = (h: number, m: number): string => `2026-11-30T${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:00Z`;
  return order.map((n, i) => {
    const needs = i === 0 ? [] : [order[i - 1] as string];
    if (i < idx) return node(n, 'done', {needs, started_at: t(18 + i, 0), ended_at: t(18 + i, 40)});
    if (i === idx) return node(n, 'running', {needs, started_at: t(21, 5), agent: `claude-x-${n}`, live: 'working'});
    return node(n, 'waiting', {needs});
  });
}

/** The lane flow fields of the rate-limit lane (view.json, src/view.sh): made up, shaped like the engine's. */
const noTokens: Tokens = {input: 0, output: 0, cache_read: 0, cache_write: 0};

/** A made-up node run of the costs sub-tab: most tokens are cache reads, as in a real agent. */
function costRun(node: string, n: number, cost: number, all: number): CostRun {
  return {node, n, kind: 'claude', start: null, cost, unknown: false, partial: false, unpriced: [], messages: Math.round(all / 20_000),
    tokens: {input: Math.round(all * 0.001), output: Math.round(all * 0.03), cache_read: Math.round(all * 0.92), cache_write: Math.round(all * 0.049)}};
}

function flowOf820(): Partial<Lane> {
  const url = 'https://github.com/example/app/pull/820';
  return {
    state: 'working',
    why: 'rate-limit: working since 2026-11-30T20:10:00Z; tests runs; before the merge: tests, review, land',
    next_step: {station: 'review', waits_for: 'tests to pass'},
    lane_file: '/work/example-app/.git/herdr-graph/lanes/rate-limit.yaml',
    flow: {
      states: [{state: 'working', since: '2026-11-30T18:00:00Z', until: '2026-11-30T19:50:00Z'}, {state: 'reviewing', since: '2026-11-30T19:50:00Z', until: '2026-11-30T20:10:00Z'},
        {state: 'working', since: '2026-11-30T20:10:00Z', until: null}],
      states_total: 3,
      post: {
        pr: {number: 820, url, draft: true, state: 'OPEN', opened_at: '2026-11-30T19:45:00Z', merged_at: null},
        error: null, events: [], events_total: 0,
        checks: [
          {name: 'lint', state: 'COMPLETED', conclusion: 'SUCCESS', url: `${url}/checks/1`, started_at: '2026-11-30T21:05:00Z', completed_at: '2026-11-30T21:05:41Z', created_at: null},
          {name: 'shellcheck', state: 'COMPLETED', conclusion: 'FAILURE', url: `${url}/checks/2`, started_at: '2026-11-30T21:05:00Z', completed_at: '2026-11-30T21:12:00Z', created_at: null},
        ],
        checks_total: 2,
        reviews: {decision: 'REVIEW_REQUIRED', by: [], reviewers_total: 0, reviews_fetched: 0, reviews_total: 0},
        threads: {unresolved: 0, total: 0, fetched: 0},
        ready: {draft: true, waits: 'user'}, queue: null, bump: {state: 'pending', level: 'minor'}, merge: {auto: false, waits: 'not checked yet (merge.sh check)'},
      },
    },
  };
}

export const FIXTURE: ViewSnapshot = {
  now: NOW,
  writtenAt: '2026-11-30T21:49:52Z',
  needs: [
    {
      session: 'graph',
      id: 1,
      text: 'Reload the plugins so the new version runs',
      prompts: ['/reload-plugins'],
    },
  ],
  lanes: [
    lane('checkout-retry', 'needs', {
      pattern_name: 'pair',
      question:
        'The payment gateway returns 409 on a retried capture. Retry with the same idempotency key (safe, slower), or fail the order and let the user retry (fast, more support tickets)?',
      question_live: true,
      questions: [{id: 1, node: 'impl', kind: 'decision', asked_at: '2026-11-30T21:31:00Z'}],
      attention: ['question waits 19m'],
      nodes: [
        node('impl', 'blocked', {started_at: '2026-11-30T20:12:00Z', agent: 'claude-checkout-retry-impl', live: 'blocked', human: 'Retry or fail?'}),
        node('tests', 'waiting', {needs: ['impl'], retry: {to: 'impl', on: 'fail'}}),
        node('review', 'waiting', {needs: ['tests'], when: 'pass', retry: {to: 'impl', on: 'changes'}}),
      ],
      goal: {state: 'current', node: 'impl', text: 'Captures survive a gateway 409 without a double charge'},
      prs: [pr(812, {isDraft: true, checks: 'pending', merge_status: 'draft'})],
      recent: [
        '2026-11-30T20:12:00Z impl started',
        '2026-11-30T21:31:00Z question: retry or fail on 409',
      ],
    }),
    lane('flaky-login-test', 'needs', {
      pattern_name: 'solo',
      repo: REPO_B,
      root: REPO_B,
      question: 'stuck in working 120 min: the agent stopped without a RESULT line',
      attention: ['stuck: 0 rounds, 2h 3m in flight', '‼ needs manual intervention: awaiting-user unhandled after two reminders'],
      manual: true,
      nodes: [node('impl', 'running', {started_at: '2026-11-30T19:47:00Z', agent: 'codex-flaky-login', live: 'idle'})],
      goal: {state: 'current', node: 'impl', text: 'The login test passes 50 runs in a row'},
    }),
    lane('dark-mode-tokens', 'paused', {
      pattern_name: 'pair',
      nodes: pairChain('tests').map((n) => (n.status === 'running' ? {...n, status: 'waiting', agent: '', live: ''} : n)),
      attention: ['paused by the user 2026-11-30 19:02'],
    }),
    lane('search-index', 'planning', {
      pattern_name: 'investigate',
      nodes: [node('plan', 'running', {started_at: '2026-11-30T21:20:00Z', agent: 'claude-search-plan', live: 'working', progress: 'reading 14 files'})],
      goal: {state: 'current', node: 'plan', text: 'A plan to cut index build time by half'},
    }),
    lane('rate-limit', 'working', {
      pattern_name: 'pair',
      nodes: pairChain('tests').map((n) =>
        n.node === 'tests' ? {...n, role: 'gate', retry: {to: 'impl', on: 'fail'}, retries: 0, loops: [{to: 'impl', on: 'fail', taken: 1, last_at: '2026-11-30T20:10:00Z', pending: false, stopped: null}],
          gate: {ok: 212, fail: 3, elapsedS: 2700, finished: false, exit: null, last: 'test api::limits ... ok',
          failedNames: ['api::burst', 'api::refill', 'api::headers'], busy: false}, agent: '', live: ''}
        : n.node === 'review' ? {...n, role: 'reviewer', retry: {to: 'impl', on: 'changes'}, loops: [{to: 'impl', on: 'changes', taken: 0, last_at: null, pending: false, stopped: null}]}
        : {...n, role: n.node === 'impl' ? 'implementer' : '', retries: n.node === 'impl' ? 1 : 0, loops: []},
      ),
      prs: [pr(820, {isDraft: true, checks: 'fail', merge_status: 'draft'}), pr(818, {state: 'MERGED', merge_status: 'merged', mergedAt: '2026-11-29T10:00:00Z', checks: 'pass'})],
      goal: {state: 'current', node: 'tests', text: 'The gate passes with the new limiter on'},
      // the lane flow (panel-ux PR 6): one recorded retry of the gate, the PR's checks and reviews
      ...flowOf820(),
      recent: ['2026-11-30T21:05:00Z tests started', '2026-11-30T21:40:00Z tests: 3 failing in api'],
      // the observability tab's audit (view.json audit, history, decisions): made up, shaped like the engine's
      audit: [
        '2026-11-30T18:00:00Z state queued -> working: start condition holds',
        '2026-11-30T18:00:00Z impl running tab t1',
        '2026-11-30T18:40:00Z impl done pass',
        '2026-11-30T19:00:00Z tests running',
        '2026-11-30T19:40:00Z tests failed, retry impl 1/3',
        '2026-11-30T19:45:00Z question 1 put to the user',
        '2026-11-30T19:48:00Z answer by user: keep the limiter per user',
        '2026-11-30T19:50:00Z state working -> reviewing: every node finished',
        '2026-11-30T20:10:00Z state reviewing -> working: retry',
        '2026-11-30T21:05:00Z tests started',
        '2026-11-30T21:40:00Z tests: 3 failing in api',
      ],
      history_total: 14,
      decisions: [{id: 3, at: '2026-11-30T20:10:00Z', tier: '1', class: 'retry', node: 'tests', what: 'retry impl after the gate failed', why: 'a gate failure is tier 1', source: ''}],
      decisions_total: 1,
      // the observability tab's costs (view.json costs, from costs.sh): made up; a review run whose transcript was not read
      costs: {
        at: '2026-11-30T21:40:00Z', until: null, prices: {date: '2026-11-03', source: 'https://platform.claude.com/docs/en/about-claude/pricing'},
        runs: [
          costRun('impl', 1, 3.1, 1_200_000), costRun('tests', 1, 0.4, 150_000), costRun('impl', 2, 4.25, 1_900_000),
          {...costRun('review', 1, 0, 0), kind: 'opencode', cost: null, unknown: true, messages: 0},
        ],
        rest: {tokens: {...noTokens, output: 2000, cache_read: 60_000}, cost: 0.12, unpriced: [], messages: 3},
        loops: [{from: 'tests', to: 'impl', fired: 1, nodes: ['impl', 'tests']}],
        missing: [{name: 'opencode-rate-limit-review', node: 'review', kind: 'opencode', why: 'OpenCode storage is not read'}],
        afterDone: {tokens: noTokens, cost: 0},
        orchestrator: {sessions: 1, lane: {tokens: {...noTokens, input: 40_000, cache_read: 900_000}, cost: 0.62, unpriced: [], messages: 14},
          shared: {tokens: {...noTokens, cache_read: 3_000_000}, cost: 1.8, unpriced: [], messages: 60}, rule: ''},
        total: {tokens: {input: 3000, output: 92_000, cache_read: 3_060_000, cache_write: 157_000}, cost: 7.87, unknown: true, unpriced: [],
          withOrchestrator: {tokens: {input: 43_000, output: 92_000, cache_read: 3_960_000, cache_write: 157_000}, cost: 8.49}},
      },
    }),
    lane('cache-headers', 'working', {
      pattern_name: 'solo',
      repo: REPO_B,
      root: REPO_B,
      nodes: [node('impl', 'running', {started_at: '2026-11-30T21:38:00Z', agent: 'opencode-cache', live: 'working'})],
      queue: {place: 2, of: 3},
    }),
    lane('review-pr-790', 'reviewing', {
      pattern_name: 'review',
      branch: 'look/pr-790',
      nodes: pairChain('review'),
      prs: [pr(790, {reviewDecision: 'REVIEW_REQUIRED', checks: 'pass', merge_status: 'blocked'})],
    }),
    lane('i18n-dates', 'landable', {
      pattern_name: 'pair',
      nodes: pairChain('land').map((n) => (n.node === 'land' ? {...n, status: 'waiting', agent: '', live: ''} : n)),
      prs: [pr(801, {reviewDecision: 'APPROVED', checks: 'pass', merge_status: 'ready'})],
      attention: ['auto-merge off: waits for you'],
    }),
    lane('upload-limits', 'merged', {
      nodes: pairChain('all'),
      prs: [pr(795, {state: 'MERGED', merge_status: 'merged', mergedAt: '2026-11-30T17:00:00Z', reviewDecision: 'APPROVED', checks: 'pass'})],
    }),
    lane('sync-timeouts', 'done', {
      pattern_name: 'investigate',
      finished: true,
      nodes: [node('investigate', 'done', {ref: 'reports/sync-timeouts.md', started_at: '2026-11-30T15:00:00Z', ended_at: '2026-11-30T15:48:00Z'})],
    }),
    ...['old-a', 'old-b', 'review-pr-700', 'old-c', 'old-d', 'old-e', 'old-f'].map((n, i) =>
      lane(n, 'closed', {
        pattern_name: n.startsWith('review') ? 'review' : 'pair',
        closed: `2026-11-${String(29 - i).padStart(2, '0')}T10:00:00Z`,
        nodes: pairChain('all'),
        prs: [pr(700 + i, {state: i === 3 ? 'CLOSED' : 'MERGED', mergedAt: i === 3 ? null : '2026-11-28T10:00:00Z'})],
      }),
    ),
  ],
};

/** A big fixture for timing: n copies of the open lanes, renamed. */
export function bigFixture(copies: number): ViewSnapshot {
  const lanes: Lane[] = [];
  for (let c = 0; c < copies; c += 1) {
    for (const l of FIXTURE.lanes) lanes.push({...l, lane: `${l.lane}-${c}`});
  }
  return {...FIXTURE, lanes};
}
