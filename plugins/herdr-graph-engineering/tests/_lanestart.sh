#!/usr/bin/env bash
# _lanestart.sh -- shared helpers of the lanestart sections and section-lanetrust.sh; sourced after _startresume.sh and
# _startjob.sh, not run. The tick waits for no job here.
export HERDR_GRAPH_LANE_SETTLE=1
# a git that makes no worktree while $L_TMP/git-hold is there (300 s at most)
cat >"$L_BIN/git" <<SH
#!/usr/bin/env bash
i=0
case " \$* " in *" worktree add "*) while [ -e "$L_TMP/git-hold" ] && [ "\$i" -lt 3000 ]; do sleep 0.1; i=\$((i + 1)); done ;; esac
exec "$(command -v git)" "\$@"
SH
chmod +x "$L_BIN/git"
# qlane LANE [COND]: a queued lane with a branch, written with no tick
qlane() {
    git -C "$L_REPO" branch "feat/$1" main
    lw new --lane "$1" --pattern solo --idea "build the $1 thing" --gate true --branch "feat/$1" --queued --after "${2:-now}" --path "$L_TMP/wt-$1"
}
# qst JSON: the stub's state, with real Herdr's rules, and no answer held back from before
qst() { rm -f "${L_TMP:?}/stopped" "${L_TMP:?}/git-hold"; jst "$1"; }
# qrun LANE: its implementer runs (60 s at most), then nothing of it works any more
qrun() { jwait "$1" running 600; jidle; }
# qpid LANE: the process that makes its worktree, or 0
qpid() { ll "$1" '.queue.claim.pid // 0'; }
# qmade LANE: how many worktree creates and opens were asked for, and how many workspaces are on its checkout
qmade() {
    printf '%s %s' "$(grep -cE "^worktree (create|open) .*(feat/$1|wt-$1) " "$L_TMP/calls.log")" \
        "$(jq --arg c "$L_TMP/wt-$1" '[(.workspaces // [])[] | select(.worktree.checkout_path == $c)] | length' "$L_TMP/state.json")"
}
qowned() { ll "$1" '[.owned[] | select((.kind == "worktree" or .kind == "workspace") and .status == "owned") | .kind + " " + .workspace] | join("|")'; }
# qwait FILTER LANE [TENTHS]: until the yq filter of the lane file is true
qwait() { local i=0; while [ "$i" -lt "${3:-300}" ] && [ "$(ll "$2" "$1" 2>/dev/null)" != true ]; do sleep 0.1; i=$((i + 1)); done; }
# qstopped: nothing of a start that was stopped runs any more. jidle would wait its full time: a job that is
# killed leaves its slot, which the next start takes
qstopped() {
    local i=0 q=0
    while [ "$i" -lt 600 ] && [ "$q" -lt 10 ]; do
        if pgrep -f "engine.sh .*$L_REPO" >/dev/null 2>&1; then q=0; else q=$((q + 1)); fi
        sleep 0.1; i=$((i + 1))
    done
}
qview() { jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2" "$L_DIR/view.json"; }
qend() { unset HERDR_GRAPH_LANE_SETTLE; unset -f qstopped qlane qst qrun qpid qmade qowned qwait qview; jend; }
