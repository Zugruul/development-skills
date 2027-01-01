#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal brief text
# section-gatepolicybrief.sh -- sourced by run-tests.sh; do not run standalone.
# The gate policy reaches each agent by itself (src/gatepolicy.sh gp_brief): with a set policy, the brief
# of an agent that can run tests has one "## Tests here and on GitHub" section, read when the brief is
# made; with none, the brief is the brief of before, byte for byte. A follow-up (brief.sh send) gets it
# too. A change is not sent to agents that work now: the setting command names the lanes that have one.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_DIR="$P_REPO/.git/herdr-graph"
P_BIN="$P_TMP/bin" && mkdir -p "$P_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$P_BIN/$k"; chmod +x "$P_BIN/$k"; done
ps_() { local s="$1"; shift; (cd "$P_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$P_TMP/config" PATH="$FIX/stub-herdr:$P_BIN:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_INTERVAL=0 HERDR_CTL_INTERVAL=0 HERDR_GRAPH_BRIEF_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
pw() { (cd "$P_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$P_REPO" >/dev/null 2>&1); }
pset() { ps_ session setting gate-policy "$@" --session graph 2>&1; }
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$P_TMP/state.json"
ps_ session set --key pane --value w1:p1 >/dev/null
ps_ session set --key orchestrator --value graph >/dev/null
# plane LANE PATTERN: a lane with a checkout that the engine can start agents in
plane() {
    ps_ lane new --repo "$P_REPO" --lane "$1" --pattern "$2" --idea "build the thing" --gate "sleep 600" --branch "feat/x" --owner graph >/dev/null 2>&1
    mkdir -p "$P_TMP/co-$1"
    pw own --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$P_TMP/co-$1"
}
# pbrief LANE NODE: starts the node; prints its newest brief, the lane, the run and the time made the same for every lane
pbrief() {
    ps_ engine start --repo "$P_REPO" --lane "$1" --node "$2" >/dev/null 2>&1
    sed -e "s/$1/LANE/g" -e 's/[0-9]\{8\}T[0-9]\{6\}/TIME/g' -e 's/^Run id: .*/Run id: RUN/' -e 's/[0-9]\{10\}-[0-9]\{1,\}/RUN/g' \
        "$(find "$P_DIR/reports" -name "$1-$2-*.brief.md" | sort | tail -1)"
}
SEC="## Tests here and on GitHub"
psec() { awk -v h="$SEC" '$0 == h {on = 1; print; next} on && /^## / {exit} on'; }
ponly() { awk -v h="$SEC" '$0 == h {skip = 1; next} skip && /^## / {skip = 0} !skip' | grep -v '^$'; }
agent_of() { ps_ lane show --repo "$P_REPO" --lane "$1" --json | jq -r --arg n "$2" '.nodes[$n].agent // ""'; }
plast() { jq -j --arg a "$1" '[.agents[] | select(.name == $a)][0].last_prompt // ""' "$P_TMP/state.json"; }
pidle() { jq -c --arg a "$1" '(.agents[] | select(.name == $a)) |= (.agent_status = "idle")' "$P_TMP/state.json" >"$P_TMP/s" && mv "$P_TMP/s" "$P_TMP/state.json"; }

echo "== gate policy in briefs: with no set policy, no brief gets one word more =="
plane pdef pair
B_DEF="$(pbrief pdef impl)"
check "a brief was built" "## Brief" "$B_DEF"
check_absent "no set policy: no section" "Tests here and on GitHub" "$B_DEF"
A_DEF="$(agent_of pdef impl)"
check "the lane's agent is recorded" "pdef" "$A_DEF"
printf 'Fix the label too.\n' >"$P_TMP/f.md"
pidle "$A_DEF"
check "no set policy: a follow-up is sent" "SENT 19 bytes" "$(ps_ brief send --agent "$A_DEF" --file "$P_TMP/f.md" 2>&1)"
check_eq "and arrives as it is, byte for byte" "Fix the label too." "$(plast "$A_DEF")"

echo "== gate policy in briefs: a free text, word for word =="
TXT='No browser tests here: "they" overload $HOME & 100% of it \n; CI runs them | all'
out="$(pset custom --text "$TXT")"
check "the command names the open lane whose agent does not know it" "pdef (impl)" "$out"
check "and says when the agent gets it" "next brief" "$out"
plane ptext pair
B_TXT="$(pbrief ptext impl)"
check "the implementer's brief has the section" "$SEC" "$B_TXT"
check "with the user's words, unchanged" "$TXT" "$B_TXT"
check "the section adds only itself: the rest is the brief of before" same "$([ "$(ponly <<<"$B_TXT")" = "$(grep -v '^$' <<<"$B_DEF")" ] && echo same)"
check "the section is short" yes "$([ "$(psec <<<"$B_TXT" | wc -l)" -le 8 ] && echo yes)"
check_eq "it is there once" 1 "$(grep -c "^$SEC\$" <<<"$B_TXT")"
out="$(pset custom --text "$TXT")"
check_absent "the same value again: the agent that has it is not named" "ptext" "$out"
check "the one without it still is" "pdef (impl)" "$out"

echo "== gate policy in briefs: a follow-up has it too =="
pidle "$A_DEF"
out="$(ps_ brief send --agent "$A_DEF" --file "$P_TMP/f.md" 2>&1)"
check "the follow-up is sent" "SENT" "$out"
check "the text of the follow-up comes first" "Fix the label too." "$(plast "$A_DEF" | head -1)"
check "then the section, with the user's words" "$TXT" "$(plast "$A_DEF" | psec)"
check_eq "the file of the follow-up is not changed" "Fix the label too." "$(cat "$P_TMP/f.md")"
check_absent "now that agent knows it" "pdef" "$(pset custom --text "$TXT")"
pidle "$A_DEF"
{ printf 'Go on.\n\n'; psec <<<"$B_TXT"; } >"$P_TMP/has.md"
ps_ brief send --agent "$A_DEF" --file "$P_TMP/has.md" >/dev/null 2>&1
check_eq "a text that has the section gets no second one" 1 "$(plast "$A_DEF" | grep -c "^$SEC\$")"

echo "== gate policy in briefs: a change counts for the next brief only =="
P_BEFORE="$(plast "$A_DEF")"
out="$(pset ci-browser --repo "$P_REPO")"
check "a change names every lane with an agent that has the old one" "pdef (impl), ptext (impl)" "$out"
check_eq "nothing is sent to an agent that works" "$P_BEFORE" "$(plast "$A_DEF")"
plane pnew pair
B_CIB="$(pbrief pnew impl | psec)"
check "ci-browser: the local part" "Here: " "$B_CIB"
check "no browser test on this computer" "no browser or end-to-end test on this computer" "$B_CIB"
check "ci-browser: the remote part" "On GitHub: " "$B_CIB"
check_absent "the old text is gone" "overload" "$B_CIB"
out="$(pset ci-browser --lane pnew --repo "$P_REPO")"
check_absent "a lane scope with the same value: its agent knows it" "does not know" "$out"
out="$(pset strict --lane ptext --repo "$P_REPO")"
check "a lane scope names only that lane" "ptext (impl)" "$out"
check_absent "and no other lane" "pdef" "$out"
pset clear --lane ptext --repo "$P_REPO" >/dev/null
pset clear --repo "$P_REPO" >/dev/null
check "a clear is a change too" "pnew (impl)" "$(pset clear --lane pnew --repo "$P_REPO")"

echo "== gate policy in briefs: a retry, the reviewer and the browser check =="
pset ci-browser >/dev/null
pidle "$(agent_of pdef impl)"
pw node --lane pdef --node impl --status "done" --result pass
pw node --lane pdef --node tests --status failed --result fail
pw retry --lane pdef --node tests
sleep 1
B_RET="$(pbrief pdef impl)"
check "the brief of a retry says it is one" "This run is a retry" "$B_RET"
check "and has the section of now" "no browser or end-to-end test on this computer" "$(psec <<<"$B_RET")"
pw node --lane pnew --node impl --status "done" --result pass
pw node --lane pnew --node tests --status "done" --result pass
check "the reviewer has the section" "$SEC" "$(pbrief pnew review)"
# the section itself, for each role
gpb() (
    cd "$P_REPO" || exit
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/common.sh
    . "$PLUGIN/scripts/src/common.sh" || exit
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/afk.sh
    . "$PLUGIN/scripts/src/afk.sh" || exit
    gp_brief graph "$P_REPO" pair pnew "$1"
)
for role in implementer fast-implementer hotfix-implementer atomic-implementer reviewer pr-reviewer browser-checker browser-validator asserter my-own-implementer; do
    check "role $role has it" "$SEC" "$(gpb "$role")"
done
for role in monitor poster fetcher task-reporter; do check_eq "role $role runs no tests: nothing" "" "$(gpb "$role")"; done
check "the look at the running app stays as the role says" "is not a test suite" "$(gpb browser-checker)"
check_absent "only a browser role is told so" "is not a test suite" "$(gpb implementer)"
for p in hotfix fast strict ci-only none ci-browser; do
    pset "$p" >/dev/null
    out="$(gpb implementer)"
    check "preset $p has a local part" "- Here: " "$out"
    check "preset $p has a remote part" "- On GitHub: " "$out"
done
pset clear >/dev/null
check_eq "cleared: nothing" "" "$(gpb implementer)"

echo "== gate policy in briefs: ignore-ci on: nobody waits for CI on GitHub =="
pign() { ps_ session setting ignore-ci "$@" --session graph 2>&1; }
NOWAIT="Do not wait for GitHub Actions CI"
for scope in session repo lane; do
    case "$scope" in session) set -- ;; repo) set -- --repo "$P_REPO" ;; lane) set -- --repo "$P_REPO" --lane pnew ;; esac
    pign on "$@" >/dev/null
    out="$(gpb implementer)"
    check "on for the $scope, no policy: the section is there" "$SEC" "$out"
    check "on for the $scope: do not wait" "$NOWAIT" "$out"
    check_absent "it names no gate policy that nobody set" "gate policy" "$out"
    pign clear "$@" >/dev/null
done
pign on >/dev/null
for p in hotfix fast strict ci-only none ci-browser; do
    pset "$p" >/dev/null
    out="$(gpb implementer)"
    check "preset $p: do not wait" "$NOWAIT" "$out"
    check_absent "preset $p: CI is not the gate" "CI is the gate" "$out"
    check_absent "preset $p: no merge waits for CI" "only when CI passed" "$out"
done
pset strict >/dev/null
check "strict keeps its code review" "a code review must pass" "$(gpb implementer)"
pset custom --text "on GitHub: the browser tests run in CI" >/dev/null
out="$(gpb implementer)"
check "a free text stays word for word" "on GitHub: the browser tests run in CI" "$out"
check "and the line after it wins over it" "$NOWAIT" "$(tail -1 <<<"$out")"
check_eq "a role that runs no tests: nothing" "" "$(gpb monitor)"
plane pign pair
B_IGN="$(pbrief pign impl)"
check "the brief that the engine builds has it" "$NOWAIT" "$(psec <<<"$B_IGN")"
check_absent "the agent that has it is not named" "pign (impl)" "$(pign on)"
pign off --repo "$P_REPO" --lane pnew >/dev/null
check_absent "off for the lane wins over the session: no such line" "$NOWAIT" "$(gpb implementer)"
pign clear --repo "$P_REPO" --lane pnew >/dev/null
check "a change names the agent that does not know it" "pign (impl)" "$(pign off --repo "$P_REPO" --lane pign)"
pign clear --repo "$P_REPO" --lane pign >/dev/null
pign clear >/dev/null
pset clear >/dev/null
check_eq "cleared again: nothing" "" "$(gpb implementer)"
unset -f pign
mkdir -p "$P_REPO/.herdr-graph" && printf 'gate-policy: only the unit tests, then CI\n' >"$P_REPO/.herdr-graph/settings.yaml"
check "the committed file of the repository counts too" "only the unit tests, then CI" "$(gpb implementer)"
rm -f "$P_REPO/.herdr-graph/settings.yaml"

echo "== gate policy in briefs: the docs =="
check "the reference names the section" "Tests here and on GitHub" "$(cat "$PLUGIN/references/gate-policy.md")"
check "the brief format names it" "Tests here and on GitHub" "$(cat "$PLUGIN/references/brief-format.md")"

stop_loops
rm -rf "${P_TMP:?}"
unset -f ps_ pw pset plane pbrief psec ponly agent_of plast pidle gpb
