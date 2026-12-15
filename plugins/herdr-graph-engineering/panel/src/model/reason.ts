// The Reason of the next move card: why a move needs the user, in at most 3 short sentences (what happened,
// what it waits for, who must act), and the files it may link to. The engine's own lines (src/view.sh,
// "attention") become plain words here: no path, agent name, commit id or engine word. A question keeps its
// own words. A cause the data does not hold is never made up; the full text stays in the detail view. Pure.
// Data module (panel/module-kinds.txt): it imports only data modules.

import {cleanText} from './clean.js';
import {failingTag} from './derive.js';
import {prFailing, type Move} from './next-move.js';
import {reportFiles} from './targets.js';
import type {Lane} from './types.js';
import {platform} from '../platform/index.js';

export interface Reason {
  readonly text: string;
  /** The files or folders the reason is about, the best one first: the card links the first one that exists. */
  readonly refs: readonly string[];
  /** The link's words for a file; a folder is always "open folder". */
  readonly label: 'open report' | 'open plan' | 'open file';
}

/** A reference that exists (source/reason-links.ts): its file URL ('' when only open-files.sh may open it), and whether it is a folder. */
export interface ReasonLink {
  readonly url: string;
  readonly folder: boolean;
}

// a path in a text: /a/b, ~/a/b, ./a/b, C:\a\b, or a relative one with a file extension (docs/plan.md);
// never a part of a URL, a slash command (/reload-plugins) or "and/or"
const PATH = /(?<![\w:/.~\\-])(?:(?:~|\.{1,2})?\/(?:[^\s/"'`()<>,;]+\/)+[^\s/"'`()<>,;]*|[A-Za-z]:[\\/][^\s"'`()<>,;]+|(?:[\w.@-]+\/)+[\w.@-]+\.[A-Za-z]\w{0,4}\b)/g;
const END = /[.:!?]+$/;
const ACT_ORCH = 'The orchestrator must act. You do not need to do anything.';

const baseName = (path: string): string => path.split(/[\\/]/).filter(Boolean).at(-1) ?? '';

/** A text in its own words, on one line: each path only by its file name, no "NEED DECISION:" mark. */
function ownWords(text: string): string {
  return cleanText(text.split('\n')[0] ?? '').replace(/^\s*NEED [A-Z ]+:\s*/, '')
    .replace(PATH, (p) => baseName(p.replace(END, '')) + (END.exec(p)?.[0] ?? '')).replace(/\s+/g, ' ').trim();
}

/** The first `n` sentences of a text. */
function sentences(text: string, n: number): string[] {
  return text.split(/(?<=[.!?])\s+(?=[A-Z"'`])/).filter(Boolean).slice(0, n);
}

/** A sentence with its end mark. */
const ended = (s: string): string => (!s || /[.!?…]$/.test(s) ? s : `${s}.`);

/** Whether a whole text is only a path (it may hold spaces when it is absolute). */
const onlyPath = (s: string): boolean => /^(\/|[A-Za-z]:[\\/])[^?]*\.\w{1,5}$/.test(s) || s.replace(PATH, '') === '';

/** A reference as an absolute path, or null: a relative one belongs to `root`. Never a URL, a commit id or a network path. */
function asPath(ref: string, root: string): string | null {
  const p = ref.trim();
  if (/^[A-Za-z]:[\\/]/.test(p) || /^\/(?!\/)/.test(p)) return p;
  if (!root || !/[/.]/.test(p) || /[\s\\]|^~|^\/|^[a-z][a-z0-9+.-]*:/i.test(p)) return null;
  return platform().pathJoin(root, p);
}

/** The paths a text names, then the given references, as absolute paths, once each. */
function refsOf(root: string, text: string, ...more: readonly (string | undefined)[]): string[] {
  const named = (text.match(PATH) ?? []).map((p) => p.replace(END, ''));
  return [...new Set([...more, ...named].flatMap((r) => (r ? asPath(r, root) ?? [] : [])))];
}

const reportsOf = (lane: Lane, node: string): string[] => reportFiles(lane).filter((f) => f.node === node).map((f) => f.path);

interface Cause {
  /** The most important cause has the lowest rank. */
  readonly rank: number;
  readonly says: string;
  readonly act: string;
  readonly refs?: readonly string[];
}

const ENDED: Readonly<Record<string, string>> = {pass: 'passed', fail: 'failed', changes: 'asked for changes'};
const unrecorded = (node: string, result: string): string => `The ${node} step ${ENDED[result] ?? 'finished'}, but its result is not recorded yet.`;

/** What a "needs manual intervention" item says ("review-post finished-pass", "pr-conflicts"), in plain words. */
function manualSays(what: string): string {
  const [, node = '', code = ''] = /^(?:(\S+) )?(\S+)$/.exec(what) ?? [];
  const step = node ? `The ${node} step` : 'A step';
  const done = /^finished-(\w+)$/.exec(code);
  if (done) return node ? unrecorded(node, done[1] ?? '') : 'A step finished, but its result is not recorded yet.';
  if (['awaiting-user', 'ask-user', 'question'].includes(code)) return node ? `${step} has a question that is not answered.` : 'A question is not answered.';
  if (code === 'ask-plan') return 'A plan waits for an approval.';
  if (code === 'blocked') return `${step} is blocked.`;
  if (code === 'gone') return `${step} has no running agent.`;
  if (code === 'agent-failed') return `The agent of ${node ? `the ${node} step` : 'a step'} failed.`;
  if (code === 'pr-conflicts') return 'The pull request has merge conflicts.';
  if (code === 'held') return 'The pull request is merged, but follow-up work is open.';
  return node ? `${step} has an event that nobody handled.` : 'An event of this lane was not handled.';
}

/** The cause an engine line gives (src/view.sh, "attention"), or null for a line that is only a note. */
function causeOf(lane: Lane, line: string): Cause | null {
  let m: RegExpExecArray | null;
  if ((m = /^(\S+) finished: (\w+) (.*) \([^()]*\); check and record$/.exec(line))) {
    return {rank: 1, says: unrecorded(m[1] ?? '', m[2] ?? ''), act: 'The orchestrator must check it.', refs: [...refsOf(lane.root, '', m[3]), ...reportsOf(lane, m[1] ?? '')]};
  }
  if ((m = /^(\S+): .* is blocked, waiting for (approval|an answer)/.exec(line))) {
    return {rank: 0, says: `The ${m[1]} step waits for ${m[2] === 'approval' ? 'an approval' : 'an answer'} on its agent's screen.`, act: 'You must open the agent and answer it.'};
  }
  if ((m = /^(\S+): .* failed: (.*)$/.exec(line))) return {rank: 2, says: `The agent of the ${m[1]} step failed.`, act: 'The orchestrator must check it.', refs: refsOf(lane.root, m[2] ?? '')};
  if ((m = /^(\S+): agent .* is gone$/.exec(line))) return {rank: 2, says: `The ${m[1]} step has no running agent.`, act: 'The orchestrator must check it.'};
  if ((m = /^(\S+): .* stopped without a RESULT line$/.exec(line))) return {rank: 2, says: `The agent of the ${m[1]} step stopped and gave no result.`, act: 'The orchestrator must check it.'};
  if ((m = /^(\S+) finished EXIT=(\d+) but was never recorded/.exec(line))) return {rank: 1, says: unrecorded(m[1] ?? '', m[2] === '0' ? 'pass' : 'fail'), act: 'The orchestrator must check it.'};
  if ((m = /^(\S+): gate process .* is gone/.exec(line))) return {rank: 2, says: `The ${m[1]} check stopped and gave no result.`, act: 'The orchestrator must check it.'};
  if ((m = /^(\S+): no gate output for (.*?)(?: \(last: .*)?$/.exec(line))) return {rank: 3, says: `The ${m[1]} check gave no output for ${m[2]}.`, act: 'The orchestrator must check it.'};
  if (line.startsWith('stuck: ')) return stuckCause(lane, line);
  if (/^PR #\d+ conflicts with /.test(line)) return {rank: 5, says: 'The pull request has merge conflicts.', act: 'The branch needs a merge from its base.'};
  if ((m = /^PR #\d+ merged, follow-up: (.*)$/.exec(line))) return {rank: 5, says: `The pull request is merged, but follow-up work is open: ${ended(sentences(ownWords(m[1] ?? ''), 1)[0] ?? '')}`, act: ''};
  return null;
}

/** "stuck: 9 rounds, 86h 16m in flight; last cause: review done changes ...; do: ...", in plain words. */
function stuckCause(lane: Lane, line: string): Cause {
  const rounds = Number(/^stuck: (\d+) round/.exec(line)?.[1] ?? 0);
  const age = /^stuck: \d+ rounds?, (.+?) in flight/.exec(line)?.[1];
  const cause = /; last cause: (.*?)(?=; waits on: |; do: |$)/.exec(line)?.[1] ?? '';
  const changes = /^(\S+) done changes\b/.exec(cause)?.[1];
  const failed = /^(\S+) failed\b/.exec(cause)?.[1];
  const last = changes ? `: the ${changes} step asked for changes` : failed ? `: the ${failed} step failed` : '';
  const says = rounds > 0 ? `The work went back ${rounds} time${rounds === 1 ? '' : 's'} and is not finished${last}.` : `The work is not finished${age ? ` after ${age}` : ''}${last}.`;
  return {rank: 4, says, act: 'The orchestrator must check it.', refs: [...refsOf(lane.root, cause), ...reportsOf(lane, changes ?? failed ?? '')]};
}

/** A NEEDS YOU lane with no open request: its own question line, else its most important cause and who must act. */
function laneReasonOf(lane: Lane): Reason {
  if (lane.question) return {text: ownWords(lane.question), refs: refsOf(lane.root, lane.question), label: 'open file'};
  const manual = lane.attention.map((a) => /needs manual intervention: (.*) unhandled after two reminders; (the orchestrator|you) acts?$/.exec(a)).find((x) => x !== null);
  const causes = lane.attention.flatMap((a) => causeOf(lane, a) ?? []).sort((a, b) => a.rank - b.rank);
  const what = (manual?.[1] ?? '').split(', ')[0] ?? '';
  const top: Cause | undefined = causes[0] ?? (manual ? {rank: 9, says: manualSays(what), act: '', refs: reportsOf(lane, what.split(' ')[0] ?? '')} : undefined);
  if (top) {
    const act = top.rank === 0 ? top.act : manual ? (manual[2] === 'you' ? 'You must act.' : top.act.startsWith('The orchestrator') ? `${top.act} You do not need to do anything.` : ACT_ORCH) : top.act;
    return {text: [top.says, act].filter(Boolean).join(' '), refs: top.refs ?? [], label: 'open report'};
  }
  const blocked = lane.nodes.find((n) => n.status === 'blocked');
  if (blocked) return {text: `The ${blocked.node} step is blocked. It waits for you.`, refs: reportsOf(lane, blocked.node), label: 'open report'};
  return {text: 'This lane needs you, but no cause is recorded. Open the lane to see its state.', refs: [], label: 'open report'};
}

function failedReason(lane: Lane): Reason {
  const nodes = lane.nodes.filter((n) => n.status === 'failed').map((n) => n.node);
  if (failingTag(lane, 999)) {
    const says = nodes.length === 1 ? `The ${nodes[0]} step failed.` : `${nodes.length} steps failed: ${nodes.join(', ')}.`;
    return {text: `${says} It waits for a retry or your answer.`, refs: nodes.flatMap((n) => reportsOf(lane, n)), label: 'open report'};
  }
  const pr = lane.prs.find(prFailing);
  return {text: `${pr ? `Pull request #${pr.number} has failed checks.` : 'The lane failed.'} It waits for a fix or a new run.`, refs: [], label: 'open report'};
}

/** What a landable lane waits for, from the engine's next step (src/state.sh next_step_of). */
function landableText(lane: Lane): string {
  const step = lane.next_step;
  const waits = step?.waits_for || lane.waiting_merge || '';
  const done = 'The work is finished.';
  if (waits === 'you: auto-merge is off') return `${done} Auto-merge is off. You must approve the merge.`;
  if (waits === 'you: mark it ready') return `${done} Its pull request is a draft. You must mark it ready.`;
  if (waits === 'the engine marks it ready') return `${done} Its pull request is a draft. The engine marks it ready.`;
  if (waits === 'changes requested') return `${done} A reviewer asked for changes on the pull request.`;
  if (step?.station === 'ci') return `${done} The CI checks did not all pass: ${ended(ownWords(waits))}`;
  if (step?.station === 'queue') return `${done} It waits in the merge queue, at ${ended(waits)}`;
  if (step?.station === 'done') return `${done} The lane ends at its pull request or report.`;
  return waits ? `${done} It waits for this: ${ended(sentences(ownWords(waits), 1)[0] ?? '')}` : `${done} It is ready to merge.`;
}

/** A merged or done lane: what is left, and why the engine does not finish it (src/afk.sh finish_owner). */
function finishedReason(lane: Lane): string {
  const merged = lane.section === 'merged';
  const items = lane.attention.map((a) => /^(\d+) action items? open$/.exec(a)?.[1]).find(Boolean);
  const says = merged ? 'The pull request is merged, but the lane is not marked done.'
    : items ? `The work is done, but ${items} action item${items === '1' ? ' is' : 's are'} open.` : 'The work is done, but the lane is not closed.';
  const why = lane.finish?.by === 'user' ? lane.finish.why : '';
  const stop = /, but (.*)$/.exec(why)?.[1] ?? '';
  const late = /^waits since (\S+):/.exec(stop)?.[1];
  const because = late ? `The engine did not finish it in ${late}.` : stop ? `The engine stopped: ${ended(stop)}`
    : why === 'paused' ? 'The lane is paused.' : /^auto-(done|close) off$/.test(why) ? `${why.replace('auto', 'Auto').replace(' off', ' is off')}.` : '';
  return [says, because, merged ? 'You can move it to DONE.' : 'You can move it to CLOSED.'].filter(Boolean).join(' ');
}

/** The reason of a move and its references, for every kind of card. */
export function reasonOf(m: Move): Reason {
  const lane = m.lane;
  if (m.need) {
    const n = m.need;
    // a panel alert says it all itself (source/live-source.ts): what failed, the effect, the next step
    if (m.kind === 'alert') return {text: sentences(ownWords(n.text), 3).map(ended).join(' '), refs: [], label: 'open file'};
    const act = m.kind === 'need-group' ? `${n.prompts.length} item${n.prompts.length === 1 ? ' waits' : 's wait'} for you.` : m.kind === 'need-prompt' ? 'A prompt is ready for you to send.' : 'You can start it or dismiss it.';
    return {text: [...sentences(ownWords(n.text) || ownWords(n.title ?? ''), 2).map(ended), act].join(' '), refs: refsOf(n.repo ?? '', n.text), label: 'open file'};
  }
  const r = m.request;
  if (!lane) return {text: ownWords(m.text), refs: [], label: 'open file'};
  if (r?.ref.kind === 'question') {
    const id = r.ref.id;
    const refs = refsOf(lane.root, r.text, lane.questions.find((q) => q.id === id)?.ref);
    const none = m.kind === 'approval' ? 'A plan waits for your approval.' : 'A question waits for your answer.';
    return {text: ownWords(r.text) || ownWords(r.title) || none, refs, label: m.kind === 'approval' ? 'open plan' : 'open file'};
  }
  if (r?.ref.kind === 'ui') return {text: `${ownWords(r.title.replace(/^UI decision: /, ''))} waits for your choice. Open the decision hub and pick an option.`, refs: [], label: 'open file'};
  if (r) {
    // the view says "a question, written in <path>" for an ask that is only a path (src/view.sh ask_words)
    const text = r.text.trim().replace(/^a question, written in (?=\S)/, '');
    const step = r.node ? `The ${r.node} step` : 'An agent';
    // the ask is only a reference (a report, a commit): its question is not in the data
    if (text && onlyPath(text)) return {text: `${step} has a question for you. The question is in its report. Read the report, then answer the agent.`, refs: refsOf(lane.root, '', text), label: 'open report'};
    if (!text || /^[0-9a-f]{7,40}$/.test(text)) return {text: `${step} has a question for you, but its text is not recorded. Open the agent to read it.`, refs: reportsOf(lane, r.node), label: 'open report'};
    return {text: ownWords(text), refs: refsOf(lane.root, text), label: 'open file'};
  }
  if (m.kind === 'failed') return failedReason(lane);
  if (m.kind === 'landable') return {text: landableText(lane), refs: [], label: 'open report'};
  if (m.kind === 'merged' || m.kind === 'done') return {text: finishedReason(lane), refs: [], label: 'open report'};
  return laneReasonOf(lane);
}
