#!/usr/bin/env bash
# section-finishagree.sh -- sourced by run-tests.sh; do not run standalone.
# The engine and finish_owner (src/afk.sh, the view's finish field) agree: for each combination of
# auto-done, close-on-merge and a pause (a merged lane) and of auto-close, close-on-merge and a pause
# (a done lane), one real engine tick moves the lane on exactly when finish_owner, asked for the
# settings only as the engine asks it, says "engine". Close-on-merge is set on each call here.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

X_TMP="$(mktemp -d)"
X_REPO="$X_TMP/repo"
git init -q -b main "$X_REPO" && git -C "$X_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$X_TMP/config"
x() { local s="$1"; shift; (cd "$X_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_PLUGIN_ID && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$X_TMP" GH_STUB_DIR="$X_TMP" HERDR_ENV=1 NO_COLOR=1 && gh_run "$s" "$@"); }
X_DIR="$X_REPO/.git/herdr-graph"
xl() { local f="$X_DIR/$1.yaml"; [ -f "$f" ] || f="$X_DIR/closed/$1.yaml"; yq -r "$2" "$f"; }
xagent() { # lane state: its agent as herdr lists it
    jq -cn --arg l "$1" --arg s "$2" --arg c "$X_TMP/wt-$1" '{agents: {a: {name: "claude-\($l)", pane_id: "w-\($l):p2", workspace_id: "w-\($l)", agent: "claude", agent_status: $s, cwd: $c, agent_session: {kind: "id", value: "sess-\($l)"}}}}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"; }
# a finished solo lane with its merged pull request, on its own worktree, its agent idle
xlane() { # lane pr-number
    git -C "$X_REPO" worktree add -q -b "feat/$1" "$X_TMP/wt-$1" main
    git -C "$X_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    x lane new --repo "$X_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    xagent "$1" idle
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node tests --status "done" --result pass >/dev/null
    x lane set --repo "$X_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    jq -cn --arg u "https://github.com/o/r/pull/$2" --arg b "feat/$1" --arg h "$(git -C "$X_TMP/wt-$1" rev-parse HEAD)" --argjson n "$2" \
        '{($u): {number: $n, url: $u, state: "MERGED", isDraft: false, headRefName: $b, headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}}' >"$X_TMP/gh.json"
}

echo "== finishagree: the engine and finish_owner agree (auto-done, auto-close, close-on-merge, paused) =="
# xfo LANE COM: finish_owner (settings only, as the engine asks it) for the lane as its file is now
xfo() {
    # shellcheck disable=SC2016  # the inner script expands its own arguments
    HERDR_GRAPH_CLOSE_ON_MERGE="$2" bash -c '
        HERE="$1/scripts"; . "$HERE/src/common.sh"; . "$HERE/src/state.sh"; . "$HERE/src/afk.sh"; . "$HERE/src/done.sh"
        finish_owner "$(lane_session "" graph)" "$2" "$3" "$4" settings' _ "$PLUGIN" "$X_REPO" "$1" "$(yq -o=json '.' "$X_DIR/$1.yaml")" 2>&1
}
# xagree STATE LANE AD AC COM PZ: the lane, brought to STATE with every setting off, then the settings
# given; one tick moves it on exactly when finish_owner says "engine"
xagree() {
    local st="$1" l="$2" ad="$3" ac="$4" com="$5" pz="$6" fo moved=no want=no
    x session autodone off --repo "$X_REPO" --lane "$l" >/dev/null; x session autoclose off --repo "$X_REPO" --lane "$l" >/dev/null
    HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    if [ "$st" = "done" ]; then
        x dispose --repo "$X_REPO" --lane "$l" --yes >/dev/null 2>&1
        HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    fi
    check_eq "$l: starts $st" "$st" "$(xl "$l" .state)"
    x session autodone "$ad" --repo "$X_REPO" --lane "$l" >/dev/null; x session autoclose "$ac" --repo "$X_REPO" --lane "$l" >/dev/null
    [ "$pz" = 0 ] || x engine pause --repo "$X_REPO" --lane "$l" --text "hold it" >/dev/null
    fo="$(xfo "$l" "$com")"
    case "$fo" in engine*) want=yes ;; esac
    HERDR_GRAPH_CLOSE_ON_MERGE="$com" x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    [ "$(xl "$l" .state)" = "$st" ] || moved=yes
    check_eq "$l ($st, auto-done $ad, auto-close $ac, close-on-merge $com, paused $pz; finish_owner: $fo): the engine moves it on exactly when finish_owner says engine" "$want" "$moved"
}
i=0
for st in merged "done"; do
    for set in on off; do
        for com in on off; do
            for pz in 0 1; do
                i=$((i + 1))
                xlane "fa$i" "$((40 + i))"
                if [ "$st" = merged ]; then xagree "$st" "fa$i" "$set" off "$com" "$pz"; else xagree "$st" "fa$i" off "$set" "$com" "$pz"; fi
            done
        done
    done
done

rm -rf "${X_TMP:?}"
unset XDG_CONFIG_HOME
unset -f x xl xagent xlane xfo xagree
unset i st set com pz
