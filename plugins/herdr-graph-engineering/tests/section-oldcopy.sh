#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: code ocwait evaluates each round
# section-oldcopy.sh -- sourced by run-tests.sh; do not run standalone.
# No engine code runs from an old herdr copy after an update (old-copy-ticks):
# - herdr checks out each update into a new <base>/<n>-0 folder; an engine command started by the
#   path of an older copy (a lane agent briefed before the update, a detached tick, the old loop)
#   runs again from the newest copy in <base>, with the same arguments;
# - a detached tick (HERDR_GRAPH_EVENT=1, as tick_hand starts it) does the same, so the old copy
#   starts no next tick;
# - a loop started from an old copy runs from the live copy at once;
# - a copy outside herdr's install folder (a worktree, a dev checkout) runs as it is.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

OC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
OC_REPO="$OC_TMP/repo"
git init -q -b main "$OC_REPO" && git -C "$OC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
OC_MARK="$OC_TMP/ran"
occopy() { # dir version: a copy of the plugin whose engine.sh writes to OC_MARK the copy that runs it
    mkdir -p "$1"
    cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$1/"
    jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$1/.claude-plugin/plugin.json"
    # the mark goes after the re-run check, so it names the copy whose code runs the command
    awk '{ print } /^unset HERDR_GRAPH_NEWEST$/ { print "[ -z \"${OC_MARK:-}\" ] || printf \"%s %s\\n\" \"$HERE\" \"${1:-}\" >>\"$OC_MARK\"" }' \
        "$PLUGIN/scripts/engine.sh" >"$1/scripts/engine.sh"
}
# oce STATE SCRIPTS ARGS...: an engine command with its own state folder, no GitHub, no loop start
oce() {
    local st="$1" sc="$2"
    shift 2
    (cd "$OC_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_NEWEST PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$OC_TMP" \
        OC_MARK="$OC_MARK" XDG_STATE_HOME="$st" HERDR_GRAPH_TICK_EVERY=1 HERDR_GRAPH_LOOP_OWNER_EVERY=1 GRAPH_GH=/nonexistent bash "$sc/engine.sh" "$@" </dev/null 2>&1)
}
ocwait() { # seconds 'CODE': until the code succeeds, run again each round (bounded)
    local end=$((SECONDS + $1))
    while [ "$SECONDS" -lt "$end" ]; do eval "$2" && return 0; sleep 0.2; done
    return 1
}
ocran() { cut -d' ' -f1 "$OC_MARK" 2>/dev/null | sort -u; }

OC_BASE="$XDG_CONFIG_HOME/herdr/plugins/github-installations/demo.graph-abc"
OLD="$OC_BASE/100-0/checkout/plugins/herdr-graph-engineering"
LIVE="$OC_BASE/200-0/checkout/plugins/herdr-graph-engineering"
occopy "$OLD" 0.1.0
occopy "$LIVE" 0.2.0
OC_ST="$OC_TMP/st"
mkdir -p "$OC_ST"

echo "== oldcopy: a tick by the path of an old herdr copy runs from the live copy =="
rm -f "$OC_MARK"
HERDR_GRAPH_NO_LOOP_ENSURE=1 oce "$OC_ST" "$OLD/scripts" tick --repo "$OC_REPO" --no-gh >/dev/null
check "the tick runs the live copy's code" "$LIVE/scripts" "$(ocran)"
check_absent "and no code of the old copy" "$OLD/scripts" "$(ocran)"

echo "== oldcopy: a detached tick started in an old copy starts no tick there =="
rm -f "$OC_MARK"
HERDR_GRAPH_EVENT=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 oce "$OC_ST" "$OLD/scripts" tick --repo "$OC_REPO" --no-gh >/dev/null
sleep 1
check "the detached tick runs the live copy's code" "$LIVE/scripts" "$(ocran)"
check_absent "and the old copy runs no tick" "$OLD/scripts" "$(ocran)"

echo "== oldcopy: the newest copy is found from either copy =="
check "from the old copy: the live copy" "$LIVE/scripts" "$(HERE="$OLD/scripts" bash -c '. "$HERE/src/common.sh"; newest_scripts')"
check "from the live copy: itself" "$LIVE/scripts" "$(HERE="$LIVE/scripts" bash -c '. "$HERE/src/common.sh"; newest_scripts')"
# copy_old: a tick round already running old code when the update lands runs no next round
check "the old copy knows it is old" "old" "$(HERE="$OLD/scripts" bash -c '. "$HERE/src/common.sh"; copy_old && echo old || echo live')"
check "the live copy knows it is live" "live" "$(HERE="$LIVE/scripts" bash -c '. "$HERE/src/common.sh"; copy_old && echo old || echo live')"
check "a tick round in an old copy runs no next round" "copy_old && old=1" "$(grep -n 'over_budget_tail ||' "$PLUGIN/scripts/engine.sh")"

echo "== oldcopy: a copy outside the install folder runs as it is =="
DEV="$OC_TMP/worktree/plugins/herdr-graph-engineering"
occopy "$DEV" 0.0.1
rm -f "$OC_MARK"
HERDR_GRAPH_NO_LOOP_ENSURE=1 oce "$OC_TMP/devstate" "$DEV/scripts" tick --repo "$OC_REPO" --no-gh >/dev/null
check "a worktree copy with its own state runs its own code" "$DEV/scripts" "$(ocran)"
check_absent "and never the installed copy's" "$LIVE/scripts" "$(ocran)"

echo "== oldcopy: a loop started from an old copy runs no old-copy tick =="
OC_RUN="$OC_TMP/run" OC_LST="$OC_TMP/loopst"
mkdir -p "$OC_RUN" "$OC_LST"
rm -f "$OC_MARK"
HERDR_GRAPH_TEST_RUN="$OC_RUN" oce "$OC_LST" "$OLD/scripts" loop --ensure >/dev/null
ocwait 30 'grep -q " tick$" "$OC_MARK" 2>/dev/null'
check "the loop runs from the live copy" "$LIVE/scripts" "$(cat "$OC_LST/herdr-graph/loop.code" 2>/dev/null)"
check "its tick runs the live copy's code" "$LIVE/scripts tick" "$(cat "$OC_MARK" 2>/dev/null)"
check_absent "and no code of the old copy" "$OLD/scripts" "$(ocran)"
# stop the loop before its folder goes: loop --stop, then its test marks and loop.pid by signal
oclp="$(cat "$OC_LST/herdr-graph/loop.pid" 2>/dev/null)"
oce "$OC_LST" "$LIVE/scripts" loop --stop >/dev/null
for f in "$OC_RUN"/.engine-loop.*; do [ -e "$f" ] && kill "${f##*.}" 2>/dev/null; done
[ -z "$oclp" ] || kill "$oclp" 2>/dev/null
# the loop's subshells carry its command line and can end later: stop every process that runs a
# loop of this section's copies (their path is the test's own), until none is left (bounded)
ocloops() { ps -A -o pid=,args= | awk -v b="$OC_BASE/" 'index($0, b) && index($0, "engine.sh loop") && !/awk/ { print $1 }'; }
ocwait 30 'p="$(ocloops)"; [ -z "$p" ] || { kill $p 2>/dev/null; false; }'
check "the section leaves no engine.sh loop running" "none" "$(p="$(ocloops)"; echo "${p:-none}")"

rm -rf "${OC_TMP:?}"
