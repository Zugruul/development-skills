#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# notify.sh -- the one place that decides what wakes the orchestrator, and delivers it once.
# Usage:
#   notify.sh reconcile [--session S] [--full]  look at the facts and update the session's events.
#                                      An event only says "look": the lane files and live state are
#                                      read again. --full (the sweep): also refresh pull requests,
#                                      run engine.sh tick where a lane may need it, and see what
#                                      auto-merge could merge. Without --session: every session.
#   notify.sh take --session S         print what is pending as one message, mark it delivered
#                                      (exit 1: nothing pending)
#   notify.sh pending --session S       exit 0 when something is pending; updates reminders
#   notify.sh push --session S         the fallback when no waiter (await.sh) is alive: type the message
#                                      into the orchestrator with herdr agent prompt, only when it is
#                                      idle or done, its pane and name still match, and its input box is
#                                      recognisably empty; at most once a minute
#                                      Every pass that pushes also runs the reload of a self-update:
#                                      /reload-plugins once per update into an idle Claude Code
#                                      orchestrator, then one wake prompt (src/events.sh reload_push)
#   notify.sh signal [--delay S]       reconcile and push for every session (the lane hooks). It reads
#                                      view.json as it is and ends in seconds; the agents' screens and
#                                      the tick of the changed repositories (drift.sh) run in a
#                                      background job, which then runs --read
#   notify.sh signal --read            the same look, with no background job
#   notify.sh signal --drift           that background job (coalesced as signal-drift)
#   notify.sh tick                     the graph panel's turn: reconcile, a full sweep when one is
#                                      due, push
#   notify.sh sweep                    a full reconcile and push for every session (Herdr startup)
#   notify.sh list --session S         the open events
#   notify.sh prompt --session S --id N --index I
#                                      the panel's click: clear the orchestrator's input box and type
#                                      prompt I (from 0) of its needs entry N, then one Enter (none
#                                      when the box could not be seen to clear)
#                                      (src/events.sh click_prompt; exit 1: not submitted, and why;
#                                      while the orchestrator works the prompt goes to it as a
#                                      queued message, herdr agent prompt)
#                                      A push
#                                      first removes a typed prompt left unsent for 60 s (or
#                                      under AFK), only while the box holds exactly that text
#   notify.sh prompt --session S --retry  the panel's poll: type the waiting prompt once the
#                                      orchestrator is idle, or drop it (see above); drop the
#                                      "inserted" mark when the orchestrator works or is gone,
#                                      or after 10 minutes (src/events.sh retry_prompt; exit 1:
#                                      nothing changed)
#   notify.sh ack --session S --lane L [--node N] [--reason R] [--note T]
#                                      mark the lane's matching open events handled (--node -: the
#                                      lane's own): no reminder and no second message until the
#                                      facts change (a new RESULT line or question, a new gate run,
#                                      a status change). Exit 1: nothing open matches; exit 3:
#                                      the event state stays locked (LOCKED), retry
#   notify.sh answered --repo R --lane L --node N  (lane.sh answer) the node's question is acknowledged
#   notify.sh gate --repo R --lane L --node N     a gate that ran in its tab recorded itself: an event
#                                      until acknowledged, superseded or the lane closes
#   notify.sh recorded --repo R --lane L --node N  (engine.sh tick) the engine recorded a finished
#                                      RESULT itself (reason recorded-<result>): an event until it is
#                                      acknowledged, superseded or the lane closes
#   notify.sh feedback --repo R --lane L [--note DUE]  (engine.sh tick) auto-done is refused because
#                                      feedback is due: one feedback-due event for the lane
#   notify.sh monitor-finding --repo R --lane L --id F --round N [--close] [--note T]
#                                      (monitor.sh finding) a monitor raised finding F (round N): one
#                                      monitor-finding event for the lane's owner, open until the
#                                      orchestrator routes or acks it or the monitor clears it (--close)
#   notify.sh terminal --session S --id N --round REV [--repo R --lane L] (--reason done|failed|declined|lost|item-lost | --close)
#                                      (terminal.sh) prepared terminal N ended: one terminal-<reason> event,
#                                      open until acknowledged, staged again or closed (--close). item-lost: N is
#                                      the number of a NEEDS YOU item whose pane is gone
#   notify.sh setup --session S --id ID --round N [--repo R --lane L] (--reason done|stopped | --close)
#                                      (setup.sh) a guided set-up ended: one setup-<reason> event, open until
#                                      acknowledged, or until the set-up is opened again or closed (--close)
#   notify.sh new-refused --repo R --lane L --owner O --note WHY  (lane.sh new --queued) no lane was made:
#                                      one new-refused event for the session of owner O, kept until
#                                      acknowledged or until a lane L is made; the same WHY gives no second one
#   notify.sh new-lane --repo R --lane L  (lane.sh new) a lane L is made: the events and the
#                                      acknowledgements of an earlier lane of that name end, and its new-refused
#   notify.sh do --repo R              (engine.sh tick) each DO line of the tick, as lines LANE TAB ACTION
#                                      on stdin (ACTION without its "; why: ..."): one event per lane and
#                                      action (reason do-<first word>; none for record, merge-base and
#                                      feedback lines, which have their own event), delivered once and kept while the
#                                      tick says it again; a line LANE TAB with no action: the lane was
#                                      ticked, so its do events the tick did not say again are dropped
# Reasons that need more than "look" (list shows the text with each):
#   held              a merged lane stays open for the unmet extra done criteria named: meet
#                     each, check it, lane.sh done-extra --met N; or ask the user
#   cleanup-cleaned   the sweep's cleanup check removed the lane (auto-close or AFK): tell the user
#   cleanup-leftover  git left a record folder behind: show the user the whole line; never delete
#                     it unasked
#   pr-conflicts      the lane's own open pull request conflicts with its base: merge origin/<base>
#                     into the lane branch and push (the lane stays out of landable until then); with
#                     auto-resolve-conflicts on, the engine sent its implementer the brief and acks it
#   monitor-finding   a monitor lane raised a finding (its id follows): read it (monitor.sh status),
#                     route it (monitor.sh finding route --to act|user|dismiss); the orchestrate
#                     skill, "Monitor findings"
#   terminal-done, terminal-failed, terminal-declined, terminal-lost
#                     a prepared terminal ended (its number follows): terminal.sh result --id N, a report to the user, then
#                     references/prepared-terminals.md, "What to do at the end"
#   terminal-item-lost
#                     the pane of a NEEDS YOU item is gone, so the item is removed (its number follows): check what the user
#                     did there, tell them, and prepare the step again with terminal.sh add when it is still needed
#   setup-done, setup-stopped
#                     a guided set-up of the user ended (its id follows): setup.sh result --id ID, a report to the
#                     user, then references/guided-setup.md, "At the end"
#   ask-plan          a lane's plan waits for the user (lane.sh plan; its question id follows): tell
#                     the user at once (running.md, "A plan that waits for the user")
#   new-refused       lane.sh new --queued made no lane (its text follows): no lane waits, so correct the
#                     command and run it again
#   feedback-due      write the lane's feedback note (the orchestrate skill, "Feedback loop"); each scan
#                     reads it for every merged lane (feedback.sh due), with or without the engine's event
# An event that closed while its cause still holds is opened again (reraised: true, reraise_why), and
# delivered like a new one; a second time only after the stuck limit of its lane's state
# (HERDR_GRAPH_STUCK). An acknowledged event (notify.sh ack) stays acknowledged while its cause holds.
# cleanup-cleaned and cleanup-leftover are said once: they stay until notify.sh ack.
# State: <state>/herdr-graph/sessions/<session>.events.json {open, sent, swept_at, last_push,
# notifications}. One event per key (repo, lane, node, reason, run, record count, ref). A key is
# sent once; one that clears and comes back within a minute is not sent again. "stopped" must hold
# 30 s. Delivered events stay open until the lane's facts change. A reminder follows after 5 and
# 15 minutes (also as a Herdr notification); with the second one an event that waits for the user
# marks the lane "needs manual intervention" under NEEDS YOU, and one of the orchestrator adds an
# "‼ orchestrator:" line to the lane (src/view.sh). A gate or engine record (gate-*, recorded-*)
# never escalates: it closes by itself (auto-acked: superseded by <what>) when the lane merges or
# is done, its node runs again or records a newer result, or once delivered with no DO line left
# for its node. A lane's question waiting for the user reminds the user only. A message carries
# lane and node names and a reason code, never any text of an agent: a pushed message looks like
# typing, so agent text in it could pass as the user's words.
# Times (seconds): HERDR_GRAPH_STOP_HOLD 30, HERDR_GRAPH_REARM 60, HERDR_GRAPH_REMIND_1 300,
# HERDR_GRAPH_REMIND_2 900, HERDR_GRAPH_SWEEP 300, HERDR_GRAPH_PUSH_GAP 60, HERDR_GRAPH_SIGNAL_GAP 5 (the
# least time between two passes of the Herdr event chain: notify.sh signal and the orchestrator's look).
# After a slower pass the gap is as long as that pass, at most 10 s (SIGNAL_GAP_MAX, src/coalesce.sh):
# an event then still reaches the orchestrator within 60 s while a pass takes up to 10 s.
# The passes (reconcile, signal, tick, sweep) run at low priority (low_priority, src/lockid.sh).
# Exit codes: 0 ok, 1 nothing, 2 usage.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover notify.sh "$@"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# shellcheck source=src/panes.sh
. "$HERE/src/panes.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/gatefile.sh
. "$HERE/src/gatefile.sh"
# shellcheck source=src/events.sh
. "$HERE/src/events.sh"
# shellcheck source=src/coalesce.sh
. "$HERE/src/coalesce.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard
# the event branches (reconcile, signal, tick, sweep) export HERDR_GRAPH_EVENT=1: their ticks never
# wait for the tick lock (engine.sh; a busy tick runs once more for them instead) and they make no gh
# call (src/gh.sh). The other commands (prompt, ack, answered, gate, ...) are no event: their
# children may call gh.

USAGE="notify.sh reconcile|take|pending|push|signal|tick|sweep|list|prompt|ack|answered|gate|recorded|do|feedback|monitor-finding|terminal|setup|new-refused|new-lane [options] (see the header of notify.sh)"
cmd="${1:-}"
case "$cmd" in reconcile | take | pending | push | signal | tick | sweep | list | prompt | ack | answered | gate | recorded | do | feedback | monitor-finding | terminal | setup | new-refused | new-lane) shift ;; *) usage "$USAGE" ;; esac
session="" full=0 delay=0 repo="" lane="" node="" reason="" note="" id="" index="" retry=0 round="" close=0 part="" owner=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --full) full=1; shift ;;
        --retry) retry=1; shift ;;
        --delay) need_value "$1" $#; delay="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --reason) need_value "$1" $#; reason="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --index) need_value "$1" $#; index="$2"; shift 2 ;;
        --note) need_value "$1" $#; note="$2"; shift 2 ;;
        --owner) need_value "$1" $#; owner="$2"; shift 2 ;;
        --round) need_value "$1" $#; round="$2"; shift 2 ;;
        --close) close=1; shift ;;
        --read | --drift) part="${1#--}"; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
case "$cmd" in reconcile | signal | tick | sweep) low_priority ;; esac

case "$cmd" in
reconcile)
    export HERDR_GRAPH_EVENT=1
    ot_begin
    if [ -n "$session" ]; then reconcile "$session" "$full"; else for s in $(sessions); do reconcile "$s" "$full"; done; fi
    ot_end notify ;;
take) [ -n "$session" ] || usage "$USAGE"; take "$session" ;;
pending) [ -n "$session" ] || usage "$USAGE"; pending "$session" ;;
push) [ -n "$session" ] || usage "$USAGE"; push "$session"; reload_push "$session" ;;
signal)
    export HERDR_GRAPH_EVENT=1
    # the lanes pass times its steps (step:NAME in the time log, src/optime.sh ot_step)
    # shellcheck disable=SC2034  # read by src/optime.sh ot_step
    OT_STEPS=1
    # the delay inside the coalesced pass: a burst of signals leaves one waiting process, the others
    # fold into its pending run and end at once
    # drift.sh ran in this pass and took nearly all of its time (20-92 s on a busy host: it waits for
    # the engine tick of each changed repository). It runs in a job of its own (drift_pass): the pass
    # reads the view as it is, and the job's own look (--read) brings the events of what it changed.
    # The note signal-drift.want, not a variable, asks for the job: a signal that folds into a --read
    # pass still gets its job, and a --read look asks for none, so the two never start each other.
    want="$LOOP_STATE_DIR/coalesce/signal-drift.want"
    drift_pass() {
        bash "$HERE/drift.sh" --quiet --max-age "$DRIFT_AGE" >/dev/null 2>&1
        bash "$HERE/notify.sh" signal --read
        # a "stopped" event counts only after it held: a lanes pass of its own (it sleeps the hold, so
        # the next job must not wait for it) looks again
        [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ] || ! grep -qs "$STOPPED_RE" "$(session_dir)"/*.events.json ||
            (env -u COALESCE_NEST HERDR_GRAPH_AFTER_DRIFT=1 HERDR_PLUGIN_EVENT_JSON="" nohup bash "$HERE/signal.sh" herdr >/dev/null 2>&1 </dev/null &)
    }
    if [ "$part" = drift ]; then
        coalesce --gap "${HERDR_GRAPH_SIGNAL_GAP:-5}" --gap-max "$SIGNAL_GAP_MAX" signal-drift drift_pass
        exit 0
    fi
    [ "$part" = read ] || { mkdir -p "${want%/*}" && : >"$want"; }
    # shellcheck disable=SC2034  # read by src/events.sh scan
    SCAN_NO_DRIFT=1
    signal_pass() {
        local all
        sleep "$delay"
        all="$(sessions)"
        if [ -e "$want" ]; then
            rm -f "$want"
            # not in this pass's note of waits (COALESCE_NEST): the job is no part of the pass
            [ -z "$all" ] || (env -u COALESCE_NEST nohup bash "$HERE/notify.sh" signal --drift >/dev/null 2>&1 </dev/null &)
        fi
        for s in $all; do reconcile "$s" 0; ot_step_begin; push "$s"; ot_step push; reload_push "$s"; ot_step reload-push; done
    }
    # a steady stream of agent events runs one pass per HERDR_GRAPH_SIGNAL_GAP seconds (5) or more,
    # not back to back: the events of the wait fold into the next pass (src/coalesce.sh --gap)
    coalesce --gap "${HERDR_GRAPH_SIGNAL_GAP:-5}" --gap-max "$SIGNAL_GAP_MAX" notify-signal signal_pass ;;
tick)
    export HERDR_GRAPH_EVENT=1
    # the panel calls this on every refresh: a screen read is reused for 10 s, never repeated sooner
    DRIFT_AGE=10
    panel_pass() {
        bash "$HERE/drift.sh" --quiet --max-age "$DRIFT_AGE" >/dev/null 2>&1
        for s in $(sessions); do
            # a gone orchestrator's open events are still brought up to date, so none sticks
            orchestrator_agent "$s" >/dev/null || [ "$(state_read "$s" | jq '.open | length')" -gt 0 ] || continue
            if sweep_due "$s"; then reconcile "$s" 1; else reconcile "$s" 0; fi
            push "$s"; reload_push "$s"
        done
    }
    coalesce notify-tick panel_pass ;;
sweep) export HERDR_GRAPH_EVENT=1; for s in $(sessions); do reconcile "$s" 1; push "$s"; reload_push "$s"; done ;;
list) [ -n "$session" ] || usage "$USAGE"; list_events "$session" ;;
prompt)
    if [ "$retry" -eq 1 ]; then
        [ -n "$session" ] || usage "notify.sh prompt --session S --retry"
        retry_prompt "$session"
        exit
    fi
    case "$id/$index" in /* | */ | *[!0-9/]*) usage "notify.sh prompt --session S --id N --index I" ;; esac
    [ -n "$session" ] || usage "notify.sh prompt --session S --id N --index I"
    click_prompt "$session" "$id" "$index" ;;
ack)
    if [ -z "$session" ] || [ -z "$lane" ]; then usage "notify.sh ack --session S --lane L [--node N] [--reason R] [--note T]"; fi
    ! looks_secret "$note" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    acked="$(ack_events "$session" "$lane" "$node" "$reason" "$note")" || {
        [ $? -ne 2 ] || die "LOCKED: the event state of session $session is busy; nothing was acknowledged, retry" 3
        die "NOTHING TO ACK: no open event matches lane $lane${node:+ node $node}${reason:+ reason $reason} (notify.sh list --session $session)" 1
    }
    printf '%s\n' "$acked"
    # an acked follow-up round is handled: its record goes, so the engine says it no more (engine.sh followup_results)
    if grep -q ' do-followup-result$' <<<"$acked"; then
        for fu in "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups"/*.json; do
            [ -f "$fu" ] || continue
            jq -e --arg l "$lane" '.said == true and .lane == $l' "$fu" >/dev/null 2>&1 && rm -f "${fu:?}"
        done
    fi ;;
answered)
    if [ -z "$repo" ] || [ -z "$lane" ] || [ -z "$node" ]; then usage "notify.sh answered --repo R --lane L --node N"; fi
    answered_event "$repo" "$lane" "$node" ;;
gate)
    if [ -z "$repo" ] || [ -z "$lane" ] || [ -z "$node" ]; then usage "notify.sh gate --repo R --lane L --node N"; fi
    gate_event "$repo" "$lane" "$node" ;;
recorded)
    if [ -z "$repo" ] || [ -z "$lane" ] || [ -z "$node" ]; then usage "notify.sh recorded --repo R --lane L --node N"; fi
    gate_event "$repo" "$lane" "$node" recorded "$reason" ;;
do)
    [ -n "$repo" ] || usage "notify.sh do --repo R (lines LANE TAB ACTION on stdin)"
    do_events "$repo" ;;
feedback)
    if [ -z "$repo" ] || [ -z "$lane" ]; then usage "notify.sh feedback --repo R --lane L [--note DUE]"; fi
    feedback_event "$repo" "$lane" "$note" ;;
new-refused)
    if [ -z "$repo" ] || [ -z "$lane" ] || [ -z "$note" ]; then usage "notify.sh new-refused --repo R --lane L --owner O --note WHY"; fi
    refused_event "$repo" "$lane" "$owner" "$note" ;;
new-lane)
    if [ -z "$repo" ] || [ -z "$lane" ]; then usage "notify.sh new-lane --repo R --lane L"; fi
    forget_events "$repo" "$lane" ;;
setup)
    [ -n "$session" ] || usage "notify.sh setup --session S --id ID --round N (--reason done|stopped | --close)"
    case "$id" in '' | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) die "--id must be the id of a set-up" 2 ;; esac
    case "$round" in '' | *[!0-9]*) die "--round must be a number" 2 ;; esac
    if [ "$close" -eq 1 ]; then reason=close; else case "$reason" in done | stopped) ;; *) die "--reason must be done or stopped" 2 ;; esac; fi
    setup_event "$session" "$repo" "${lane:-session}" "$id" "$round" "$reason" ;;
monitor-finding)
    if [ -z "$repo" ] || [ -z "$lane" ] || [ -z "$id" ]; then usage "notify.sh monitor-finding --repo R --lane L --id F --round N [--close] [--note T]"; fi
    case "$id" in *[!A-Za-z0-9_-]*) die "--id must be a finding id (letters, digits, - or _)" 2 ;; esac
    case "$round" in "" | *[!0-9]*) [ "$close" -eq 1 ] || die "--round must be a number" 2; round=0 ;; esac
    if [ "$close" -eq 1 ]; then monitor_event "$repo" "$lane" "$id" "$round" close "$note"; else monitor_event "$repo" "$lane" "$id" "$round"; fi ;;
terminal)
    [ -n "$session" ] || usage "notify.sh terminal --session S --id N --round REV (--reason done|failed|declined|lost|item-lost | --close)"
    case "$id/$round" in /* | */ | *[!0-9/]*) die "--id and --round must be numbers" 2 ;; esac
    if [ "$close" -eq 1 ]; then reason=close; else case "$reason" in done | failed | declined | lost | item-lost) ;; *) die "--reason must be done, failed, declined, lost or item-lost" 2 ;; esac; fi
    terminal_event "$session" "$repo" "${lane:-session}" "$id" "$round" "$reason" ;;
esac
