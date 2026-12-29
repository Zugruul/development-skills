#!/usr/bin/env bash
# _startresume.sh -- shared setup of section-startresume.sh and section-startguard.sh; sourced, not run.
# A copy of the plugin whose start can be stopped at one call, as a tick's watchdog stops it.
L_TMP="$(mktemp -d)"
L_REPO="$L_TMP/repo" L_DIR="$L_TMP/repo/.git/herdr-graph"
git init -q -b main "$L_REPO" && git -C "$L_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# a copy of the plugin whose lane.sh, brief.sh and sed can stop the start that calls them, as a tick's
# watchdog does: L_STOP="<before|after> <text of the call>" kills the claim's process once (kill -9);
# L_CLAIM names that claim (the node's; .queue.claim.pid: the job that makes a lane's worktree)
L_PLUG="$L_TMP/plugin" L_BIN="$L_TMP/bin"
mkdir -p "$L_PLUG" "$L_BIN"
for x in "$PLUGIN"/*; do case "${x##*/}" in scripts) cp -R "$x" "$L_PLUG/scripts" ;; tests | panel) ;; *) ln -s "$x" "$L_PLUG/${x##*/}" ;; esac; done
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$L_BIN/$k"; chmod +x "$L_BIN/$k"; done
cat >"$L_TMP/stop.sh" <<'SH'
# sourced by a wrapper: NAME, REAL and the call's arguments
hit=""
case "${L_STOP:-}" in "before "* | "after "*)
    [ -e "$L_STOPPED" ] || case "$NAME $*" in *"${L_STOP#* }"*) hit="${L_STOP%% *}" ;; esac ;;
esac
stop() { : >"$L_STOPPED"; kill -9 "$(yq -r "${L_CLAIM:-.nodes.impl.claim.pid}" "$L_FILE")" 2>/dev/null; }
[ "$hit" != before ] || { stop; exit 1; }
"${REAL[@]}" "$@"; rc=$?
[ "$hit" != after ] || stop
exit "$rc"
SH
# shellcheck disable=SC2016  # the wrappers expand it
for s in lane brief; do
    mv "$L_PLUG/scripts/$s.sh" "$L_PLUG/scripts/$s-real.sh"
    printf '#!/usr/bin/env bash\nNAME=%s REAL=(bash "${BASH_SOURCE[0]%%/*}/%s-real.sh")\n. "%s/stop.sh"\n' "$s" "$s" "$L_TMP" >"$L_PLUG/scripts/$s.sh"
done
printf '#!/usr/bin/env bash\nNAME=sed REAL=(%q)\n. "%s/stop.sh"\n' "$(command -v sed)" "$L_TMP" >"$L_BIN/sed"; chmod +x "$L_BIN/sed"
ls_() { local s="$1"; shift; (cd "$L_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$L_TMP/config" PATH="$FIX/stub-herdr:$L_BIN:$PATH" HERDR_STUB_DIR="$L_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_BRIEF_SETTLE="${L_SETTLE:-0}" HERDR_GRAPH_TEST_SKEW="${L_SKEW:-0}" L_STOP="${L_STOP:-}" L_STOPPED="$L_TMP/stopped" L_FILE="${L_FILE:-}" L_CLAIM="${L_CLAIM:-}" bash "$L_PLUG/scripts/$s.sh" "$@"); }
lw() { (cd "$L_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$1" --repo "$L_REPO" "${@:2}" >/dev/null 2>&1); }
ll() { yq -r "$2" "$L_DIR/$1.yaml"; }
lst() { printf '%s' "$1" >"$L_TMP/state.json"; : >"$L_TMP/calls.log"; }
ljq() { jq -c "$1" "$L_TMP/state.json" >"$L_TMP/s.json" && mv "$L_TMP/s.json" "$L_TMP/state.json"; }
llane() { # lane [pattern]
    lw new --lane "$1" --pattern "${2:-solo}" --idea "build the $1 thing" --gate true --branch "feat/$1"
    lw own --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$L_REPO"
}
ltick() { ls_ engine tick --repo "$L_REPO" --lane "$1" --no-gh --wait 2>&1; }
lcount() { grep -c "^$1" "$L_TMP/calls.log"; }
lneeds() { ls_ session show --session "${1:-graph}" --json 2>/dev/null | jq -r '[(.needs // [])[].title] | join("|")'; }

lstop() { # lane [pattern]: its start stopped right after the agent was recorded
    llane "$@"; rm -f "$L_TMP/stopped"
    L_STOP="after --kind agent --entry" L_FILE="$L_DIR/$1.yaml" ls_ engine start --repo "$L_REPO" --lane "$1" --node impl >/dev/null 2>&1
}
