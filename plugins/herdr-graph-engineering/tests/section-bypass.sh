#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # bd and brace set PATH and XDG_CONFIG_HOME for their own subshell only
# section-bypass.sh -- sourced by run-tests.sh; do not run standalone.
# merge.sh run --bypass-checks --text WORDS: the user's explicit "merge now". It skips the gate,
# review, CI, queue and auto-merge checks, but still needs the recorded pull request, a clean
# pushed checkout and no conflict, and still bumps the versions (bump-at-merge.sh, a push). A draft
# is marked ready; the lane is merged at once, with the user's words in its history. The sweep form
# merges several named lanes in queue order.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$B_TMP/origin.git"
git clone -q "$B_TMP/origin.git" "$B_TMP/repo" 2>/dev/null
B_REPO="$B_TMP/repo"
mkdir -p "$B_REPO/.claude-plugin" "$B_REPO/plugins/demo/.claude-plugin" "$B_REPO/plugins/demo/.codex-plugin"
printf '{"name": "mkt", "plugins": [{"name": "demo", "version": "0.3.0"}]}\n' | jq . >"$B_REPO/.claude-plugin/marketplace.json"
for f in .claude-plugin .codex-plugin; do printf '{"name": "demo", "version": "0.3.0"}\n' | jq . >"$B_REPO/plugins/demo/$f/plugin.json"; done
echo base >"$B_REPO/plugins/demo/shared.sh"
git -C "$B_REPO" add -A && git -C "$B_REPO" commit -qm init && git -C "$B_REPO" push -q origin main 2>/dev/null
git -C "$B_REPO" remote set-head origin main >/dev/null 2>&1
B_DIR="$B_REPO/.git/herdr-graph"
bd() { local s="$1"; shift; (cd "$B_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$B_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" GH_STUB_ORIGIN="$B_TMP/origin.git" HERDR_GRAPH_BYPASS_TRIES=2 NO_COLOR=1 && if [ "$s" = fill ]; then gh_fill "$B_REPO"; else gh_run "$s" "$@"; fi); }
bl() { yq -r "$2" "$B_DIR/$1.yaml"; }
printf '{}' >"$B_TMP/state.json"
printf '{}' >"$B_TMP/gh.json"
bpr() { # lane number draft ci: the lane's open pull request (its head follows the push: GH_STUB_ORIGIN)
    jq -c --arg b "fix/$1" --argjson n "$2" --argjson d "$3" --arg c "$4" \
        '. + {("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "0", baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [{__typename: "CheckRun", name: "ci", status: "COMPLETED", conclusion: $c}], createdAt: "2999-01-01T00:00:00Z"}}' \
        "$B_TMP/gh.json" >"$B_TMP/gh.json.tmp" && mv "$B_TMP/gh.json.tmp" "$B_TMP/gh.json"
}
blane() { # lane number [file]: a solo lane, its change pushed (no version bump), impl done, its gate true passed at once by the engine (#716), so it is landable
    git -C "$B_REPO" worktree add -q -b "fix/$1" "$B_TMP/wt-$1" main
    echo "$1" >"$B_TMP/wt-$1/plugins/demo/${3:-$1.sh}" && git -C "$B_TMP/wt-$1" add -A && git -C "$B_TMP/wt-$1" commit -qm "fix: $1"
    git -C "$B_TMP/wt-$1" push -q origin "fix/$1" 2>/dev/null
    bd lane new --repo "$B_REPO" --lane "$1" --pattern solo --gate true --idea x --branch "fix/$1" >/dev/null
    (cd "$B_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$B_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$B_TMP/wt-$1" >/dev/null)
    bd lane node --repo "$B_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
    bd lane set --repo "$B_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null 2>&1
    bpr "$1" "$2" true FAILURE
}

echo "== bypass: usage =="
blane go 7
out="$(bd merge run --repo "$B_REPO" --lane go --bypass-checks 2>&1)"; rc=$?
check_rc "--bypass-checks without --text is refused" 2 "$rc"
check "it asks for the user's words" "needs --text" "$out"
out="$(bd merge check --repo "$B_REPO" --lane go --bypass-checks --text "merge now" 2>&1)"; rc=$?
check_rc "check --bypass-checks is refused" 2 "$rc"

echo "== bypass: a lane with no gate run, a failed CI check, auto-merge off and a draft merges on the user's word =="
out="$(bd merge run --repo "$B_REPO" --lane go 2>&1)"; rc=$?
check_rc "without the flag it is not merged" 6 "$rc"
bd fill
: >"$B_TMP/gh.log"
out="$(bd merge run --repo "$B_REPO" --lane go --bypass-checks --text "merge now, I accept it" 2>&1)"; rc=$?
check_rc "with the flag it merges" 0 "$rc"
check "the line says so" "MERGED go https://github.com/o/r/pull/7 (checks bypassed by the user)" "$out"
check "the version is bumped and pushed" "0.3.1" "$(git --git-dir="$B_TMP/origin.git" show fix/go:plugins/demo/.claude-plugin/plugin.json | jq -r .version)"
check "the draft is marked ready" "pr ready https://github.com/o/r/pull/7" "$(cat "$B_TMP/gh.log")"
check "the bumped head is merged" "pr merge https://github.com/o/r/pull/7 --squash --match-head-commit $(git --git-dir="$B_TMP/origin.git" rev-parse fix/go)" "$(cat "$B_TMP/gh.log")"
check_absent "never --admin" "--admin" "$(cat "$B_TMP/gh.log")"
check_absent "never deletes the branch" "--delete-branch" "$(cat "$B_TMP/gh.log")"
check "the lane is merged at once (then done: no agent is live)" "state landable -> merged: PR #7 merged" "$(bl go '.history | join("\n")')"
check "its history names the user's words" "merged by the user's word, checks bypassed: merge now, I accept it" "$(bl go '.history | join("\n")')"
check_absent "the view no longer shows it working" "working" "$(jq -r '.. | objects | select(.lane? == "go") | .state // empty' "$B_DIR/view.json" 2>/dev/null)"
check "the view has the lane" "done" "$(jq -r '.. | objects | select(.lane? == "go") | .state // empty' "$B_DIR/view.json" 2>/dev/null)"

echo "== bypass: a conflict with the base refuses, nothing pushed =="
blane clash 8 shared.sh
echo other >"$B_REPO/plugins/demo/shared.sh" && git -C "$B_REPO" commit -qam "fix: main" && git -C "$B_REPO" push -q origin main 2>/dev/null
before="$(git --git-dir="$B_TMP/origin.git" rev-parse fix/clash)"
: >"$B_TMP/gh.log"
out="$(bd merge run --repo "$B_REPO" --lane clash --bypass-checks --text "merge now" 2>&1)"; rc=$?
check_rc "it is refused" 6 "$rc"
check "it names the conflict" "NOT MERGEABLE: clash: the pull request has a conflict with origin/main (plugins/demo/shared.sh)" "$out"
check_absent "nothing is merged" "pr merge" "$(cat "$B_TMP/gh.log")"
check "nothing is pushed" "$before" "$(git --git-dir="$B_TMP/origin.git" rev-parse fix/clash)"

echo "== bypass: an unpushed or dirty checkout refuses =="
blane local 9
git -C "$B_TMP/wt-local" commit -q --allow-empty -m "fix: not pushed"
out="$(bd merge run --repo "$B_REPO" --lane local --bypass-checks --text "merge now" 2>&1)"; rc=$?
check_rc "an unpushed head is refused" 6 "$rc"
check "it says so" "is not pushed" "$out"
echo x >"$B_TMP/wt-local/dirty"
check "a dirty checkout is refused" "the checkout has uncommitted changes" "$(bd merge run --repo "$B_REPO" --lane local --bypass-checks --text "merge now" 2>&1)"

echo "== bypass: the sweep form merges the named lanes in queue order =="
blane slow 10 && bd lane set --repo "$B_REPO" --lane slow --key priority --value low >/dev/null 2>&1
blane fast 11 && bd lane set --repo "$B_REPO" --lane fast --key priority --value high >/dev/null 2>&1
bd fill
out="$(bd merge sweep --repo "$B_REPO" --lane slow --lane fast --lane nope --bypass-checks --text "merge both now" 2>/dev/null)"
check "an unknown lane waits" "WAIT nope no such lane" "$out"
check "the high-priority lane merges first" "MERGED fast https://github.com/o/r/pull/11 (checks bypassed by the user)
MERGED slow https://github.com/o/r/pull/10 (checks bypassed by the user)" "$(grep '^MERGED' <<<"$out")"
check "both lanes moved to merged" " -> merged: PR #11 merged  -> merged: PR #10 merged" "$(bl fast '.history[] | select(test("-> merged"))' | sed "s/.*state landable//") $(bl slow '.history[] | select(test("-> merged"))' | sed "s/.*state landable//")"

echo "== bypass: GitHub merges the pull request first (auto-merge): no bump commit and no push =="
# the fresh state-only reads right before the bump and before its push say MERGED after RACE_OPEN
# OPEN answers; every other gh call goes to the stub (its full read still says OPEN)
cat >"$B_TMP/race-gh" <<RACE
#!/usr/bin/env bash
if [ "\$1 \$2" = "pr view" ] && [ "\${4:-}" = --json ] && [ "\${5:-}" = state ]; then
    n=\$((\$(cat "$B_TMP/race.n" 2>/dev/null || echo 0) + 1)); echo "\$n" >"$B_TMP/race.n"
    [ "\$n" -le "\${RACE_OPEN:-0}" ] || { echo '{"state": "MERGED"}'; exit 0; }
fi
exec "$FIX/stub-gh/gh" "\$@"
RACE
chmod +x "$B_TMP/race-gh"
brace() { (cd "$B_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$B_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$B_TMP/race-gh" RACE_OPEN="$1" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" GH_STUB_ORIGIN="$B_TMP/origin.git" HERDR_GRAPH_BYPASS_TRIES=2 NO_COLOR=1 && rm -f "$B_TMP/race.n" && bash "$PLUGIN/scripts/merge.sh" run --repo "$B_REPO" --lane "$2" --bypass-checks --text "merge now"); }
for open in 0 1; do
    blane "race$open" "$((20 + open))"
    bd fill
    before="$(git --git-dir="$B_TMP/origin.git" rev-parse "fix/race$open")"
    : >"$B_TMP/gh.log"
    out="$(brace "$open" "race$open" 2>&1)"; rc=$?
    check_rc "merged before the $([ "$open" = 0 ] && echo bump || echo push): refused" 6 "$rc"
    check "it says the pull request is MERGED" "NOT MERGEABLE: race$open: the pull request is MERGED" "$out"
    check "no commit on the lane branch" "$before" "$(git -C "$B_TMP/wt-race$open" rev-parse HEAD)"
    check "no push" "$before" "$(git --git-dir="$B_TMP/origin.git" rev-parse "fix/race$open")"
    check "the checkout stays clean" "" "$(git -C "$B_TMP/wt-race$open" status --porcelain)"
    check_absent "nothing is merged" "pr merge" "$(cat "$B_TMP/gh.log")"
done
check "docs: the settings reference names the flag" "--bypass-checks" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "docs: the orchestrate skill names the flag" "--bypass-checks" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
rm -rf "${B_TMP:?}"
