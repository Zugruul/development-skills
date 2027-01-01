#!/usr/bin/env bash
# section-serversclean.sh -- sourced by run-tests.sh; do not run standalone.
# The entry of a local server leaves the graph panel with its process, and the servers of a lane stop and
# leave with the lane: servers.sh run, check and cleanup, dispose.sh and engine.sh close.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_STATE="$SL_TMP/state/herdr-graph"
mkdir -p "$SL_TMP/plain" "$SL_TMP/a"
printf '{}' >"$SL_TMP/state.json"
for r in a/shop; do git init -q -b main "$SL_TMP/$r" && git -C "$SL_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
SL_SHOP="$SL_TMP/a/shop"
sl() { local s="$1"; shift; (cd "$SL_TMP/plain" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" XDG_STATE_HOME="$SL_TMP/state" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_SERVERS_CHECK=off GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null 2>&1); }
sl_ids() { jq -r '[.servers[] | "\(.project):\(.id):\(.lane)"] | sort | join(" ")' "$SL_STATE/servers.json"; }
sl_lane() { # lane state: a lane whose node impl runs, with its report file
    printf 'lane: %s\nrepo: %s\nstate: %s\npattern: solo\nhistory: []\ngraph: {impl: {agent: implementer}}\nnodes: {impl: {status: running, run: r1, output: %s}}\n' \
        "$1" "$SL_SHOP" "$2" "$SL_TMP/$1.md" >"$SL_SHOP/.git/herdr-graph/$1.yaml"
}

echo "== servers life: the process of a server and its entry go together =="
mkdir -p "$SL_SHOP/.git/herdr-graph/closed"
sl_has() { jq -r --arg i "$1" '[.servers[] | select(.id == $i)] | length' "$SL_STATE/servers.json"; }
sl_gone() { for _ in $(seq 100); do [ "$(sl_has "$1")" != 0 ] || break; sleep 0.1; done; sl_has "$1"; }
sl_dead() { for _ in $(seq 50); do case "$(ps -o stat= -p "$1" 2>/dev/null)" in '' | Z*) echo dead; return ;; esac; sleep 0.1; done; echo alive; }
# sl_serve ID LANE [COMMAND...]: a server of a lane, started as an agent does it; SL_PID is its process. It has no
# port, so no check reads the sockets of this computer
sl_serve() {
    local id="$1" lane="$2"; shift 2
    [ $# -gt 0 ] || set -- sleep 60
    (cd "$SL_TMP/plain" && exec env XDG_STATE_HOME="$SL_TMP/state" HERDR_GRAPH_SERVERS_CHECK=off bash "$PLUGIN/scripts/servers.sh" run --id "$id" --repo "$SL_SHOP" --lane "$lane" -- "$@" >/dev/null 2>&1) &
    SL_PID=$!
    for _ in $(seq 100); do [ "$(sl_has "$id" 2>/dev/null)" != 1 ] || break; sleep 0.1; done
}
sl_serve quick l1 sleep 2
check_eq "run: registered while it runs" 1 "$(sl_has quick)"
wait "$SL_PID"
check_eq "run: a normal exit removes the entry" 0 "$(sl_gone quick)"
for s in TERM KILL; do
    sl_serve "sig$s" l1
    kill -"$s" "$SL_PID"; wait "$SL_PID" 2>/dev/null
    check_eq "run: SIG$s removes the entry" 0 "$(sl_gone "sig$s")"
done
sleep 60 & SL_PID=$!
sl servers add --type local --id listed --repo "$SL_SHOP" --lane l1 --pid "$SL_PID" >/dev/null
sl servers item add --type local --id listed --repo "$SL_SHOP" --text "Search works" >/dev/null
kill "$SL_PID"; wait "$SL_PID" 2>/dev/null
check "check: one with a test list only ends: the ticks are the user's" "ENDED local - listed" "$(sl servers check)"
sl_lane l1 working
sl_lane l2 working
# shellcheck disable=SC2016  # the text of a command
sl_serve mine l1 bash -c 'trap "" TERM; for _ in $(seq 300); do sleep 0.2; done'
SL_MINE=$SL_PID
sl_serve theirs l2
SL_THEIRS=$SL_PID
sl servers add --type staging --id far --repo "$SL_SHOP" --lane l1 --link https://staging.example.test >/dev/null
out="$(sl servers cleanup --repo "$SL_SHOP" --lane l1)"; rc=$?
check_rc "cleanup --lane" 0 "$rc"
check "cleanup: it says what it stopped" "STOPPED local - mine" "$out"
check_eq "cleanup: a process that ignores TERM is stopped" dead "$(sl_dead "$SL_MINE")"
kill -KILL "$SL_MINE" 2>/dev/null
check_eq "cleanup: the local entries of that lane go, also the ended one; each other one stays" ":far:l1 :theirs:l2" "$(sl_ids | sed 's/shop//g')"
check_rc "cleanup: the server of another lane runs on" 0 "$(kill -0 "$SL_THEIRS"; echo $?)"
# the number of a process that is not the recorded one
sl servers add --type local --id reused --repo "$SL_SHOP" --lane l1 --pid "$SL_THEIRS" >/dev/null
jq '(.servers[] | select(.id == "reused")).pid_ident = "other:1"' "$SL_STATE/servers.json" >"$SL_TMP/s.json" && cp "$SL_TMP/s.json" "$SL_STATE/servers.json"
sl servers cleanup --repo "$SL_SHOP" --lane l1 >/dev/null
check_rc "cleanup: a process number that another program has now is not stopped" 0 "$(kill -0 "$SL_THEIRS"; echo $?)"
check_eq "... its entry goes" 0 "$(sl_has reused)"
sl servers add --type local --id unsure --repo "$SL_SHOP" --lane l1 --pid "$SL_THEIRS" >/dev/null
jq '(.servers[] | select(.id == "unsure")).pid_ident = ""' "$SL_STATE/servers.json" >"$SL_TMP/s.json" && cp "$SL_TMP/s.json" "$SL_STATE/servers.json"
check "cleanup: a process with no recorded start time is not stopped" "NOT STOPPED local - unsure" "$(sl servers cleanup --repo "$SL_SHOP" --lane l1)"
check_rc "... it runs on" 0 "$(kill -0 "$SL_THEIRS"; echo $?)"
sl servers cleanup --repo "$SL_SHOP" >/dev/null
check_rc "cleanup with no lane and no --prune-dead is a usage error" 2 $?
sl servers add --type local --id orphan --repo "$SL_SHOP" --lane old >/dev/null
printf 'lane: old\nrepo: %s\nstate: closed\n' "$SL_SHOP" >"$SL_SHOP/.git/herdr-graph/closed/old.yaml"
check "cleanup --prune-dead: the entry of a closed lane goes" "REMOVED local - orphan" "$(sl servers cleanup --prune-dead)"
check_rc "... and a server that runs for an open lane stays" 0 "$(kill -0 "$SL_THEIRS"; echo $?)"

echo "== servers life: dispose and close stop the servers of the lane =="
out="$(sl engine close --repo "$SL_SHOP" --lane l2 --abandon --yes --text "not needed")"
check "the lane closes" "CLOSED l2" "$out"
check_eq "close: the server of the lane is stopped" dead "$(sl_dead "$SL_THEIRS")"
kill "$SL_THEIRS" 2>/dev/null
check_eq "close: its entry is gone" 0 "$(sl_has theirs)"
sl_lane l3 "done"
sl_serve disposed l3
out="$(sl dispose --repo "$SL_SHOP" --lane l3 --yes)"
check "the agents of the lane are released" "DISPOSED l3" "$out"
check_eq "dispose: the server of the lane is stopped" dead "$(sl_dead "$SL_PID")"
kill "$SL_PID" 2>/dev/null
check_eq "dispose: its entry is gone" 0 "$(sl_has disposed)"
# the watcher of run ends within 2 s of its program
sleep 2.5

rm -rf "${SL_TMP:?}"
