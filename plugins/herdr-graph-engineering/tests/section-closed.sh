#!/usr/bin/env bash
# section-closed.sh -- sourced by run-tests.sh; do not run standalone.
# The CLOSED section: lane.sh clear (closed lanes only, moved to closed/cleared/), status.sh
# --json with the closed lanes of every repository, ghfacts.sh never asking for a closed lane's pull
# requests until they are final, and restore.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
CA="$C_TMP/repo-a" CB="$C_TMP/repo-b"
for r in "$CA" "$CB"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
cg() { local s="$1"; shift; (cd "$CA" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$C_TMP/config" bash "$SC/$s.sh" "$@"); }
cst() { printf '%s' "$1" >"$C_TMP/state.json"; : >"$C_TMP/calls.log"; }
dir_of() { printf '%s/herdr-graph' "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"; }
DA="$(dir_of "$CA")" DB="$(dir_of "$CB")"
# Both repositories have a workspace open in Herdr, so status.sh reads both.
WS="{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"agent_status\":\"idle\"}},\"workspaces\":[{\"workspace_id\":\"w1\",\"worktree\":{\"repo_root\":\"$CA\"}},{\"workspace_id\":\"w2\",\"worktree\":{\"repo_root\":\"$CB\"}}]}"
cst "$WS"
# a closed lane's closing time, set by hand so the order is known
closed_at() { # repo dir, lane, time
    local f
    f="$(dir_of "$1")/closed/$2.yaml"
    yq -i ".history += [\"$3 lane closed\"]" "$f"
}

echo "== closed: lane.sh clear =="
cg lane new --repo "$CA" --lane open-one --pattern investigate --idea a >/dev/null
cg lane new --repo "$CA" --lane gone-one --pattern investigate --idea b >/dev/null
lane_close_fixture cg "$CA" gone-one >/dev/null
out="$(cg lane clear --repo "$CA" --lane open-one 2>&1)"; rc=$?
check_rc "clear refuses an open lane" 6 "$rc"
check "and says it is not closed" "NOT CLOSED: open-one" "$out"
check "the open lane's file stays" "1" "$([ -f "$DA/open-one.yaml" ] && echo 1 || echo 0)"
out="$(cg lane clear --repo "$CA" --lane ../open-one 2>&1)"; rc=$?
check_rc "clear refuses a lane name that is not a slug" 2 "$rc"
check "the open lane is still there" "1" "$([ -f "$DA/open-one.yaml" ] && echo 1 || echo 0)"
out="$(cg lane clear --repo "$CA" --lane gone-one)"
check "clear moves a closed lane to closed/cleared/" "CLEARED gone-one $DA/closed/cleared/gone-one.yaml" "$out"
check "it is no longer in closed/" "0" "$([ -f "$DA/closed/gone-one.yaml" ] && echo 1 || echo 0)"
check "the file is kept" "gone-one" "$(yq -r .lane "$DA/closed/cleared/gone-one.yaml")"
check_absent "list --all no longer shows a cleared lane" "gone-one" "$(cg lane list --repo "$CA" --all)"
cg lane new --repo "$CA" --lane gone-one --pattern investigate --idea c >/dev/null
lane_close_fixture cg "$CA" gone-one >/dev/null
out="$(cg lane clear --repo "$CA" --lane gone-one)"
check "a second lane of the same name keeps the first one's file" "$DA/closed/cleared/gone-one.2.yaml" "$out"
check "both are kept" "b c" "$(yq -r .idea "$DA/closed/cleared/gone-one.yaml") $(yq -r .idea "$DA/closed/cleared/gone-one.2.yaml")"
check_rc "clear without --lane is a usage error" 2 "$(cg lane clear --repo "$CA" >/dev/null 2>&1; echo $?)"

echo "== closed: status.sh =="
# repo A: open-one (working), shipped (done, owner graph), old-a (closed); repo B: old-b (closed)
cg lane new --repo "$CA" --lane shipped --pattern investigate --idea d >/dev/null
lane_done "$DA/shipped.yaml"
cg lane set --repo "$CA" --lane shipped --key owner --value graph >/dev/null
cg lane new --repo "$CA" --lane old-a --pattern investigate --idea e >/dev/null
cg lane set --repo "$CA" --lane old-a --key branch --value feat/old-a >/dev/null
lane_close_fixture cg "$CA" old-a >/dev/null
closed_at "$CA" old-a 2026-11-20T10:00:00Z
cg lane new --repo "$CB" --lane old-b --pattern solo --idea f --gate "npm test" >/dev/null
lane_close_fixture cg "$CB" old-b >/dev/null
closed_at "$CB" old-b 2026-11-21T10:00:00Z
js="$(cg status --json)"
check "closed lanes are in --json, section closed" "old-a old-b" "$(jq -r '[.[] | select(.section == "closed") | .lane] | sort | join(" ")' <<<"$js")"
check "from every repository" "$CB" "$(jq -r '.[] | select(.lane == "old-b") | .root' <<<"$js")"
check "each lane says when it closed" "2026-11-21T10:00:00Z" "$(jq -r '.[] | select(.lane == "old-b") | .closed' <<<"$js")"
check "open lanes keep their sections" "done working" "$(jq -r '[.[] | select(.section != "closed") | .section] | sort | join(" ")' <<<"$js")"
check_absent "--text keeps closed lanes out of the open sections" "old-a" "$(cg status --text | sed '/^CLOSED/,$d')"
check "and names them under CLOSED" "old-a" "$(cg status --text | sed -n '/^CLOSED/,$p')"
check_absent "--line does not count them" "🟢 3" "$(cg status --line)"
check "--line still counts the done lane" "🟢 1" "$(cg status --line)"
check "a lane without a question has an empty question, not null" "ok" "$(cg status --json | jq -r '.[] | select(.lane == "open-one") | if .question == "" then "ok" else "got \(.question)" end')"

echo "== closed: pull requests of closed lanes =="
GHD="$C_TMP/gh" && mkdir -p "$GHD"
cpr() { jq -cn --argjson n "$1" --arg s "$2" '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, reviewDecision: ""}'; }
printf '[%s]' "$(cpr 31 OPEN)" >"$GHD/head-feat_old-a.json"
cfetch() { (cd "$CA" && GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$GHD" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" bash "$SC/ghfacts.sh" fetch --repo "$CA" --repo "$CB" >/dev/null 2>&1); }
# the engine never reads a closed lane's pull request (E.1): its last facts stay in the file
cg lane facts --repo "$CA" --lane old-a --closed --key pr --value "$(cpr 31 MERGED)" >/dev/null
(cd "$CA" && GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$GHD" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" bash "$SC/engine.sh" tick --repo "$CA" >/dev/null 2>&1)
check_absent "a closed lane's pull request is not read" "head feat/old-a" "$(cat "$GHD/gh.log" 2>/dev/null)"
: >"$GHD/gh.log"
cfetch
check_absent "once every pull request is final, it is not asked again" "feat/old-a" "$(cat "$GHD/gh.log")"

echo "== closed: restore.sh =="
RS="$C_TMP/rs" && mkdir -p "$RS"
RR="$RS/repo"
git init -q -b main "$RR" && git -C "$RR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
rs() { local s="$1"; shift; (cd "$RR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$RS" GH_STUB_DIR="$RS" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$C_TMP/config" bash "$SC/$s.sh" "$@"); }
rsl() { yq -r "$2" "$RR/.git/herdr-graph/$1.yaml"; }
# a solo lane on its own worktree, its node impl running with a recorded agent
rslane() { # lane
    git -C "$RR" worktree add -q -b "feat/$1" "$RS/wt-$1" main
    git -C "$RS/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    rs lane new --repo "$RR" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    jq -cn --arg l "$1" --arg c "$RS/wt-$1" '{agents: {a: {name: "claude-\($l)", pane_id: "w-\($l):p2", workspace_id: "w-\($l)", agent: "claude", agent_status: "idle", cwd: $c, agent_session: {kind: "id", value: "sess-\($l)"}}}}' >"$RS/state.json"
    rs lane node --repo "$RR" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null
}
rsclose() { # lane [old]: closed (old: an old file closed while open), its checkout removed
    if [ "${2:-}" = old ]; then lane_closed_file "$RR" "$1"; else lane_close_fixture rs "$RR" "$1" >/dev/null; fi
    git -C "$RR" worktree remove "$RS/wt-$1"
}
rsstate() { printf '%s' "$1" >"$RS/state.json"; : >"$RS/calls.log"; }

rslane op
rs lane set --repo "$RR" --lane op --key cleanup --value declined >/dev/null
rsclose op old
rsstate '{"busy": 2}'
out="$(rs restore --repo "$RR" --lane op 2>&1)"
check "an old lane closed while open comes back open" "RESTORED op open" "$out"
check "a busy new pane is retried until the agent starts" "AGENT claude-op (claude, session sess-op)" "$out"
check "three starts: two busy, one accepted" "3" "$(grep -c '^agent start claude-op ' "$RS/calls.log")"
check "a lane restored open is not paused" "none" "$(rsl op '.paused // "none"')"
rs lane node --repo "$RR" --lane op --node impl --status "done" --result pass >/dev/null
rs lane node --repo "$RR" --lane op --node tests --status "done" --result pass >/dev/null
rs lane set --repo "$RR" --lane op --key pr --value https://github.com/o/r/pull/9 >/dev/null
jq -cn --arg h "$(git -C "$RS/wt-op" rev-parse HEAD)" '{"https://github.com/o/r/pull/9": {number: 9, url: "https://github.com/o/r/pull/9", state: "MERGED", isDraft: false, headRefName: "feat/op", headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}}' >"$RS/gh.json"
# the timer's fetcher reads it first: the tick reads only the facts cache
rs ghfacts fetch --repo "$RR" >/dev/null 2>&1
rs engine tick --repo "$RR" >/dev/null 2>&1
check "after its pull request merges it settles: merged, then done" "merged" "$(rsl op .state | sed 's/^done$/merged/')"

rslane dn
lane_done "$RR/.git/herdr-graph/dn.yaml"
rsclose dn
rsstate '{"busy": 99}'
out="$(HERDR_GRAPH_RESTORE_WAIT=1 rs restore --repo "$RR" --lane dn 2>&1)"
check "a lane restored as done is paused, so auto-close does not close it again" "restored by the user" "$(rsl dn .paused.text)"
check "a pane that stays busy ends at the time limit, with herdr's error" "AGENT NOT RESTORED: herdr agent start claude-dn failed" "$out"
check "the error is named" "agent_pane_busy" "$out"

# what cleanup leaves behind: a record folder with only another tool's files in it
rslane lo
LOA="$(git -C "$RS/wt-lo" rev-parse --path-format=absolute --git-dir)"
rsclose lo
mkdir -p "$LOA/reviewr/index-1"
rsstate '{}'
out="$(rs restore --repo "$RR" --lane lo 2>&1)"
check "restore with a leftover record folder makes the worktree" "WORKTREE $RS/wt-lo w-new1" "$out"
check "another tool's data in the leftover record folder is kept" "1" "$([ -d "$LOA/reviewr/index-1" ] && echo 1 || echo 0)"

# a checkout deleted by hand: only the lane's own stale record goes, so the worktree is made again
rslane hd
rslane bystander
BYA="$(git -C "$RS/wt-bystander" rev-parse --path-format=absolute --git-dir)"
lane_close_fixture rs "$RR" hd >/dev/null
rm -rf "$RS/wt-hd" "$RS/wt-bystander"
rsstate '{}'
out="$(rs restore --repo "$RR" --lane hd 2>&1)"
check "a checkout deleted by hand is made again" "WORKTREE $RS/wt-hd w-new1" "$out"
check "another worktree's record is not pruned" "1" "$([ -f "$BYA/gitdir" ] && echo 1 || echo 0)"

# the same, with another tool's files in the lane's own record: nothing is deleted
rslane kp
KPA="$(git -C "$RS/wt-kp" rev-parse --path-format=absolute --git-dir)"
lane_close_fixture rs "$RR" kp >/dev/null
rm -rf "$RS/wt-kp"
mkdir -p "$KPA/reviewr/index-1"
rsstate '{}'
out="$(rs restore --repo "$RR" --lane kp 2>&1)"; rc=$?
check_rc "the lane's own record with foreign files stops the worktree" 1 "$rc"
check "and is named" "LEFTOVER $KPA (holds: " "$out"
check "with what it holds" "reviewr/" "$out"
check "and is kept" "1" "$([ -d "$KPA/reviewr/index-1" ] && [ -f "$KPA/gitdir" ] && echo 1 || echo 0)"
check_absent "no worktree is attempted" "worktree create" "$(cat "$RS/calls.log")"
unset -f rs rsl rslane rsclose rsstate
rm -rf "$C_TMP"
