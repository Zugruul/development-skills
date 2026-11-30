#!/usr/bin/env bash
# section-states.sh -- sourced by run-tests.sh; do not run standalone.
# A lane's states. A merged, finished lane stays in DONE, with its worktree and agent, also
# while its agent is live; engine.sh close (auto-close or the yes) moves it to CLOSED.

declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

U_TMP="$(mktemp -d)"
U_REPO="$U_TMP/repo"
git init -q -b main "$U_REPO" && git -C "$U_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env\n' >>"$U_REPO/.git/info/exclude"
export XDG_CONFIG_HOME="$U_TMP/config"
u() { local s="$1"; shift; (cd "$U_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$U_TMP" GH_STUB_DIR="$U_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
U_DIR="$U_REPO/.git/herdr-graph"
ulf() { if [ -f "$U_DIR/$1.yaml" ]; then printf '%s' "$U_DIR/$1.yaml"; else printf '%s' "$U_DIR/closed/$1.yaml"; fi; }
ul() { yq -r "$2" "$(ulf "$1")"; }
ust() { printf '%s' "$1" >"$U_TMP/state.json"; : >"$U_TMP/calls.log"; }
ugh() { printf '%s' "$1" >"$U_TMP/gh.json"; }
upr() { jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --arg h "${4:-}" '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, reviewDecision: "", headRefName: $b, headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}'; }
usec() { u status --json --repo "$U_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l) | .section'; }
isfile() { [ -f "$1" ] && echo 1 || echo 0; }
isdir() { [ -d "$1" ] && echo 1 || echo 0; }
ucalls() { cat "$U_TMP/calls.log"; }
# an agent as herdr lists it: name, workspace, kind, state, session id
uag() { jq -cn --arg n "$1" --arg w "$2" --arg k "$3" --arg s "$4" --arg id "$5" --arg cwd "$U_TMP/wt-${2#w-}" \
    '{($n): ({name: $n, pane_id: "\($w):\($n)", workspace_id: $w, agent: $k, agent_status: $s, cwd: $cwd}
        + (if $id != "" then {agent_session: {source: "x", agent: $k, kind: "id", value: $id}} else {} end))}'; }
uagents() { jq -cs '{agents: (add // {})}'; }
# a solo lane on its own worktree, every node done, its pull request recorded; status stays open
ulane() { # lane pr-number
    git -C "$U_REPO" worktree add -q -b "feat/$1" "$U_TMP/wt-$1" main
    git -C "$U_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    u lane new --repo "$U_REPO" --lane "$1" --pattern solo --idea "idea of $1" --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    u lane node --repo "$U_REPO" --lane "$1" --node impl --status "done" --result pass --agent "claude-$1" >/dev/null
    u lane node --repo "$U_REPO" --lane "$1" --node tests --status "done" --result pass >/dev/null
    u lane set --repo "$U_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
}
umerged() { # lane pr-number [state]
    ugh "{\"https://github.com/o/r/pull/$2\": $(upr "$2" "feat/$1" "${3:-MERGED}" "$(git -C "$U_TMP/wt-$1" rev-parse HEAD)")}"
}
urow() { grep -n -- "$1" <<<"$(u panel --frame --width 90)" | head -1 | cut -d: -f1; }
uclick() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
ust '{}'; ugh '{}'

echo "== DONE: an unmet extra criterion or an open user question holds the lane =="
ulane a 1
umerged a 1
u lane done-extra --repo "$U_REPO" --lane a --text "live check after a restart" >/dev/null
ust "$(uag claude-a w-a claude idle sess-a | uagents)"
jq -cn --argjson p "$(upr 1 feat/a MERGED)" '{fetched: 1, lanes: {a: [$p]}}' >"$U_DIR/prs.json"
check "an unmet extra criterion never holds a merge: MERGED" "merged" "$(usec a)"
out="$(u lane set --repo "$U_REPO" --lane a --key status --value "done" 2>&1)"; rc=$?
check_rc "status done is refused" 6 "$rc"
check "naming the criterion" "unmet extra done: live check after a restart" "$out"
check_absent "with no merged-early question" "MERGED-EARLY" "$out"
check "its status stays open" "open" "$(ul a 'with(select(.recorded_done != null and .state != "closed"); .state = "done") | with(select(.state != "done" and .state != "closed"); .state = "open") | .state')"
check "the text status lists the criterion" "open: live check after a restart" "$(u status --text --repo "$U_REPO")"
u lane done-extra --repo "$U_REPO" --lane a --met 1 >/dev/null
u lane ask --repo "$U_REPO" --lane a --kind human --text "ship it?" >/dev/null
check "an open user question refuses done too" "NOT DONE" "$(u lane set --repo "$U_REPO" --lane a --key status --value "done" 2>&1)"
u lane answer --repo "$U_REPO" --lane a --text yes >/dev/null
u lane set --repo "$U_REPO" --lane a --key status --value "done" >/dev/null
u lane done-extra --repo "$U_REPO" --lane a --text "second check" >/dev/null
check "a new criterion reopens a done lane" "open" "$(ul a 'with(select(.recorded_done != null and .state != "closed"); .state = "done") | with(select(.state != "done" and .state != "closed"); .state = "open") | .state')"
u lane done-extra --repo "$U_REPO" --lane a --met 2 >/dev/null

echo "== DONE: the panel's [x] only asks the orchestrator =="
ust "$(uag graph w-graph claude idle "" | uagents)"
r="$(urow "a  solo")"
{ uclick 88 "$r"; uclick 82 "$r"; } | u panel --frame --width 90 --feed >/dev/null
check "the panel asks the owner" "agent prompt graph Clean up lane a" "$(ucalls)"
check "and moves nothing" "1" "$(isfile "$U_DIR/a.yaml")"
check "the worktree stays" "1" "$(isdir "$U_TMP/wt-a")"

echo "== states: unmerged and unfinished lanes do not move =="
ulane notyet 3
umerged notyet 3 OPEN
u engine tick --repo "$U_REPO" >/dev/null 2>&1
check "an open pull request leaves the status open" "open" "$(ul notyet 'with(select(.recorded_done != null and .state != "closed"); .state = "done") | with(select(.state != "done" and .state != "closed"); .state = "open") | .state')"
ulane unfinished 4
umerged unfinished 4
u lane node --repo "$U_REPO" --lane unfinished --node tests --status waiting >/dev/null

echo "== states: no automatic close is left =="
check_rc "there is no autoclose on/off key" 2 "$(u session set --key autoclose --value on >/dev/null 2>&1; echo $?)"
check_absent "no script closes a lane by itself" "auto_close" "$(cat "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh)"
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "orchestrate: a finished lane stays in DONE" "stays in DONE" "$orch"
check "orchestrate: a side merge is a note" "SIDE-MERGE" "$orch"
check_absent "orchestrate: no automatic close" "AUTOCLOSE" "$orch"
check_absent "README: no toggle for it" "--key autoclose" "$(cat "$PLUGIN/README.md")"

git -C "$U_REPO" worktree prune 2>/dev/null
rm -rf "$U_TMP"
unset XDG_CONFIG_HOME
unset -f u ulf ul ust ugh upr usec isfile isdir ucalls uag uagents ulane umerged urow uclick
