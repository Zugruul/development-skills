#!/usr/bin/env bash
# section-onestartpolicy.sh -- sourced by run-tests.sh; do not run standalone.
# One command starts a lane with its gate policy, its model and its start time:
# lane.sh new ... --gate-policy VALUE --input model=M --queued --after now. The policy is the lane's own
# (session.sh setting gate-policy ... --lane), stored before the lane file, so no tick sees the lane without it.
# This section: the values of --gate-policy, its refusals and the rows of closed lanes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
O_ROOT="$(cd "$O_REPO" && pwd -P)"
O_DIR="$O_REPO/.git/herdr-graph"
O_BIN="$O_TMP/bin" && mkdir -p "$O_BIN" "$O_REPO/.herdr-graph"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$O_BIN/$k"; chmod +x "$O_BIN/$k"; done
os() { local s="$1"; shift; (cd "$O_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$O_TMP/config" PATH="$FIX/stub-herdr:$O_BIN:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ol() { yq -r "$2" "$O_DIR/$1.yaml"; }
# opol LANE [SESSION]: the lane's own policy in the session file, "preset|text"
opol() { os session show --json --session "${2:-graph}" 2>/dev/null | jq -r --arg k "$O_ROOT|$1" '(.gatepolicy.lanes[$k] // {}) | "\(.preset // "")|\(.text // "")"'; }
ost() { printf '{}' >"$O_TMP/state.json"; : >"$O_TMP/calls.log"; }
ost
printf 'The prepared brief: add the export button.\n' >"$O_TMP/brief.md"

echo "== one start: test_onestart_values =="
os lane new --repo "$O_REPO" --lane v1 --pattern solo --why x --idea x --gate true --gate-policy "only the panel tests, then CI" >/dev/null 2>&1
check "text with a space is a policy in the user's words" "custom|only the panel tests, then CI" "$(opol v1)"
os session set --session other --key orchestrator --value boss >/dev/null
os lane new --repo "$O_REPO" --lane v2 --pattern solo --why x --idea x --gate true --owner boss --gate-policy ci-only >/dev/null 2>&1
check "the policy goes to the session of the lane's owner" "ci-only|" "$(opol v2 other)"
check_eq "and to no other session" "|" "$(opol v2)"
printf 'gate: bash build.sh\n' >"$O_REPO/.herdr-graph/settings.yaml"
os lane new --repo "$O_REPO" --lane v3 --pattern solo --why x --idea x --gate-policy strict >/dev/null 2>&1
check "strict in the command takes the repository's gate" "bash build.sh" "$(ol v3 .gate 2>&1)"
os session setting gate-policy strict --pattern solo >/dev/null
check "a narrower policy in the command does not take it" "MISSING GATE" "$(os lane new --repo "$O_REPO" --lane v4 --pattern solo --why x --idea x --gate-policy fast 2>&1)"
os session setting gate-policy clear --pattern solo >/dev/null
rm -f "$O_REPO/.herdr-graph/settings.yaml"

echo "== one start: test_onestart_refused =="
out="$(os lane new --repo "$O_REPO" --lane r1 --pattern solo --why x --idea x --gate true --gate-policy speedy 2>&1)"; rc=$?
check_rc "an unknown preset is refused" 2 "$rc"
check "with the presets it knows" "hotfix, fast, strict, ci-browser, ci-only, none" "$out"
check_rc "custom without its text is refused" 2 "$(os lane new --repo "$O_REPO" --lane r1 --pattern solo --why x --idea x --gate true --gate-policy custom >/dev/null 2>&1; echo $?)"
check "a secret in the text is refused" "SECRET" "$(os lane new --repo "$O_REPO" --lane r1 --pattern solo --why x --idea x --gate true --gate-policy "use token=abcdefghijklmnop1234" 2>&1)"
os lane new --repo "$O_REPO" --lane r1 --pattern solo --why x --idea x --gate no-such-command-here --gate-policy fast >/dev/null 2>&1
check_eq "a refused lane leaves no policy" "|" "$(opol r1)"
check_absent "and no lane file" "r1.yaml" "$(ls "$O_DIR")"
os lane new --repo "$O_REPO" --lane v1 --pattern solo --why x --idea x --gate true --gate-policy none >/dev/null 2>&1
check "a name that is taken keeps the policy of its lane" "custom|only the panel tests, then CI" "$(opol v1)"
check "--gate-policy is only for a new lane" "only for lane.sh new" "$(os lane set --repo "$O_REPO" --lane v1 --key priority --value normal --gate-policy fast 2>&1)"
O_SF="$(os session path)"; cp "$O_SF" "$O_TMP/session.keep"
printf 'a: [\n' >"$O_SF"
out="$(os lane new --repo "$O_REPO" --lane r3 --pattern solo --why x --idea x --gate true --gate-policy fast 2>&1)"; rc=$?
cp "$O_TMP/session.keep" "$O_SF"
check_rc "a policy that cannot be stored stops the start" 1 "$rc"
check "and says so" "NO LANE MADE" "$out"
check_absent "with no lane without its policy" "r3.yaml" "$(ls "$O_DIR")"

echo "== one start: test_onestart_closed =="
# every lane can have a policy now: the table must not grow with the lanes that ended
mkdir -p "$O_DIR/closed" && mv "$O_DIR/v3.yaml" "$O_DIR/closed/v3.yaml"
out="$(os session setting gate-policy status --repo "$O_REPO" 2>&1)"
check_absent "the table has no row of a closed lane" "  v3 " "$out"
check "an open lane keeps its row" "  v1 " "$out"
check "a closed lane keeps its policy for a restore" "strict|" "$(opol v3)"
check "a new lane with the name of a closed one says which policy it gets" "GATE POLICY v3 strict (set before for this name" "$(os lane new --repo "$O_REPO" --lane v3 --pattern solo --why x --idea x --gate true 2>&1)"

for w in "$O_TMP"/wt-*; do git -C "$O_REPO" worktree remove --force "$w" 2>/dev/null; done
stop_loops
rm -rf "${O_TMP:?}"
unset -f os ol opol ost
