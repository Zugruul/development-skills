#!/usr/bin/env bash
# section-mergestate.sh -- sourced by run-tests.sh; do not run standalone.
# merge.sh's verdict names the right next action, and status.sh shows it: a merged
# pull request whatever the nodes say, a plan review never stale, a ready gate to be started.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env\n' >>"$M_REPO/.git/info/exclude"
M_CONFIG_OLD="${XDG_CONFIG_HOME:-}"; export XDG_CONFIG_HOME="$M_TMP/config"
ms() { local s="$1"; shift; (cd "$M_REPO" && { [ "$s" != merge ] || gh_stub_cache "$M_REPO" "$M_TMP"; } && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_PLUGIN_ID && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$M_TMP" GH_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 && gh_run "$s" "$@"); }
printf '{}' >"$M_TMP/state.json"
mg() { git -C "$M_TMP/wt-$1" -c user.name=t -c user.email=t@t "${@:2}"; }
mlane() { # lane pattern pr-number [gate]
    git -C "$M_REPO" worktree add -q -b "feat/$1" "$M_TMP/wt-$1" main
    mg "$1" commit -q --allow-empty -m work
    ms lane new --repo "$M_REPO" --lane "$1" --pattern "$2" --idea x --gate "${4:-true}" --branch "feat/$1" --reuse-branch --workspace "w-$1" --owner graph >/dev/null
    ms lane set --repo "$M_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$3" >/dev/null
    ms session automerge on --repo "$M_REPO" --lane "$1" --session graph >/dev/null
}
mnode() { local l="$1" st="$2" n; shift 2; for n in "$@"; do fixture_posted "$M_REPO/.git/herdr-graph/$l.yaml" "$n"; ms lane node --repo "$M_REPO" --lane "$l" --node "$n" --status "$st" --result pass --ref "https://github.com/o/r/pull/node-$n" >/dev/null; done; }
mpr() { # lane number state
    jq -cn --arg b "feat/$1" --arg u "https://github.com/o/r/pull/$2" --arg s "$3" --arg h "$(mg "$1" rev-parse HEAD)" --argjson n "$2" \
        '{($u): {number: $n, url: $u, state: $s, headRefName: $b, headRefOid: $h, isDraft: false, reviewDecision: "", mergeable: "MERGEABLE", createdAt: "2999-01-01T00:00:00Z", statusCheckRollup: []}}' >"$M_TMP/gh.json"
}
mcheck() { ms merge check --repo "$M_REPO" --lane "$1" --session graph 2>&1; }
mrow() { ms status --json --repo "$M_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }

echo "== merge state: a merged pull request, whatever the nodes say =="
mlane md fast 1
mnode md "done" impl pr
ms lane node --repo "$M_REPO" --lane md --node impl --status "done" --result pass --agent claude-md >/dev/null
printf '%s' '{"claude-md": {"name": "claude-md", "pane_id": "w-md:p1", "workspace_id": "w-md", "agent": "claude", "agent_status": "idle"}}' | jq -c '{agents: .}' >"$M_TMP/state.json"
ms lane node --repo "$M_REPO" --lane md --node tests --status skipped >/dev/null
mpr md 1 MERGED
# the timer's fetcher reads it: status and the panel read only the facts cache
ms ghfacts fetch --repo "$M_REPO" >/dev/null 2>&1
check "the sweep: merged, then cleanup check" "WAIT md the pull request is MERGED; next: engine.sh tick settles it" "$(ms merge sweep --repo "$M_REPO" --session graph 2>&1)"
check "status shows it MERGED, before prs.sh has read it" "merged" "$(mrow md .section)"
check_absent "not as waiting to merge" "waiting to merge" "$(ms status --text --repo "$M_REPO")"
check "the text has the section" "MERGED (1)" "$(ms status --text --repo "$M_REPO")"
cp "$M_TMP/state.json" "$M_TMP/live.json"
printf '{}' >"$M_TMP/state.json"
check "its agent gone: DONE" "done" "$(mrow md .section)"
cp "$M_TMP/live.json" "$M_TMP/state.json"
mnode md waiting tests
check "with a node unfinished it is still MERGED" "the pull request is MERGED; next: engine.sh tick settles it" "$(mcheck md)"
check "done is final: a node that waits again does not move it back" "done" "$(mrow md .section)"
ms session automerge off --repo "$M_REPO" --lane md --session graph >/dev/null
check "with auto-merge off too" "the pull request is MERGED" "$(mcheck md)"
printf '{}' >"$M_TMP/state.json"

echo "== merge state: a ready gate that never ran is to be started =="
# a gate of "true" passes at once (engine.sh start_ready, #716): a real gate stays to be started
mlane gt fast 2 "git status"
mnode gt "done" impl pr
mpr gt 2 OPEN
check "the next action starts it" "nodes not passed: tests; next: start gate tests (gate.sh --detach)" "$(mcheck gt)"
check "status shows the action" "next: start gate tests (gate.sh --detach)" "$(ms status --text --repo "$M_REPO")"
ms lane node --repo "$M_REPO" --lane gt --node tests --status running >/dev/null
check "a running gate is not started again" "next: finish or retry them" "$(mcheck gt)"
check "and status drops the action" "" "$(mrow gt .next)"
check "auto-merge skill: start the ready gate" "start gate N (gate.sh --detach)" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
# shellcheck disable=SC2016
check "orchestrate skill: under AFK tier 1" 'tier 1 (`start-node`)' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"

echo "== merge state: a plan review does not hang on the head =="
mlane pv preview 3
mnode pv "done" plan review approve
echo code >"$M_TMP/wt-pv/code.txt"; mg pv add -A; mg pv commit -q -m code
mnode pv "done" impl impl-review impl-review-post tests
mpr pv 3 OPEN
check "ready after impl committed" "MERGE READY pv" "$(mcheck pv)"
mlane cr pair 4
echo code >"$M_TMP/wt-cr/code.txt"; mg cr add -A; mg cr commit -q -m code
mnode cr "done" impl tests review review-post
echo more >>"$M_TMP/wt-cr/code.txt"; mg cr commit -q -am more
mnode cr "done" tests
mpr cr 4 OPEN
# a pass at the new head sends the review of the older head back to waiting (#1053, src/owndiff.sh stale_passes)
check "a code review still goes stale" "NOT MERGEABLE: cr: nodes not passed: review" "$(mcheck cr)"
check "the review waits again" "waiting" "$(yq -r .nodes.review.status "$M_REPO/.git/herdr-graph/cr.yaml")"

echo "== merge state: a conflict in the version lines only needs no agent =="
vman() { # checkout, version: the manifests of plugin demo
    local d
    for d in .claude-plugin .codex-plugin; do
        mkdir -p "$1/plugins/demo/$d" && printf '{\n  "name": "demo",\n  "version": "%s"\n}\n' "$2" >"$1/plugins/demo/$d/plugin.json"
    done
}
# merge.sh and bump-at-merge.sh commit with the identity of whoever runs them
vid() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t "$@"; }
vgit() { git -C "$M_REPO" -c user.name=t -c user.email=t@t "$@"; }
vver() { git -C "$M_REPO" show "$1:plugins/demo/.codex-plugin/plugin.json" | jq -r .version; }
vremote() { git -C "$M_TMP/origin.git" rev-parse "refs/heads/$1"; }
vconflict() { jq -c '.[].mergeable = "CONFLICTING"' "$M_TMP/gh.json" >"$M_TMP/gh.new" && mv "$M_TMP/gh.new" "$M_TMP/gh.json"; }
vman "$M_REPO" 0.3.0; echo base >"$M_REPO/plugins/demo/code.sh"; vgit add plugins && vgit commit -q -m demo
git init -q --bare "$M_TMP/origin.git"; vgit remote add origin "$M_TMP/origin.git"; vgit push -q origin main
vlane() { # lane, pr number, file, bump level
    mlane "$1" fast "$2"
    echo "$1" >"$M_TMP/wt-$1/plugins/demo/$3"; mg "$1" add -A; mg "$1" commit -q -m "fix: $1"
    mnode "$1" "done" impl tests pr
    vid bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$M_TMP/wt-$1" --level "$4" >/dev/null 2>&1
    mg "$1" push -q origin "feat/$1"
}
vlane va 10 a.sh minor
vlane vc 11 code.sh minor
vlane vb 12 code.sh patch
mpr vb 12 OPEN
vbstate="$(yq -r .state "$M_REPO/.git/herdr-graph/vb.yaml")"
# another tick holds the lock (a busy timer): merge.sh's own merge still moves the lane at once
mkdir "$M_REPO/.git/herdr-graph/.tick" && printf '%s\n' "$$" >"$M_REPO/.git/herdr-graph/.tick/pid"
check "lane B merges with its own bump" "MERGED vb" "$(vid ms merge run --repo "$M_REPO" --lane vb --session graph 2>&1)"
check "the lane is merged in the same call, with no tick" "merged" "$(yq -r .state "$M_REPO/.git/herdr-graph/vb.yaml")"
check "its history has the move" "state $vbstate -> merged: PR #12 merged" "$(yq -r '.history[]' "$M_REPO/.git/herdr-graph/vb.yaml")"
check "the view shows it at once" "merged" "$(jq -r '.[] | select(.lane == "vb") | .state' "$M_REPO/.git/herdr-graph/view.json")"
rm -rf "${M_REPO:?}/.git/herdr-graph/.tick"
vgit merge -q --squash feat/vb && vgit commit -q -m "fix: vb" && vgit push -q origin main
check "A is above main, and still conflicts with it" "0.4.0 0.3.1" "$(vver feat/va) $(vver main)"
mpr va 10 OPEN; vconflict
before="$(mg va rev-parse HEAD)"
check "check sends no agent" "next: merge.sh sweep" "$(mcheck va)"
check "check changes nothing" "$before" "$(mg va rev-parse HEAD)"
out="$(vid ms merge run --repo "$M_REPO" --lane va --session graph 2>&1)"; rc=$?
check "run re-bumps and pushes by itself" "only the version lines conflicted: re-bumped and pushed $(mg va rev-parse --short=7 HEAD); next: sweep again once CI passes" "$out"
check_rc "it does not merge a head CI has not seen" 6 "$rc"
check_absent "nothing merged yet" "pr merge https://github.com/o/r/pull/10" "$(cat "$M_TMP/gh.log")"
check "the pushed head is the checkout's" "$(mg va rev-parse HEAD)" "$(vremote feat/va)"
check "with main merged in" "code.sh" "$(git -C "$M_REPO" diff --name-only "$before" feat/va)"
check_rc "main is in the branch" 0 "$(vgit merge-base --is-ancestor main feat/va; echo $?)"
check "at a higher version that keeps the minor step" "0.4.0" "$(vver feat/va)"
mpr va 10 OPEN
check "then A merges, with no new gate" "MERGED va" "$(vid ms merge run --repo "$M_REPO" --lane va --session graph 2>&1)"
# a real conflict still needs a hand
mpr vc 11 OPEN; vconflict
before="$(mg vc rev-parse HEAD)"
out="$(vid ms merge run --repo "$M_REPO" --lane vc --session graph 2>&1)"
check "a code conflict is refused" "the pull request has a conflict; next: merge origin/main into the branch, resolve, push" "$out"
check "the branch, the checkout and origin are as they were" "$before $before []" "$(mg vc rev-parse HEAD) $(vremote feat/vc) [$(mg vc status --porcelain)]"

scratch_prune "$M_REPO" 2>/dev/null
rm -rf "$M_TMP"
if [ -n "$M_CONFIG_OLD" ]; then export XDG_CONFIG_HOME="$M_CONFIG_OLD"; else unset XDG_CONFIG_HOME; fi
unset -f ms mg mlane mnode mpr mcheck mrow vman vid vgit vver vremote vconflict vlane
