#!/usr/bin/env bash
# section-preferredagents.sh -- sourced by run-tests.sh; do not run standalone.
# The preferred-agents setting: a set of directives that limit which agent kinds the engine uses,
# by default and per scenario (a role, a role group, second-opinion, a lane type), for this
# session, one repository or one lane (the narrowest wins). kind.sh obeys it for every pick (the
# recommended kind, --kind, the standing kind, --list); when it leaves a review no other kind than
# the implementer's, a fresh agent of that kind runs it and the lane notes that kind diversity is
# off. test_preferred_grammar, test_preferred_kind, test_preferred_scopes, test_preferred_engine.
# shellcheck disable=SC2016  # single quotes: literal skill text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

PA_TMP="$(mktemp -d)"
PA_REPO="$PA_TMP/repo"
git init -q -b main "$PA_REPO" && git -C "$PA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
PA_DIR="$PA_REPO/.git/herdr-graph"
# the installed kinds: claude, codex and opencode (the suite's fakes); herdr lists gemini too,
# which is not installed
export HERDR_GRAPH_SESSION=pa-test
pa() { local s="$1"; shift; (cd "$PA_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK HERDR_STUB_DIR="$PA_TMP" HERDR_STUB_KINDS="claude, codex, opencode, gemini" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
pset() { pa session setting preferred-agents "$@" --session pa-test 2>&1; }
kind() { pa kind "$@" 2>&1; }

echo "== preferred-agents: test_preferred_grammar =="
out="$(pset status)"; rc=$?
check_rc "status works with nothing set" 0 "$rc"
check "the default is every installed kind" "PREFERRED-AGENTS any (default)" "$out"
out="$(pset "claude only")"; rc=$?
check_rc "claude only is accepted" 0 "$rc"
check "it says what is set and where" "PREFERRED-AGENTS claude only for this session" "$out"
check "status shows it with its scope" "PREFERRED-AGENTS claude only (session)" "$(pset status)"
check "the form with a list: claude, codex" "PREFERRED-AGENTS claude, codex only for this session" "$(pset "claude, codex")"
check "except: every role claude, the review any other kind" "PREFERRED-AGENTS claude only; review: any other for" "$(pset "claude except review")"
check "a role override with =" "PREFERRED-AGENTS claude only; review: codex for" "$(pset "claude, review=codex")"
check "a role override with only" "PREFERRED-AGENTS claude only; review: codex for" "$(pset "claude, review only codex")"
check "a role override with a colon after a semicolon" "PREFERRED-AGENTS claude only; review: codex for" "$(pset "claude; review: codex")"
check "second opinion, as two words, any other" "PREFERRED-AGENTS claude only; second-opinion: any other for" "$(pset "claude; second opinion: any other")"
check "a lane type as a scenario" "PREFERRED-AGENTS claude only; hotfix lanes: codex for" "$(pset "claude; hotfix lanes: codex")"
check "an exact role name as a scenario" "PREFERRED-AGENTS any; pr-reviewer: opencode for" "$(pset "pr-reviewer: opencode")"
check "the canonical text reads back the same" "PREFERRED-AGENTS claude only; review: any other for" "$(pset "claude only; review: any other")"
out="$(pset "claude; bogus: codex")"; rc=$?
check_rc "an unknown scenario is refused" 2 "$rc"
check "it names the scenario" "bogus" "$out"
out="$(pset "claude; review")"; rc=$?
check_rc "a scenario where a kind belongs is refused" 2 "$rc"
check "it says how to write it" "review: " "$out"
check "a refused value changes nothing" "PREFERRED-AGENTS claude only; review: any other (session)" "$(pset status)"
out="$(pset "claude; review: gemini")"
check "a kind that is not installed is kept, with a note" "NOTE gemini is not installed" "$out"
check "clear restores every installed kind" "PREFERRED-AGENTS cleared for this session" "$(pset clear)"
check "after clear the default is back" "PREFERRED-AGENTS any (default)" "$(pset status)"
check "the settings block names it" "PREFERRED-AGENTS" "$(pa resume --settings --session pa-test 2>&1)"

echo "== preferred-agents: test_preferred_kind =="
pset "claude only" >/dev/null
out="$(kind --role implementer)"
check "only claude: the implementer is claude" "KIND claude" "$out"
check "the preference is printed" "PREFERRED claude (session" "$out"
out="$(kind --role reviewer --not claude)"
check "only claude: the review is claude too, never another kind" "KIND claude" "$out"
check "it says kind diversity is off" "DIVERSITY-OFF" "$out"
out="$(kind --role reviewer --not claude --list)"
check "the list offers claude" "CANDIDATE claude" "$out"
check_absent "the list offers no kind outside the preference" "CANDIDATE codex" "$out"
check_absent "nor opencode" "CANDIDATE opencode" "$out"
out="$(kind --role implementer --kind codex)"; rc=$?
check_rc "a chosen kind outside the preference is refused" 6 "$rc"
check "it says why" "NOT PREFERRED" "$out"
out="$(kind --role reviewer --remember codex --session "$PA_TMP/graph-kinds")"; rc=$?
check_rc "a standing choice outside the preference is refused" 6 "$rc"
pset clear >/dev/null
kind --role reviewer --remember codex --session "$PA_TMP/graph-kinds" >/dev/null
pset "claude only" >/dev/null
out="$(kind --role reviewer --list --session "$PA_TMP/graph-kinds")"
check "a standing kind outside the preference is not reused" "STANDING-UNAVAILABLE codex: outside preferred-agents" "$out"
check "nor picked" "KIND claude" "$(kind --role reviewer --session "$PA_TMP/graph-kinds")"

pset "claude except review" >/dev/null
check "except review: the implementer is claude" "KIND claude" "$(kind --role implementer)"
out="$(kind --role reviewer --not claude)"
check_absent "except review: the review is any other kind" "KIND claude" "$out"
check_absent "no diversity note when another kind runs it" "DIVERSITY-OFF" "$out"
check "the planner is claude" "KIND claude" "$(kind --role planner)"

pset "claude; review: opencode, codex" >/dev/null
check "a review override wins over the default list, in its order" "KIND opencode" "$(kind --role reviewer --not claude)"
check "it covers pr-reviewer too" "KIND opencode" "$(kind --role pr-reviewer --not claude)"
check "the investigator keeps the default" "KIND claude" "$(kind --role investigator)"

pset "claude; second-opinion: codex" >/dev/null
check "a second opinion takes its own scenario" "KIND codex" "$(kind --role reviewer --scenario second-opinion --not claude)"
check "a review keeps the default list" "KIND claude" "$(kind --role reviewer --not claude)"

# an AFK second opinion is a fresh agent, also of the orchestrator's own kind
pset "claude only" >/dev/null
out="$(kind --role reviewer --scenario second-opinion --not claude)"; rc=$?
check_rc "only claude: a second opinion is picked" 0 "$rc"
check "only claude: the second opinion is that kind" "KIND claude" "$out"
check_absent "a same-kind second opinion is no diversity loss" "DIVERSITY-OFF" "$out"
check_absent "nor a same-model note" "SAME-KIND" "$out"
pset "claude; second-opinion: any other" >/dev/null
check_absent "second-opinion: any other: another kind" "KIND claude" "$(kind --role reviewer --scenario second-opinion --not claude)"

pset "claude, gemini" >/dev/null
out="$(kind --role implementer --list)"
check "a kind in the list that is not installed is ignored with a warning" "WARNING gemini is not installed; ignored" "$out"
check "the installed kind of the list is offered" "CANDIDATE claude" "$out"
pset "gemini only" >/dev/null
out="$(kind --role implementer)"; rc=$?
check_rc "no installed kind in the list: no kind" 6 "$rc"
check "it names the preference" "NO KIND: preferred-agents" "$out"
pset clear >/dev/null
out="$(kind --role reviewer --not claude --list)"
check "clear: every installed kind is offered again (codex)" "CANDIDATE codex" "$out"
check "clear: and opencode" "CANDIDATE opencode" "$out"

echo "== preferred-agents: test_preferred_scopes =="
pa lane new --repo "$PA_REPO" --lane hx --pattern hotfix --words "a hotfix" --idea "fix it" --gate true --branch feat/hx >/dev/null 2>&1
pa lane new --repo "$PA_REPO" --lane sx --pattern solo --idea "do it" --gate true --branch feat/sx >/dev/null 2>&1
pset "claude only" >/dev/null
pset "codex only" --repo "$PA_REPO" --lane sx >/dev/null
check "a lane scope wins over the session" "KIND codex" "$(kind --role implementer --repo "$PA_REPO" --lane sx)"
check "another lane keeps the session's" "KIND claude" "$(kind --role implementer --repo "$PA_REPO" --lane hx)"
check "status of the lane names the lane scope" "codex only (lane)" "$(pset status --repo "$PA_REPO" --lane sx)"
pset "opencode only" --repo "$PA_REPO" >/dev/null
check "a repository scope wins over the session" "KIND opencode" "$(kind --role implementer --repo "$PA_REPO" --lane hx)"
check "the lane scope still wins over the repository" "KIND codex" "$(kind --role implementer --repo "$PA_REPO" --lane sx)"
pset clear --repo "$PA_REPO" >/dev/null
pset clear --repo "$PA_REPO" --lane sx >/dev/null
# review finding 1: a plain clear clears the session scope only; repository and lane entries stay
pset "claude only" --repo "$PA_REPO" >/dev/null
pset "codex only" --repo "$PA_REPO" --lane sx >/dev/null
pset "opencode only" >/dev/null
pset clear >/dev/null
check "a session clear keeps the repository entry" "claude only (repository)" "$(pset status --repo "$PA_REPO")"
check "a session clear keeps the lane entry" "codex only (lane)" "$(pset status --repo "$PA_REPO" --lane sx)"
check "the session itself is back to the default" "PREFERRED-AGENTS any (default)" "$(pa session setting preferred-agents status --session pa-test 2>&1 | head -1)"
pset clear --repo "$PA_REPO" >/dev/null
pset clear --repo "$PA_REPO" --lane sx >/dev/null
# review finding 3: a lane preference that differs from its session holds for --kind and --remember
pset "codex only" >/dev/null
pset "claude only" --repo "$PA_REPO" --lane sx >/dev/null
check "--kind with the lane: the lane's kind is accepted" "KIND claude" "$(kind --role implementer --repo "$PA_REPO" --lane sx --kind claude)"
check "--kind without the lane: the session's scope refuses it" "NOT PREFERRED" "$(kind --role implementer --repo "$PA_REPO" --kind claude)"
check "--remember with the lane: the lane's kind is recorded" "STANDING implementer claude" "$(kind --role implementer --repo "$PA_REPO" --lane sx --remember claude --session "$PA_TMP/lane-kinds")"
check "the standing kind is used for the lane" "KIND claude" "$(kind --role implementer --repo "$PA_REPO" --lane sx --session "$PA_TMP/lane-kinds")"
check "the session's own lanes do not reuse it" "STANDING-UNAVAILABLE claude: outside preferred-agents" "$(kind --role implementer --repo "$PA_REPO" --list --session "$PA_TMP/lane-kinds")"
run_md="$(sed -n '/Ask which kind runs it/,/On `GUARD brief`/p' "$PLUGIN/references/running.md")"
check "running.md: the remember call carries the lane" "--remember <kind> --repo <repo> --lane <lane>" "$run_md"
check "running.md: the final pick carries the lane" "--kind <kind> --repo <repo> --lane <lane>" "$run_md"
check "running.md: the replacement list carries the lane" "--without <the failed kind> --repo <repo> --lane <lane>" "$(cat "$PLUGIN/references/running.md")"
# review round 2: the browser replacement list (another kind for a blocked browser node)
out="$(kind --role browser-validator --repo "$PA_REPO" --lane sx --list)"
check "browser list with the lane: offers the lane's kind" "CANDIDATE claude" "$out"
check_absent "browser list with the lane: not the session's kind" "CANDIDATE codex" "$out"
check "running.md: the browser replacement list carries the lane" "kind.sh --role browser-validator --repo R --lane L --list" "$(sed -n '/^## Browser check/,/^## /p' "$PLUGIN/references/running.md")"
check "agents.md: the list call carries the repository and lane" "kind.sh --role R --repo <repo> --lane <lane> --list" "$(cat "$PLUGIN/docs/agents.md")"
# the class: every documented kind.sh call that picks or lists a kind carries --lane
pa_unscoped="$(grep -rhoE '`kind\.sh --role [^`]*`' "$PLUGIN/references" "$PLUGIN/docs" "$PLUGIN/skills" "$PLUGIN/README.md" 2>/dev/null | grep -E -- '--(list|kind|remember)' | grep -v -- '--lane' || true)"
check_eq "every documented kind.sh pick or list carries --lane" "" "$pa_unscoped"
pset clear --repo "$PA_REPO" --lane sx >/dev/null
pset clear >/dev/null
pset "claude; hotfix lanes: codex" >/dev/null
check "a lane type scenario applies to its lanes" "KIND codex" "$(kind --role hotfix-implementer --repo "$PA_REPO" --lane hx)"
check "not to other lane types" "KIND claude" "$(kind --role implementer --repo "$PA_REPO" --lane sx)"
pset clear >/dev/null

echo "== preferred-agents: test_preferred_engine =="
# the engine starts a pair lane's nodes: with only claude allowed, the review is a fresh claude agent
pe() { local s="$1"; shift; (cd "$PA_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK HERDR_STUB_DIR="$PA_TMP" HERDR_STUB_KINDS="claude, codex, opencode, gemini" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
plane() {
    pe lane new --repo "$PA_REPO" --lane "$1" --pattern pair --idea "build the $1 thing" --gate true --branch "feat/$1" >/dev/null
    (cd "$PA_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$PA_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$PA_REPO" >/dev/null)
}
pl() { yq -r "$2" "$PA_DIR/$1.yaml"; }
printf '{}' >"$PA_TMP/state.json"; : >"$PA_TMP/calls.log"
pset "claude only" >/dev/null
plane pa1
pe engine start --repo "$PA_REPO" --lane pa1 --node impl >/dev/null 2>&1
check "only claude: impl starts a claude agent" "agent start claude-pa1-impl --kind claude" "$(cat "$PA_TMP/calls.log")"
pe lane node --repo "$PA_REPO" --lane pa1 --node impl --status "done" --result pass >/dev/null
pe lane node --repo "$PA_REPO" --lane pa1 --node tests --status "done" --result pass >/dev/null
# the review starts (by this call, or by the tick the recorded results requested)
pe engine start --repo "$PA_REPO" --lane pa1 --node review >/dev/null 2>&1
check "only claude: the review runs with its own agent" "claude-pa1-review" "$(pl pa1 .nodes.review.agent)"
check "the review is a fresh claude agent, not the implementer's" "agent start claude-pa1-review --kind claude" "$(cat "$PA_TMP/calls.log")"
check "the review ran with kind claude" "claude" "$(pl pa1 .nodes.review.kind)"
check "the lane notes that kind diversity was off" "kind diversity off" "$(pl pa1 '[.notes[]? | select(.node == "review") | .text] | join("|")')"
pset clear >/dev/null
plane pa2
pe engine start --repo "$PA_REPO" --lane pa2 --node impl >/dev/null 2>&1
pe lane node --repo "$PA_REPO" --lane pa2 --node impl --status "done" --result pass >/dev/null
pe lane node --repo "$PA_REPO" --lane pa2 --node tests --status "done" --result pass >/dev/null
pe engine start --repo "$PA_REPO" --lane pa2 --node review >/dev/null 2>&1
check "without the setting the review is never by the implementer's kind" "codex" "$(pl pa2 .nodes.review.kind)"
check_absent "and no diversity note" "kind diversity off" "$(pl pa2 '[.notes[]? | .text] | join("|")')"

# review finding 2: an explicit or pinned same-kind review choice is refused while another kind is allowed
out="$(kind --role reviewer --not claude --kind claude)"; rc=$?
check_rc "an explicit review choice of the implementer's kind is refused while another is allowed" 6 "$rc"
check "it says why and names the allowed kind" "SAME KIND: claude is the implementer's kind" "$out"
out="$(kind --role reviewer --not claude --kind claude --same-kind-ok)"
check "the user's explicit same-model pick passes with --same-kind-ok" "KIND claude" "$out"
check "and says it is same-model" "SAME-KIND" "$out"
pset "claude only" >/dev/null
out="$(kind --role reviewer --not claude --kind claude)"
check "only claude allowed: the same-kind choice is the fresh-agent fallback" "KIND claude" "$out"
check "with the diversity note" "DIVERSITY-OFF" "$out"
pset clear >/dev/null
plane pa3
pe engine start --repo "$PA_REPO" --lane pa3 --node impl >/dev/null 2>&1
pe lane node --repo "$PA_REPO" --lane pa3 --node impl --status "done" --result pass >/dev/null
pe lane node --repo "$PA_REPO" --lane pa3 --node tests --status "done" --result pass >/dev/null
: >"$PA_TMP/calls.log"
pe lane node --repo "$PA_REPO" --lane pa3 --node review --status waiting >/dev/null 2>&1
out="$(pe engine start --repo "$PA_REPO" --lane pa3 --node review --kind claude 2>&1)"
check "engine: an explicit claude review of a claude implementer is not started" "implementer's kind" "$out"
check_absent "engine: no claude review agent starts" "agent start claude-pa3-review" "$(cat "$PA_TMP/calls.log")"
plane pa4
yq -i '.graph.review.kind = "claude"' "$PA_DIR/pa4.yaml"
pe engine start --repo "$PA_REPO" --lane pa4 --node impl >/dev/null 2>&1
: >"$PA_TMP/calls.log"
pe lane node --repo "$PA_REPO" --lane pa4 --node impl --status "done" --result pass >/dev/null
pe lane node --repo "$PA_REPO" --lane pa4 --node tests --status "done" --result pass >/dev/null
out="$(pe engine start --repo "$PA_REPO" --lane pa4 --node review 2>&1)"
check_absent "engine: a pinned claude review of a claude implementer never starts" "agent start claude-pa4-review" "$(cat "$PA_TMP/calls.log")"
check_absent "engine: and is never recorded as the only installed kind" "the only one installed" "$(pl pa4 '[.notes[]? | .text] | join("|")')"

echo "== preferred-agents: the skill and its docs =="
check "the preferred-agents skill is an alias of the settings skill" "preferred-agents" "$(cat "$PLUGIN/skills/preferred-agents/SKILL.md" 2>/dev/null)"
check "the settings table has its row" "| \`preferred-agents\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the settings skill shows the grammar" "claude except review" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the AFK second opinion obeys it" "--scenario second-opinion" "$(sed -n '/^## `afk`/,/^## `/p' "$PLUGIN/skills/settings/SKILL.md")"
check "the agents doc explains it" "preferred-agents" "$(cat "$PLUGIN/docs/agents.md")"
check "running.md names it where a kind is picked" "preferred-agents" "$(cat "$PLUGIN/references/running.md")"

unset HERDR_GRAPH_SESSION
rm -rf "${PA_TMP:?}"
