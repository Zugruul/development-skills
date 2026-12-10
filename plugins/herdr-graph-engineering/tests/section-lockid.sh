#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC1091  # XDG_STATE_HOME is set for one subshell only; the sourced helpers are linted on their own
# section-lockid.sh -- sourced by run-tests.sh; do not run standalone.
# A lock's owner is its pid and its identity (F8, F9; src/lockid.sh): every lock folder holds
# `ident` next to `pid` (the boot id and start time from /proc, else `ps -o lstart=`), so a live
# process that reuses a dead owner's pid does not hold the lock. coalesce and gh_budget_lock use
# lock_reap (a .reap guard: one remover), and coalesce's age rule for a live holder counts by the
# holder's own run time (ps etime), so a jump of the wall clock after a sleep takes no live holder.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

LI_TMP="$(cd "$(mktemp -d)" && pwd -P)"
# shellcheck source=/dev/null
lic() { (. "$PLUGIN/scripts/src/common.sh"; "$@"); }

echo "== lockid: proc_ident names one process =="
sleep 60 & s1=$!
sleep 60 & s2=$!
a="$(lic proc_ident "$s1")" b="$(lic proc_ident "$s1")" c="$(lic proc_ident "$s2")"
check "a live process has an identity" "set" "$([ -n "$a" ] && echo set || echo empty)"
check_eq "the same process: the same identity" "$a" "$b"
check "another process: another identity (or another start)" "differs" "$([ "$a" != "$c" ] || [ -n "$(lic proc_ident 1)" ] && echo differs || echo same)"
check "a dead pid: none" "none" "$(lic proc_ident 999999 >/dev/null 2>&1 && echo some || echo none)"
check "without /proc: ps gives the start time" "set" "$([ -n "$(HERDR_GRAPH_TEST_PROC=/nonexistent lic proc_ident "$s1")" ] && echo set || echo empty)"

echo "== lockid: lock_reap takes a lock whose live pid is another process =="
L="$LI_TMP/l1"
mkdir -p "$L" && echo "$s1" >"$L/pid" && echo "not-this-process" >"$L/ident"
check_eq "a reused pid (identity differs): reaped" "0" "$(lic lock_reap "$L"; echo $?)"
check "the lock is gone" "absent" "$([ -d "$L" ] && echo present || echo absent)"
mkdir -p "$L" && lic lock_pid_write "$L" "$s1"
check "lock_pid_write writes the identity" "$a" "$(cat "$L/ident" 2>/dev/null)"
check_eq "the true owner (identity matches): kept" "1" "$(lic lock_reap "$L"; echo $?)"
rm -f "$L/ident"
check_eq "a live pid with no identity (an older writer): kept" "1" "$(lic lock_reap "$L"; echo $?)"
rm -rf "${L:?}"

echo "== lockid: every lock writer writes the identity =="
D="$LI_TMP/d"
mkdir -p "$D"
check "lock_in" "set" "$( (. "$PLUGIN/scripts/src/common.sh"; lock_in "$D"; [ -s "$D/.lock/ident" ] && echo set || echo missing) )"
check "the tick lock" "set" "$( (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"; tick_request "$D"; [ -s "$D/.tick/ident" ] && echo set || echo missing) )"
rm -rf "${D:?}/.tick"
check "gh_budget_lock" "set" "$( (export XDG_STATE_HOME="$LI_TMP/gst"; . "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/gh.sh"; gh_budget_lock; [ -s "$LI_TMP/gst/herdr-graph/gh/budget.lock/ident" ] && echo set || echo missing; gh_budget_unlock) )"
# shellcheck disable=SC2016
check "coalesce" "set" "$( (export XDG_STATE_HOME="$LI_TMP/cst"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce probe sh -c '[ -s "$1/herdr-graph/coalesce/probe.run/ident" ] && echo set || echo missing' _ "$LI_TMP/cst") )"
for w in "loop_lock:engine.sh" "lock_take:ghfacts.sh" "costs.lock:costs.sh" "state_lock:src/events.sh" "base.lock:baseline.sh" "take_lock:panel-action.sh"; do
    check "${w%%:*} (${w#*:}) writes it by lock_pid_write" "lock_pid_write" "$(grep -n 'lock_pid_write' "$PLUGIN/scripts/${w#*:}")"
done
check_absent "no lock folder is judged by kill -0 alone in those scripts" "! kill -0 \"\$pid\"" "$(cat "$PLUGIN/scripts/src/coalesce.sh" "$PLUGIN/scripts/src/gh.sh" "$PLUGIN/scripts/src/events.sh" "$PLUGIN/scripts/baseline.sh" "$PLUGIN/scripts/panel-action.sh")"
check_eq "no script writes a lock pid without its identity (only lock_pid_write and the .reap guard do)" "" "$(grep -n '"\$\$" >"[^"]*/pid"' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -v '\.reap/pid')"

echo "== lockid: coalesce takes a lock with a reused pid, and never a young live holder after a clock jump =="
C="$LI_TMP/cst2/herdr-graph/coalesce"
mkdir -p "$C/job.run" && echo "$s1" >"$C/job.run/pid" && echo "not-this-process" >"$C/job.run/ident"
# shellcheck disable=SC2016
out="$( (export XDG_STATE_HOME="$LI_TMP/cst2"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce job echo ran) )"
check "a reused pid: the caller takes the lock and runs" "ran" "$out"
mkdir -p "$C/job.run" && (. "$PLUGIN/scripts/src/common.sh"; lock_pid_write "$C/job.run" "$s2")
# the wall clock says the holder took it 2 h ago (a jump after a sleep); the holder runs for seconds
echo $(( $(date +%s) - 7200 )) >"$C/job.run/since"
out="$( (export XDG_STATE_HOME="$LI_TMP/cst2"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce job echo ran) )"
check_eq "a young live holder whose since is 2 h old: the caller leaves its run to it" "" "$out"
check "the holder keeps its lock" "$s2" "$(cat "$C/job.run/pid" 2>/dev/null)"
rm -rf "${C:?}/job.run"

echo "== lockid: gh_budget_lock takes a lock with a reused pid =="
G="$LI_TMP/gst2/herdr-graph/gh/budget.lock"
mkdir -p "$G" && echo "$s1" >"$G/pid" && echo "not-this-process" >"$G/ident"
check_eq "a reused pid: taken" "0" "$( (export XDG_STATE_HOME="$LI_TMP/gst2"; . "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/gh.sh"; gh_budget_lock; echo $?; gh_budget_unlock) )"

echo "== lockid: proc_age reads ps etime =="
check "a process started now is young" "young" "$(a="$(lic proc_age "$s2")"; [ -n "$a" ] && [ "$a" -lt 600 ] && echo young || echo "not: $a")"

echo "== lockid: lock_mkdir gives one holder when mkdir says yes to both =="
# uutils coreutils mkdir (Ubuntu 26.04) can report success to two callers that create one folder at
# once (CI: 54 of 200 pairs). This stub mkdir always reports success: the claim must decide.
LI_BIN="$LI_TMP/lying-mkdir"
mkdir -p "$LI_BIN"
printf '#!/bin/sh\n/bin/mkdir "$@" 2>/dev/null\nexit 0\n' >"$LI_BIN/mkdir"
chmod +x "$LI_BIN/mkdir"
L="$LI_TMP/l3"
check_eq "the first taker holds the lock" "0" "$(PATH="$LI_BIN:$PATH" lic lock_mkdir "$L"; echo $?)"
check_eq "a second taker is refused, though mkdir said yes" "1" "$(PATH="$LI_BIN:$PATH" lic lock_mkdir "$L"; echo $?)"
check "the loser leaves the holder's folder" "present" "$([ -f "$L/claim" ] && echo present || echo absent)"
check_eq "lock_rmdir releases it" "0" "$(lic lock_rmdir "$L"; echo $?)"
check "the folder is gone" "absent" "$([ -d "$L" ] && echo present || echo absent)"
LI_REPO="$LI_TMP/repo" LI_CNT="$LI_TMP/runs"
git init -q -b main "$LI_REPO" && git -C "$LI_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
li_bl() { (cd "$LI_REPO" && PATH="$LI_BIN:$PATH" XDG_CACHE_HOME="$LI_TMP/cache" bash "$PLUGIN/scripts/baseline.sh" run --repo "$LI_REPO" --ref main --cmd "sleep 1; echo run >>$LI_CNT; exit 0"); }
( li_bl >"$LI_TMP/b1" 2>&1 & li_bl >"$LI_TMP/b2" 2>&1 & wait )
check_eq "two baseline runs at once with that mkdir: the command ran once" "1" "$(wc -l <"$LI_CNT" | tr -d ' ')"
check "the other reuses the kept list" "BASELINE CACHED" "$(cat "$LI_TMP/b1" "$LI_TMP/b2")"
unset -f li_bl
echo "== lockid: no lock folder is taken with a bare mkdir =="
check_eq "every lock site uses lock_mkdir" "" "$(grep -rnE '(if|while|until) +!? *mkdir +"|(&&|\|\|) *mkdir +"[^"]*(lock|slot|reap|LOCK)' "$PLUGIN/scripts" | grep -v 'src/lockid.sh')"

kill "$s1" "$s2" 2>/dev/null; wait "$s1" "$s2" 2>/dev/null
rm -rf "${LI_TMP:?}"
unset -f lic
