#!/usr/bin/env bash
# _donereopen.sh -- the fixtures of section-donereopen.sh, section-donereopenuser.sh and
# section-donereopenmerged.sh (sourced by them): lanes that are DONE, with no pull request or with a merged one. drend removes them.
# shellcheck disable=SC2034
DR_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DR_REPO="$DR_TMP/repo"
git init -q -b main "$DR_REPO" && git -C "$DR_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
DR_DIR="$DR_REPO/.git/herdr-graph"
printf '{}' >"$DR_TMP/state.json"
dr() { local s="$1"; shift; (cd "$DR_REPO" && unset HERDR_GRAPH_IN_TICK && { [ -z "${DR_QUIET:-}" ] || export HERDR_GRAPH_IN_TICK=1; } && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_CLOSE_ON_MERGE=off XDG_CONFIG_HOME="$DR_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$DR_TMP" GH_STUB_DIR="$DR_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
drl() { local f="$DR_DIR/$1.yaml"; [ -f "$f" ] || f="$DR_DIR/closed/$1.yaml"; yq -r "$2" "$f"; }
# a lane write with no tick of its own: the test ticks once after its writes
drn() { DR_QUIET=1 dr lane node --repo "$DR_REPO" --lane "$1" --node "$2" --status "$3" "${@:4}" >/dev/null 2>&1; }
drx() { DR_QUIET=1 dr lane done-extra --repo "$DR_REPO" --lane "$1" "${@:2}" >/dev/null; }
drtick() { dr engine tick --repo "$DR_REPO" 2>&1; }
# the lane became done a while ago: the times in a lane file have whole seconds
drage() { yq -i '.state_since = "2000-01-02T00:00:00Z"' "$DR_DIR/$1.yaml"; }
drgh() { # lane number state: the own pull request of the lane in the GitHub facts cache
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg s "$3" '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergeable: "MERGEABLE", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "x"}} | {(.url): .}' >"$DR_TMP/gh.json"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' "$DR_TMP/gh.json" >"$DR_DIR/gh-facts.json"
}
dradopt() { # lane: an adopted lane whose work passed: DONE, with no pull request
    DR_QUIET=1 dr lane new --repo "$DR_REPO" --lane "$1" --pattern adopt --idea x --gate true --branch "feat/$1" >/dev/null
    yq -i '.adopted = true' "$DR_DIR/$1.yaml"
    drn "$1" work running --agent "claude-$1"
    drn "$1" work "done" --result pass --ref report.md
    drtick >/dev/null
    drage "$1"
}
drmerged() { # lane number: a pair lane whose pull request merged and that is done
    DR_QUIET=1 dr lane new --repo "$DR_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" >/dev/null
    DR_QUIET=1 dr lane set --repo "$DR_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    drn "$1" impl "done" --result pass
    drgh "$1" "$2" MERGED
    drtick >/dev/null
    yq -i '.state = "done"' "$DR_DIR/$1.yaml"
    drage "$1"
}
# the history lines from the move that opened the lane again
drafter() { drl "$1" '.history | join("\n")' | sed -n '/state done -> /,$p'; }
drend() {
    stop_loops
    rm -rf "${DR_TMP:?}"
    unset -f dr drl drn drx drtick drage drgh dradopt drmerged drafter
}
