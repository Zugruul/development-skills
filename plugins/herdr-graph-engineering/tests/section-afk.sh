#!/usr/bin/env bash
# section-afk.sh -- sourced by run-tests.sh; do not run standalone.
# AFK and auto-merge: off until a command sets them, decisions by tier with their evidence, the
# "decided while you were away" list, a merge only when auto-merge is on for the lane and its gate
# and reviews passed on the pull request's head, and the nine checks of an AFK worktree removal.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_REPO="$A_TMP/repo"
git init -q -b main "$A_REPO" && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env\nbuild/\n' >>"$A_REPO/.git/info/exclude"
A_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$A_TMP/state" XDG_CONFIG_HOME="$A_TMP/config"
a() { local s="$1"; shift; (cd "$A_REPO" && { [ "$s" != merge ] || gh_stub_cache "$A_REPO" "$A_TMP"; } && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$A_TMP" GH_STUB_DIR="$A_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
asj() { a session show --json | jq -r "$1"; }
al() { yq -r "$2" "$A_REPO/.git/herdr-graph/$1.yaml"; }
agh() { printf '%s' "$1" >"$A_TMP/gh.json"; : >"$A_TMP/gh.log"; }
ast() { printf '%s' "$1" >"$A_TMP/state.json"; : >"$A_TMP/calls.log"; }
ast '{}'; agh '{}'
a session set --key pane --value w1:p1 >/dev/null

echo "== afk: off until a command turns it on =="
check "a new session is off" "AFK off" "$(a session afk status)"
out="$(a decide add --tier 1 --class retry --lane x --what "retry" --why "gate failed" --reversible no --undo none 2>&1)"; rc=$?
check_rc "nothing is decided while off" 6 "$rc"
check "and says so" "AFK is off" "$out"
out="$(a session afk on)"
check "on: tiers 1 and 2 by default" "AFK on, tiers 1,2" "$out"
check "for all lanes, queued ideas included" "lanes all, queued ideas yes" "$out"
check "without worktree removal" "worktree removal no" "$out"
check "it says its own permission prompts still stop it" "permission prompt" "$out"
check "the state is kept in the session" "on" "$(asj .afk.state)"
check "resume.sh prints it" "AFK on" "$(a resume)"
a session afk off >/dev/null
check "off again" "AFK off" "$(a session afk status)"
out="$(a session afk on --tiers 1 --cleanup --lanes alpha,beta --no-queued)"
check "a narrower scope" "AFK on, tiers 1, lanes alpha,beta, queued ideas no, worktree removal yes" "$out"
a session afk off >/dev/null
out="$(a session afk on --tiers 3 2>&1)"; rc=$?
check_rc "there is no tier 3 scope" 2 "$rc"
a session afk on --until 2000-01-01T00:00:00Z >/dev/null
check "a passed time limit means off" "AFK off" "$(a session afk status)"
a session afk off >/dev/null

echo "== afk: tiers =="
a session afk on >/dev/null
dec() { a decide add --lane x --what "w" --why "because" --reversible no --undo none "$@" 2>&1; }
check "tier 1 is recorded" "DECIDED 1" "$(dec --tier 1 --class retry)"
check "so is the rerun of a stale gate" "rerun-stale-gate" "$(dec --tier 1 --class rerun-stale-gate)"
# simple, non-destructive situations the orchestrator resolves itself under AFK
for c in withdraw-stale advice startup-answer merge-main dismiss-duplicate; do
    check "tier 1 resolves it alone: $c" "DECIDED" "$(dec --tier 1 --class "$c")"
done
out="$(dec --tier 2 --class merge-main)"; rc=$?
check_rc "a tier 1 situation is tier 1 only" 6 "$rc"
for c in merge approve force-push mark-ready post-comment delete cleanup-remove clear secrets install spend adopt widen-scope something-else; do
    out="$(dec --tier 1 --class "$c")"; rc=$?
    check_rc "tier 3 is refused: $c" 6 "$rc"
done
check "the refusal says it waits for the user" "TIER 3" "$out"
out="$(dec --tier 1 --class answer)"; rc=$?
check_rc "an answer needs the user's words it follows from" 6 "$rc"
check "with a source it is recorded" "DECIDED" "$(dec --tier 1 --class answer --source 'the idea says "use UTC"')"
out="$(dec --tier 2 --class choice)"; rc=$?
check_rc "tier 2 needs a second opinion file" 6 "$rc"
echo "agree: option b" >"$A_TMP/opinion.md"
check "with one it is recorded" "DECIDED" "$(dec --tier 2 --class choice --second-opinion "$A_TMP/opinion.md")"
out="$(dec --tier 1 --class choice)"; rc=$?
check_rc "a tier 2 class is never tier 1" 6 "$rc"
out="$(a decide add --tier 1 --class retry --lane x --what "set token=abcdef123" --why y --reversible no --undo none 2>&1)"; rc=$?
check_rc "a secret is never stored" 2 "$rc"
a session afk off >/dev/null; a session afk on --tiers 1 --lanes x --no-queued >/dev/null
out="$(dec --tier 2 --class choice --second-opinion "$A_TMP/opinion.md")"; rc=$?
check_rc "tier 2 outside the scope is refused" 6 "$rc"
out="$(a decide add --tier 1 --class retry --lane other --what w --why y --reversible no --undo none 2>&1)"; rc=$?
check_rc "a lane outside the scope is refused" 6 "$rc"
out="$(dec --tier 1 --class start-queued)"; rc=$?
check_rc "queued ideas outside the scope are refused" 6 "$rc"

echo "== afk: decided while you were away =="
out="$(a decide digest)"
check "the digest is a table" "| # | Lane/node | Decision | Why, source | Tier | Undo |" "$out"
check "with what was decided" "because" "$out"
check "and says when something cannot be undone" "**no**" "$out"
a decide seen >/dev/null
check "seen decisions leave the list" "Nothing was decided" "$(a decide digest)"

echo "== afk: older seen decisions move to the archive; ids stay unique =="
A_SF="$XDG_STATE_HOME/herdr-graph/sessions/graph.yaml"
A_AR="$XDG_STATE_HOME/herdr-graph/sessions/graph.decisions-archive.jsonl"
A_ALL="$(a decide list --json | jq -c 'map(.id)')"
export HERDR_GRAPH_DECISIONS_KEEP=3
for w in r1 r2 r3; do dec --tier 1 --class retry --what "$w" >/dev/null; done
a decide seen >/dev/null
out="$(dec --tier 1 --class retry --what "u1")"
dec --tier 1 --class retry --what "u2" >/dev/null
dec --tier 1 --class retry --what "u3" >/dev/null
dec --tier 1 --class retry --what "u4" >/dev/null
check "the new id is printed" "DECIDED $(jq '(max // 0) + 4' <<<"$A_ALL") retry" "$out"
check "the newest 3 and every unseen one stay in the session file" "u1 u2 u3 u4" "$(yq -r '[.decisions[].what] | join(" ")' "$A_SF")"
check "the older seen ones are in the archive, one line each" "r1 r2 r3" "$(jq -rs '[.[-3:][].what] | join(" ")' "$A_AR")"
check "the session file keeps the highest archived id" "$(jq -s 'map(.id) | max' "$A_AR")" "$(yq -r '.decisions_archive_top' "$A_SF")"
a decide seen >/dev/null
dec --tier 1 --class retry --what "n1" >/dev/null
check "the session file holds the newest 3 after the next write" "u3 u4 n1" "$(yq -r '[.decisions[].what] | join(" ")' "$A_SF")"
ids="$(a decide list --json | jq -c 'map(.id)')"
check "list holds every decision, archived ones first" "$(jq -c '. + [range(((max // 0) + 1); ((max // 0) + 9))]' <<<"$A_ALL")" "$ids"
check "ids are unique and increasing across the archive" "true" "$(jq '. == (unique | sort) and length == (unique | length)' <<<"$ids")"
yq -i '.decisions_archive_top = 999' "$A_SF"
check "a new id is above the highest archived one" "DECIDED 1000 retry" "$(dec --tier 1 --class retry --what "n2")"
check "the digest shows the unseen one" "n2" "$(a decide digest)"
check_absent "and no archived one" "| r1 |" "$(a decide digest)"
a decide seen >/dev/null
check "seen still empties the digest" "Nothing was decided" "$(a decide digest)"
unset HERDR_GRAPH_DECISIONS_KEEP
a session afk off >/dev/null

echo "== auto-merge: off by default, set per session, repository or lane =="
check "off by default" "AUTOMERGE off" "$(a session automerge status --repo "$A_REPO" --lane m)"
a session automerge on >/dev/null
check "on for the session" "AUTOMERGE on (session)" "$(a session automerge status --repo "$A_REPO" --lane m)"
a session automerge off --repo "$A_REPO" >/dev/null
check "a repository off wins over the session" "AUTOMERGE off (repository)" "$(a session automerge status --repo "$A_REPO" --lane m)"
a session automerge on --repo "$A_REPO" --lane m >/dev/null
check "a lane wins over its repository" "AUTOMERGE on (lane)" "$(a session automerge status --repo "$A_REPO" --lane m)"
a session automerge off >/dev/null
check "plain off turns every one off" "AUTOMERGE off" "$(a session automerge status --repo "$A_REPO" --lane m)"

echo "== auto-merge: only a lane whose gate and reviews passed on the PR head =="
alane() { # lane: recorded first, then its worktree and branch, as the orchestrator makes a lane
    a lane new --repo "$A_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    git -C "$A_REPO" worktree add -q -b "feat/$1" "$A_TMP/wt-$1" main
    git -C "$A_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
}
anodes() { local n; for n in $(al "$1" '.graph | keys | .[]'); do fixture_posted "$A_REPO/.git/herdr-graph/$1.yaml" "$n"; a lane node --repo "$A_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null; done; }
apr() { # lane number state [extra jq]
    local head; head="$(git -C "$A_TMP/wt-$1" rev-parse HEAD)"
    jq -cn --arg b "feat/$1" --arg u "https://github.com/o/r/pull/$2" --arg s "$3" --arg h "$head" --argjson n "$2" '{($u): {number: $n, url: $u, state: $s, headRefName: $b, headRefOid: $h, isDraft: true, reviewDecision: "", mergeable: "MERGEABLE", createdAt: "2999-01-01T00:00:00Z", statusCheckRollup: [{__typename: "CheckRun", status: "COMPLETED", conclusion: "SUCCESS"}]}}' | jq -c ".[] |= (${4:-.})"; }
alane m
a lane set --repo "$A_REPO" --lane m --key pr --value https://github.com/o/r/pull/1 >/dev/null
agh "$(apr m 1 OPEN)"
out="$(a merge run --lane m --repo "$A_REPO" 2>&1)"; rc=$?
check_rc "off: a merge waits for the user" 6 "$rc"
check "and says auto-merge is off" "auto-merge is off" "$out"
check_absent "nothing is merged" "pr merge" "$(cat "$A_TMP/gh.log")"
a session automerge on --repo "$A_REPO" --lane m >/dev/null
check "unfinished nodes block it" "NOT MERGEABLE: m: nodes not passed" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
anodes m
check "a done node records the head it was done on" "$(git -C "$A_TMP/wt-m" rev-parse HEAD)" "$(al m '.nodes | to_entries | .[0].value.head')"
check "ready once everything passed" "MERGE READY m https://github.com/o/r/pull/1" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
# a lane the brief check keeps open for a missing ask never merges; a post-merge criterion does not block
a lane done-extra --repo "$A_REPO" --lane m --text "merged and the new plugin version runs" >/dev/null
check "a criterion that is no ask does not block the merge" "MERGE READY m" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
a lane done-extra --repo "$A_REPO" --lane m --text "ask 2: the README section is missing" >/dev/null
agh "$(apr m 1 OPEN)"
out="$(a merge run --lane m --repo "$A_REPO" 2>&1)"; rc=$?
check_rc "a missing ask blocks the merge" 6 "$rc"
check "and names it, with the next action" "NOT MERGEABLE: m: an ask is not met: ask 2: the README section is missing; next: send it to the implementer" "$out"
check "the sweep waits for it" "WAIT m an ask is not met" "$(a merge sweep --repo "$A_REPO" 2>&1)"
check_absent "a missing ask: nothing merged" "pr merge" "$(cat "$A_TMP/gh.log")"
a lane done-extra --repo "$A_REPO" --lane m --met 2 >/dev/null
check "a met ask no longer blocks" "MERGE READY m" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
a lane done-extra --repo "$A_REPO" --lane m --met 1 >/dev/null
refused() { # name, expected, extra jq
    agh "$(apr m 1 OPEN "$3")"; out="$(a merge run --lane m --repo "$A_REPO" 2>&1)"; check "$1" "$2" "$out"; check_absent "$1: nothing merged" "pr merge" "$(cat "$A_TMP/gh.log")"; }
refused "a failing CI check blocks it" "checks" '.statusCheckRollup[0].conclusion = "FAILURE"'
refused "a running CI check blocks it" "checks" '.statusCheckRollup[0] = {status: "IN_PROGRESS", conclusion: ""}'
refused "requested changes block it" "review" '.reviewDecision = "CHANGES_REQUESTED"'
refused "a conflict blocks it" "conflict" '.mergeable = "CONFLICTING"'
refused "a closed PR is not merged" "CLOSED" '.state = "CLOSED"'
refused "another branch's PR is not merged" "branch" '.headRefName = "feat/else"'
# a job GitHub never started over billing counts as skipped; any other check still counts
billing="The job was not started because recent account payments have failed or your spending limit needs to be increased"
bcheck='.statusCheckRollup[0] += {conclusion: "FAILURE", name: "build", detailsUrl: "https://github.com/o/r/actions/runs/7/job/42"}'
lint='{__typename: "CheckRun", status: "COMPLETED", conclusion: "FAILURE", name: "lint", detailsUrl: "https://github.com/o/r/actions/runs/7/job/43"}'
note() { printf '[{"annotation_level": "failure", "message": "%s"}]' "$2" >"$A_TMP/annotations-$1.json"; }
note 42 "$billing. Please check the Billing & plans section in your settings"
note 43 "Process completed with exit code 1."
agh "$(apr m 1 OPEN "$bcheck")"
check "a job not started over billing counts as skipped" "MERGE READY m" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
check "read from the check run's annotations" "api repos/o/r/check-runs/42/annotations" "$(cat "$A_TMP/gh.log")"
check "merge check names the skipped check" "(CI: 0 passed, 1 not started by GitHub for billing (build))" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
refused "a check that ran and failed still refuses" "CI checks not passed: lint; next: wait for CI, or fix the failing check and push" "$bcheck | .statusCheckRollup += [$lint]"
refused "a pending check still waits" "CI checks not passed: lint; next: wait for CI" "$bcheck | .statusCheckRollup += [$lint + {status: \"IN_PROGRESS\", conclusion: \"\"}]"
refused "a cancelled check is not skipped" "CI checks not passed: build;" "$bcheck | .statusCheckRollup[0].conclusion = \"CANCELLED\""
refused "billing does not lift another condition" "conflict" "$bcheck | .mergeable = \"CONFLICTING\""
printf '[{"message": "%s."}, {"message": "Process completed with exit code 1."}]' "$billing" >"$A_TMP/annotations-42.json"
refused "a job with any other annotation ran: it refuses" "CI checks not passed: build;" "$bcheck"
note 42 "The job was not started because no runner was available."
refused "another not-started reason is not skipped" "CI checks not passed: build;" "$bcheck"
rm "$A_TMP/annotations-42.json" "$A_TMP/annotations-43.json"
refused "a failure with no annotation refuses" "CI checks not passed: build;" "$bcheck"
# the merge itself, on a lane of its own
alane k
a lane set --repo "$A_REPO" --lane k --key pr --value https://github.com/o/r/pull/6 >/dev/null
anodes k
a session automerge on --repo "$A_REPO" --lane k >/dev/null
note 42 "$billing."
# the queue head m is read too (#647): its check failed, so it holds nobody back
agh "$(jq -cs add <(apr m 1 OPEN '.statusCheckRollup[0].conclusion = "FAILURE"') <(apr k 6 OPEN "$bcheck"))"
out="$(a merge sweep --repo "$A_REPO" 2>/dev/null)"
check "the sweep merges it, and its line names the skipped check" "MERGED k https://github.com/o/r/pull/6 (CI: 0 passed, 1 not started by GitHub for billing (build))" "$out"
check "gh merged it" "pr merge https://github.com/o/r/pull/6" "$(cat "$A_TMP/gh.log")"
check "the merge record names it" "CI: 0 passed, 1 not started by GitHub for billing (build)" "$(asj '[.decisions[] | select(.class == "merge" and .lane == "k") | .why] | last')"
rm "$A_REPO/.git/herdr-graph/k.yaml"  # the sweeps below count the lanes that wait
rm "$A_TMP/annotations-42.json"
a decide seen >/dev/null
check "auto-merge skill: billing counts as skipped" "counts as skipped" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
ag() { git -C "$A_TMP/wt-m" -c user.name=t -c user.email=t@t "$@"; }
ready() { agh "$(apr m 1 OPEN)"; check "$1" "MERGE READY m" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"; }
echo one >"$A_TMP/wt-m/own.txt"; mkdir -p "$A_TMP/wt-m/plugins/p"; printf 'name = "p"\nversion = "0.1.0"\n' >"$A_TMP/wt-m/plugins/p/herdr-plugin.toml"
ag add -A && ag commit -q -m own
anodes m
echo base >"$A_REPO/base.txt" && git -C "$A_REPO" add base.txt && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q -m base
ag merge -q --no-edit main
ready "a head that only adds a merge of the base keeps the pass"
sed -i.bak 's/0\.1\.0/0.2.0/' "$A_TMP/wt-m/plugins/p/herdr-plugin.toml" && rm "$A_TMP/wt-m/plugins/p/herdr-plugin.toml.bak"
echo notes >"$A_TMP/wt-m/CHANGELOG.md"; ag add -A && ag commit -q -m bump
ready "a version and changelog commit keeps the pass"
echo 'name = "q"' >>"$A_TMP/wt-m/plugins/p/herdr-plugin.toml"; ag commit -q -am manifest
agh "$(apr m 1 OPEN)"
check "another line in a version file makes it stale" "passed on an older commit" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
anodes m
echo two >>"$A_TMP/wt-m/own.txt"; ag commit -q -am code
agh "$(apr m 1 OPEN)"
out="$(a merge run --lane m --repo "$A_REPO" 2>&1)"
check "commits after the gate passed block it" "passed on an older commit" "$out"
gnode="$(al m '[.graph | to_entries | .[] | select(.value.gate) | .key] | .[0]')"
check "and name the gate to rerun, on which commit" "rerun gate $gnode on $(ag rev-parse --short=7 HEAD)" "$out"
check "the sweep says what the lane waits for" "WAIT m " "$(a merge sweep --repo "$A_REPO")"
check "with the next action" "; next: rerun" "$(a merge sweep --repo "$A_REPO")"
# the tick reruns a stale gate and review itself, recorded, and starts the gate (its "true" passes at once)
a session automerge on --repo "$A_REPO" --lane m >/dev/null
yq -i '.state = "landable"' "$A_REPO/.git/herdr-graph/m.yaml"
out="$(a engine tick --act --repo "$A_REPO" 2>&1)"
check "the tick reruns the stale gate, recorded" "DID m rerun gate $gnode: passed on an older commit than the head $(ag rev-parse --short=7 HEAD)" "$out"
check "and the stale review" "DID m rerun review " "$out"
check "and starts the gate at once" "DID m gate $gnode passed at once" "$out"
check "the history says why" "rerun by the engine: its pass is on an older commit" "$(al m '.history | join("\n")')"
anodes m
# a gate the orchestrator set back to waiting on a landable lane: the tick starts it
a lane node --repo "$A_REPO" --lane m --node "$gnode" --status waiting >/dev/null
a engine tick --repo "$A_REPO" --no-gh >/dev/null 2>&1
check "a waiting gate on a landable lane is started and passes again" "done" "$(al m ".nodes.$gnode.status")"
anodes m
agh "$(apr m 1 OPEN '.statusCheckRollup[0].conclusion = "FAILURE"')"
a merge sweep --repo "$A_REPO" >/dev/null
check "status shows a lane that waits only on its merge" "waiting to merge: CI checks not passed" "$(a status --text --repo "$A_REPO")"
# a failed CI check keeps the lane working: CI is a check of the lane, not only of the merge (items 7, 17, 31)
a engine tick --repo "$A_REPO" --no-gh >/dev/null 2>&1
check "a failed CI check: working, not landable" "WORKING (1)" "$(a status --text --repo "$A_REPO")"
ag commit -q --allow-empty -m after-check
check "an old verdict is not shown for a new head" "waiting to merge: new commits since the last check" "$(a status --text --repo "$A_REPO")"
anodes m
mkdir -p "$A_TMP/wt-m/plugins/p" && echo 'version = "0.1.0"' >"$A_TMP/wt-m/plugins/p/herdr-plugin.toml"
git -C "$A_TMP/wt-m" add -A && git -C "$A_TMP/wt-m" -c user.name=t -c user.email=t@t commit -q -m manifest
anodes m
echo 'version = "0.2.0"' >"$A_TMP/wt-m/plugins/p/herdr-plugin.toml"
git -C "$A_TMP/wt-m" -c user.name=t -c user.email=t@t commit -q -am bump
agh "$(apr m 1 OPEN)"
check "a version-only commit after the gate does not block it" "MERGE READY m" "$(a merge check --lane m --repo "$A_REPO" 2>&1)"
a lane ask --repo "$A_REPO" --lane m --text "still open?" >/dev/null
agh "$(apr m 1 OPEN)"
check "an open question blocks it" "open question" "$(a merge run --lane m --repo "$A_REPO" 2>&1)"
a lane answer --repo "$A_REPO" --lane m --text no >/dev/null
echo x >"$A_TMP/wt-m/dirty"
check "a dirty checkout blocks it" "uncommitted" "$(a merge run --lane m --repo "$A_REPO" 2>&1)"
rm "$A_TMP/wt-m/dirty"
agh "$(apr m 1 OPEN)"
out="$(a merge sweep --repo "$A_REPO" 2>/dev/null)"; rc=$?
check_rc "everything passed: the sweep merges" 0 "$rc"
check "one line for the merged lane" "MERGED m https://github.com/o/r/pull/1" "$out"
log="$(cat "$A_TMP/gh.log")"
check "a draft is marked ready first" "pr ready https://github.com/o/r/pull/1" "$log"
check "merged only at the checked head" "pr merge https://github.com/o/r/pull/1 --squash --match-head-commit $(git -C "$A_TMP/wt-m" rev-parse HEAD)" "$log"
check_absent "never forced past protection" "--admin" "$log"
check_absent "the branch is kept" "--delete-branch" "$log"
check_absent "never approves" "pr review" "$log"
check "the merge is reported" "MERGED m https://github.com/o/r/pull/1" "$out"
check "and recorded like an AFK decision" "merge" "$(asj '[.decisions[] | .class] | last')"
check "listed for the user" "pull/1" "$(a decide digest)"

echo "== auto-merge: bump-at-merge.sh, then merge.sh run, in one go =="
bman() { # checkout, version: the manifests of plugin demo
    local d
    for d in .claude-plugin .codex-plugin; do
        mkdir -p "$1/plugins/demo/$d" && printf '{\n  "name": "demo",\n  "version": "%s"\n}\n' "$2" >"$1/plugins/demo/$d/plugin.json"
    done
}
bcommit() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t commit -q -m "$2"; }
bman "$A_REPO" 0.3.0; bcommit "$A_REPO" demo
alane b
a lane set --repo "$A_REPO" --lane b --key pr --value https://github.com/o/r/pull/3 >/dev/null
echo code >"$A_TMP/wt-b/plugins/demo/b.sh"; bcommit "$A_TMP/wt-b" "fix: b"
anodes b
gated="$(git -C "$A_TMP/wt-b" rev-parse HEAD)"
# another pull request merges first and takes the next version
bman "$A_REPO" 0.3.1; bcommit "$A_REPO" "fix: other"
out="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$A_TMP/wt-b" 2>&1)"
check "the bump merges the base and takes the next version" "BUMPED demo 0.3.2" "$out"
a session automerge on --repo "$A_REPO" --lane b >/dev/null
agh "$(apr b 3 OPEN)"
out="$(a merge run --lane b --repo "$A_REPO" 2>&1)"; rc=$?
check_rc "the bump commit does not make the pass stale: it merges" 0 "$rc"
check "at the bumped head, with no new gate" "pr merge https://github.com/o/r/pull/3 --squash --match-head-commit $(git -C "$A_TMP/wt-b" rev-parse HEAD)" "$(cat "$A_TMP/gh.log")"
check "while the pass is still the one from before the bump" "$gated" "$(al b '.nodes | to_entries | .[0].value.head')"

echo "== auto-merge: a changed plugin needs a version above the current base's =="
alane u
a lane set --repo "$A_REPO" --lane u --key pr --value https://github.com/o/r/pull/5 >/dev/null
echo code >"$A_TMP/wt-u/plugins/demo/u.sh"; bcommit "$A_TMP/wt-u" "feat: u"
anodes u
a session automerge on --repo "$A_REPO" --lane u >/dev/null
ubump() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$A_TMP/wt-u" "$@" 2>&1; }
agh "$(apr u 5 OPEN)"
out="$(a merge sweep --repo "$A_REPO" 2>&1)"
check "the sweep refuses an unbumped lane" "WAIT u plugin demo is at 0.3.1 on the branch, not above 0.3.1 on main" "$out"
# the script prints the resolved path (macOS: /var is /private/var): compare resolved paths
check "the next action is the bump and a push" "bump-at-merge.sh\" --repo \"$(cd "$A_TMP/wt-u" && pwd -P)\" --base main, then push" "$out"
check_absent "unbumped: nothing merged" "pr merge https://github.com/o/r/pull/5" "$(cat "$A_TMP/gh.log")"
check "the bump" "BUMPED demo 0.4.0" "$(ubump --base main)"
agh "$(apr u 5 OPEN)"
check "bumped: ready" "MERGE READY u" "$(a merge check --lane u --repo "$A_REPO" 2>&1)"
# another pull request merges first with the same number: git merges that line cleanly
bman "$A_REPO" 0.4.0; bcommit "$A_REPO" "feat: same number"
out="$(a merge run --lane u --repo "$A_REPO" 2>&1)"
check "a bump made before another merge is stale" "plugin demo is at 0.4.0 on the branch, not above 0.4.0 on main" "$out"
check_absent "stale bump: nothing merged" "pr merge" "$(cat "$A_TMP/gh.log")"
# versions compare as numbers
bman "$A_REPO" 0.10.0; bcommit "$A_REPO" "feat: ten"
check "0.4.0 is below 0.10.0" "not above 0.10.0 on main" "$(a merge check --lane u --repo "$A_REPO" 2>&1)"
check "the redone bump" "BUMPED demo 0.11.0" "$(ubump --base main)"
agh "$(apr u 5 OPEN)"
check "ready again, with no new gate" "MERGE READY u" "$(a merge check --lane u --repo "$A_REPO" 2>&1)"
# the base is the remote's current one, not the last fetched
git clone -q --bare "$A_REPO" "$A_TMP/origin.git"
git -C "$A_REPO" remote add origin "$A_TMP/origin.git"; git -C "$A_REPO" fetch -q origin
git clone -q "$A_TMP/origin.git" "$A_TMP/other"
bman "$A_TMP/other" 0.11.0; bcommit "$A_TMP/other" "feat: elsewhere"; git -C "$A_TMP/other" push -q origin main
agh "$(apr u 5 OPEN)"
check "a base that moved on the remote is fetched" "not above 0.11.0 on origin/main" "$(a merge run --lane u --repo "$A_REPO" 2>&1)"
mv "$A_TMP/origin.git" "$A_TMP/origin.gone"
check "no fetch, no merge" "could not fetch main from origin" "$(a merge run --lane u --repo "$A_REPO" 2>&1)"
check_absent "remote base: nothing merged" "pr merge" "$(cat "$A_TMP/gh.log")"
git -C "$A_REPO" remote remove origin
check "run merges the redone bump" "MERGED u https://github.com/o/r/pull/5" "$(a merge run --lane u --repo "$A_REPO" 2>&1)"

echo "== afk: the tier 1 commands of the settings skill name the question (review round 1) =="
# the commands are read from the settings skill's tier 1 table and run as written
A_ST="$PLUGIN/skills/settings/SKILL.md"
arow() { sed -n '/^| Tier 1: simple, non-destructive situations/,/^$/p' "$A_ST" | grep -F "$1"; }
acmd() { arow "$1" | grep -o "\`lane.sh $2 [^\`]*\`" | head -1 | tr -d '\`'; }
arun() { # documented command, question id: run it on lane st
    local c="$1"
    c="${c//<root>/\"$A_REPO\"}"; c="${c//<lane>/st}"; c="${c//<n>/$2}"; c="${c//<why>/its cause is gone}"
    eval "a lane ${c#lane.sh }" 2>&1
}
A_WCMD="$(acmd 'a stale question or advice item' withdraw)"
A_ACMD="$(acmd "the retry clock's advice" answer)"
check "stale: the withdraw names one question" "--id <n>" "$A_WCMD"
check "advice: the answer names one question" "--id <n>" "$A_ACMD"
A_AJQ='select(.kind == "advice" and .answer == null)'
check "advice: its id is read fresh from the lane" "$A_AJQ" "$(arow "the retry clock's advice")"
a lane new --repo "$A_REPO" --lane st --pattern solo --idea x --gate true --branch feat/st >/dev/null
a lane ask --repo "$A_REPO" --lane st --node impl --kind agent --text "Which port?" >/dev/null
a lane ask --repo "$A_REPO" --lane st --kind advice --text "retried 3 times in 90 min: x" >/dev/null
out="$(a lane answer --repo "$A_REPO" --lane st --by afk --text "keep going" 2>&1)"; rc=$?
check_rc "without --id, two open questions refuse an answer" 2 "$rc"
A_AID="$(a lane show --repo "$A_REPO" --lane st --json | jq -r "[.questions[] | $A_AJQ | .id][0]")"
out="$(arun "$A_ACMD" "$A_AID")"; rc=$?
check_rc "advice: the documented answer runs" 0 "$rc"
check "advice: only the advice question is answered" "keep going afk" "$(al st "(.questions[] | select(.id == $A_AID)) | .answer + \" \" + .answered_by")"
check "advice: the agent's question stays open" "null" "$(al st '.questions[] | select(.kind == "agent") | .answer')"
out="$(arun "$A_ACMD" "$A_AID")"; rc=$?
check_rc "stale advice: the answer is refused" 6 "$rc"
check "stale advice: no other question is answered" "null" "$(al st '.questions[] | select(.kind == "agent") | .answer')"
out="$(a lane withdraw --repo "$A_REPO" --lane st --reason "stale: x" 2>&1)"; rc=$?
check_rc "a withdraw without --id or --kind is refused" 2 "$rc"
A_QID="$(al st '.questions[] | select(.kind == "agent") | .id')"
out="$(arun "$A_WCMD" "$A_QID")"; rc=$?
check_rc "stale: the documented withdraw runs" 0 "$rc"
check "stale: the question is withdrawn with its reason" "true stale: its cause is gone" "$(al st "(.questions[] | select(.id == $A_QID)) | (.withdrawn | tostring) + \" \" + .withdrawn_reason")"

echo "== afk: AFK never closes a lane by itself =="
check "engine.sh close takes only auto-close or the user's yes" "auto-close on" "$(grep -o 'auto-close on' "$PLUGIN/scripts/engine.sh" | head -1)"

rm -rf "$A_TMP"
export XDG_STATE_HOME="$A_STATE_OLD"; unset XDG_CONFIG_HOME
unset -f note ubump bman bcommit ag ready aasj al agh ast dec alane anodes apr refused
