#!/usr/bin/env bash
# _reviewposts.sh -- shared setup of the section-reviewposts*.sh files; each sources it. Not runnable standalone.
# Each section gets its own scratch repository: a tick and its view read every lane of the repository, so
# one repository for all of them made these tests run into the section time limit on a loaded host.
#   rp_end    removes the scratch folder and the helpers
RP_TMP="$(mktemp -d)"
RP_REPO="$RP_TMP/repo"
git init -q -b main "$RP_REPO" && git -C "$RP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$RP_REPO" branch feat/rp
RP_HEAD="$(git -C "$RP_REPO" rev-parse feat/rp)"
RP_DIR="$RP_REPO/.git/herdr-graph"
RP_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$RP_TMP/state" XDG_CONFIG_HOME="$RP_TMP/config"
RP_PR="https://github.com/o/r/pull/5"
rp() { local s="$1"; shift; (cd "$RP_REPO" && env -u HERDR_GRAPH_IN_TICK ${RP_QUIET:+HERDR_GRAPH_IN_TICK=1} HERDR_GRAPH_GH_PER_MIN=0 PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$RP_TMP" GH_STUB_DIR="$RP_TMP" GRAPH_GH="$FIX/stub-gh/gh" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
rpl() { yq -o=json "$RP_DIR/$1.yaml" | jq -r "$2"; }
rpp() { yq -o=json "$PLUGIN/patterns/$1.yaml" | jq -r "$2"; }
rpn() { rp lane node --repo "$RP_REPO" "$@" >/dev/null; }
# a fixture's write with no tick after it: each lane.sh write runs a whole engine tick, most of the time of
# these tests. Only for a write whose state no check reads before a later write or tick of the lane
rpq() { RP_QUIET=1 rp "$@"; }
rpnq() { rpq lane node --repo "$RP_REPO" "$@" >/dev/null; }
rpready() { rp ready --repo "$RP_REPO" --lane "$1"; }
printf '%s' '{"tabs":{}}' >"$RP_TMP/state.json"
printf '{"%s": {"url": "%s", "state": "OPEN", "isDraft": true, "headRefOid": "%s"}}' "$RP_PR" "$RP_PR" "$RP_HEAD" >"$RP_TMP/gh.json"
echo "# Draft" >"$RP_TMP/posting.md"
# shellcheck disable=SC2016  # backquotes of the summary text
printf '## Review: x\n\n**1 finding:** 0 critical, 1 major, 0 minor.\n\n<details>\n<summary>🤖 Prompt for AI Agents (all findings)</summary>\n\n```\nYou are fixing review findings on pull request #5.\n```\n\n</details>\n' >"$RP_TMP/summary.md"
rp session set --key pane --value w1:p1 >/dev/null

# a pair lane at its first review round: the implementer opened the draft pull request
rpround() { # lane result
    rpnq --lane "$1" --node impl --status "done" --result pass
    rpnq --lane "$1" --node tests --status "done" --result pass
    rpn --lane "$1" --node review --status "done" --result "$2" --ref "$RP_TMP/posting.md"
}
rplane() { # lane pattern [pr]
    rpq lane new --repo "$RP_REPO" --lane "$1" --pattern "$2" --idea x --gate true --branch feat/rp >/dev/null
    [ -z "${3:-}" ] || rpq lane set --repo "$RP_REPO" --lane "$1" --key pr --value "$3" >/dev/null
}
rpown() { yq -i '.owned = [{"n": 1, "kind": "workspace", "status": "owned", "workspace": "w2", "path": "'"$RP_REPO"'"}]' "$RP_DIR/$1.yaml"; }
rpbrief() { find "$RP_DIR/reports" -name "$1-$2-[0-9]*T[0-9]*.brief.md" | LC_ALL=C sort | tail -1; }
rp_end() {
    export XDG_STATE_HOME="$RP_STATE_OLD"
    rm -rf "${RP_TMP:?}"
    unset -f rp rpq rpl rpp rpn rpnq rpready rpround rplane rpown rpbrief
}
