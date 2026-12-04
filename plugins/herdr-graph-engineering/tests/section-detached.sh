#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031,SC2123,SC2034  # single quotes: code dtwait evaluates; PATH and HERE are set for one subshell and the sourced helpers
# section-detached.sh -- sourced by run-tests.sh; do not run standalone.
# Detached starters stay bounded (F10, F11, F12):
# - a burst of events runs at most HERDR_GRAPH_HOOK_RUNNERS (4) hook-run.sh processes per hook; the
#   other events wait in the hook's queue and a runner takes them, so none is lost;
# - notify.sh signal coalesces before its delay: a burst leaves one sleeping process, not one per
#   call, and the pass still runs;
# - kill_tree stops a whole process tree without pgrep (ps -A), and hook-run.sh uses it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DT_TMP="$(cd "$(mktemp -d)" && pwd -P)"
dttop() { # pattern: the processes whose command line holds it and whose parent's does not
    ps -A -o pid=,ppid=,args= | awk -v p="$1" '{ pid[NR] = $1; pp[NR] = $2; line = $0; sub(/^ *[0-9]+ +[0-9]+ +/, "", line); a[$1] = line; m[NR] = index(line, p) > 0 && line !~ /awk/ }
        END { n = 0; for (i = 1; i <= NR; i++) if (m[i] && !(pp[i] in a && index(a[pp[i]], p) > 0)) n++; print n }'
}
dtwait() { # seconds 'CODE': until the code succeeds, run again each round (bounded)
    local end=$((SECONDS + $1))
    while [ "$SECONDS" -lt "$end" ]; do eval "$2" && return 0; sleep 0.2; done
    return 1
}

echo "== detached: kill_tree without pgrep =="
mkdir -p "$DT_TMP/nopgrep"
for t in ps awk; do ln -s "$(command -v "$t")" "$DT_TMP/nopgrep/$t"; done
bash -c 'sleep 60 & echo $! >"$1/c1"; bash -c "sleep 60 & echo \$! >\"$1/c2\"; wait" & wait' _ "$DT_TMP" &
top=$!
dtwait 10 '[ -s "$DT_TMP/c1" ] && [ -s "$DT_TMP/c2" ]'
# shellcheck source=/dev/null
(PATH="$DT_TMP/nopgrep"; . "$PLUGIN/scripts/src/proc.sh"; kill_tree "$top")
dtwait 10 '! kill -0 "$(cat "$DT_TMP/c1")" 2>/dev/null && ! kill -0 "$(cat "$DT_TMP/c2")" 2>/dev/null'
check "the child is stopped" "gone" "$(kill -0 "$(cat "$DT_TMP/c1")" 2>/dev/null && echo alive || echo gone)"
check "and the grandchild" "gone" "$(kill -0 "$(cat "$DT_TMP/c2")" 2>/dev/null && echo alive || echo gone)"
wait "$top" 2>/dev/null
check "hook-run.sh stops its watchdog by kill_tree, not pgrep alone" "kill_tree" "$(grep -n 'kill_tree' "$PLUGIN/scripts/hook-run.sh")"
check_absent "and calls no pgrep itself" "pgrep" "$(grep -v '^ *#' "$PLUGIN/scripts/hook-run.sh")"

echo "== detached: a burst of events runs at most 4 hook runners per hook, and loses no event =="
DT_ST="$DT_TMP/st"
mkdir -p "$DT_ST"
dte() { (cd "$DT_TMP" && XDG_STATE_HOME="$DT_ST" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DT_TMP" bash "$PLUGIN/scripts/events.sh" "$@" 2>&1); }
printf '{}' >"$DT_TMP/state.json"
dte hook add --name slow --kind opened --command "sleep 1; cat >>'$DT_TMP/slow.out'" >/dev/null
lines=""
for i in $(seq 1 12); do lines="$lines{\"session\":\"graph\",\"kind\":\"opened\",\"lane\":\"l$i\"}"$'\n'; done
# shellcheck source=/dev/null
(export XDG_STATE_HOME="$DT_ST"; HERE="$PLUGIN/scripts"; . "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/events.sh"; event_hooks "$lines")
sleep 0.5
n="$(dttop "hook-run.sh slow")"
check "12 events at once: at most 4 runners of the hook ($n)" "bounded" "$([ "$n" -le 4 ] && echo bounded || echo "$n runners")"
dtwait 60 '[ "$(grep -c "\"lane\"" "$DT_TMP/slow.out" 2>/dev/null)" -ge 12 ]'
check_eq "every event reached the hook" "12" "$(grep -c '"lane"' "$DT_TMP/slow.out" 2>/dev/null)"
check_eq "each one once" "12" "$(grep -o '"lane":"l[0-9]*"' "$DT_TMP/slow.out" 2>/dev/null | sort -u | wc -l | tr -d ' ')"
dtwait 20 '[ "$(dttop "hook-run.sh slow")" -eq 0 ]'
check_eq "and the runners end" "0" "$(dttop "hook-run.sh slow")"
check_eq "the queue is empty" "" "$(cat "$DT_ST/herdr-graph/hooks/.queue.slow" 2>/dev/null)"

echo "== detached: notify.sh signal coalesces before its delay =="
DT_N="$DT_TMP/n"
mkdir -p "$DT_N/st/herdr-graph/sessions"
dtn() { (cd "$DT_TMP" && XDG_STATE_HOME="$DT_N/st" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DT_TMP" HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/notify.sh" signal --delay 3 </dev/null >/dev/null 2>&1); }
for _ in 1 2 3 4 5 6 7 8; do dtn & done
sleep 1
n="$(dttop "notify.sh signal --delay 3")"
check "8 signals at once: one waits out the delay ($n)" "one" "$([ "$n" -le 1 ] && echo one || echo "$n waiting")"
wait
check "the coalesce lock is released after the pass" "free" "$([ -d "$DT_N/st/herdr-graph/coalesce/notify-signal.run" ] && echo held || echo free)"

rm -rf "${DT_TMP:?}"
unset -f dtwait dte dtn dttop
