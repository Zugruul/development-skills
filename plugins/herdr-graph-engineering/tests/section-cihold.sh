#!/usr/bin/env bash
# section-cihold.sh -- sourced by run-tests.sh; do not run standalone.
# The engine reads CI before it calls a lane landable (items 7, 17, 31): a lane whose gate was
# `true` ran no local check, so CI on GitHub is its only check. A failed check on the pull request's
# head keeps the lane working, with the reason and one DO line; a check that still runs, or a fresh
# head with workflows and no CI run yet, keeps it working with a WAIT line; a hotfix lane waits for
# no running CI, but a failed check holds it too; every check passed: landable.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$C_REPO/.github/workflows" && echo "on: push" >"$C_REPO/.github/workflows/ci.yml"
git -C "$C_REPO" add -A && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q -m ci
C_HEAD="$(git -C "$C_REPO" rev-parse HEAD)"
C_DIR="$C_REPO/.git/herdr-graph"
cf() { local s="$1"; shift; (cd "$C_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$C_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$C_TMP" GH_STUB_DIR="$C_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
cl() { yq -r "$2" "$C_DIR/$1.yaml"; }
cpr() { # number branch checks-json [head]
    jq -cn --argjson n "$1" --arg b "$2" --argjson c "$3" --arg h "${4:-abc}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", mergeable: "MERGEABLE", isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "leo"}, checks: $c}'; }
cgh() { printf '%s' "$1" >"$C_TMP/gh.json"; mkdir -p "$C_DIR"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' <<<"$1" >"$C_DIR/gh-facts.json"; }
C_FAIL='[{"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "FAILURE"}]'
C_RUN='[{"__typename": "CheckRun", "name": "test", "status": "IN_PROGRESS", "conclusion": ""}]'
C_OK='[{"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "SUCCESS"}]'
printf '{}' >"$C_TMP/state.json"; cgh '{}'
clane() { # lane pattern pr-number
    cf lane new --repo "$C_REPO" --lane "$1" --pattern "$2" --words "a hotfix" --idea x --gate true --branch "feat/$1" >/dev/null 2>&1
    cf lane set --repo "$C_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$3" >/dev/null
    for nd in $(yq -r '.graph | to_entries | .[] | select(.value.after_merge != true) | .key' "$C_DIR/$1.yaml"); do
        ref=(); [ "$nd" != pr ] || ref=(--ref "https://github.com/o/r/pull/$3")
        cf lane node --repo "$C_REPO" --lane "$1" --node "$nd" --status "done" --result pass ${ref[@]+"${ref[@]}"} >/dev/null 2>&1
    done
}

echo "== cihold: a failed CI check keeps a finished lane working (items 7, 17) =="
clane cs solo 51
cgh "{\"https://github.com/o/r/pull/51\": $(cpr 51 feat/cs "$C_FAIL")}"
out="$(cf engine tick --repo "$C_REPO" 2>&1)"
check "a failed check: not landable" "working" "$(cl cs .state)"
check "the reason names the check" "CI check failed: test (PR #51, head abc)" "$(cl cs .state_reason)"
check "the tick says what to do" "DO cs ci-failed: CI check failed: test (PR #51, head abc)" "$out"
cgh "{\"https://github.com/o/r/pull/51\": $(cpr 51 feat/cs "$C_RUN")}"
out="$(cf engine tick --repo "$C_REPO" 2>&1)"
check "a check that runs: still not landable" "working" "$(cl cs .state)"
check "the tick waits for it" "WAIT cs CI runs: test (PR #51, head abc)" "$out"
cgh "{\"https://github.com/o/r/pull/51\": $(cpr 51 feat/cs "$C_OK")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "every check passed: landable" "landable" "$(cl cs .state)"
cgh "{\"https://github.com/o/r/pull/51\": $(cpr 51 feat/cs "$C_FAIL")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "a landable lane whose CI then fails goes back to working" "working" "$(cl cs .state)"

echo "== cihold: a fresh head with workflows and no CI run yet is not green (item 31) =="
clane cn solo 52
cgh "{\"https://github.com/o/r/pull/52\": $(cpr 52 feat/cn '[]' "$C_HEAD")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "no check yet on a young head: not landable" "working" "$(cl cn .state)"
check "the reason says so" "no CI run yet on head ${C_HEAD:0:7}" "$(cl cn .state_reason)"
cgh "{\"https://github.com/o/r/pull/52\": $(cpr 52 feat/cn '[]' "$C_HEAD")}"
HERDR_GRAPH_CI_GRACE=0 cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "past the grace with no check: the repository has no CI for it, landable" "landable" "$(cl cn .state)"

echo "== cihold: a hotfix lane waits for no running CI, but a failed check holds it =="
clane ch hotfix 53
cgh "{\"https://github.com/o/r/pull/53\": $(cpr 53 feat/ch "$C_RUN")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "running CI: a hotfix lane is landable" "landable" "$(cl ch .state)"
cgh "{\"https://github.com/o/r/pull/53\": $(cpr 53 feat/ch "$C_FAIL")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "a failed check: the hotfix lane is held" "working" "$(cl ch .state)"

echo "== cihold: the gate policy ci-browser: landable only when CI passed =="
cf session setting gate-policy ci-browser >/dev/null
cgh "{\"https://github.com/o/r/pull/52\": $(cpr 52 feat/cn '[]' "$C_HEAD"), \"https://github.com/o/r/pull/53\": $(cpr 53 feat/ch "$C_RUN")}"
HERDR_GRAPH_CI_GRACE=0 cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "no check at all, past the grace: not landable" "working" "$(cl cn .state)"
check "the reason says that no check passed" "no CI check passed on head ${C_HEAD:0:7}" "$(cl cn .state_reason)"
check "a hotfix lane waits for a running CI too" "working" "$(cl ch .state)"
cgh "{\"https://github.com/o/r/pull/52\": $(cpr 52 feat/cn "$C_OK" "$C_HEAD"), \"https://github.com/o/r/pull/53\": $(cpr 53 feat/ch "$C_OK")}"
cf engine tick --repo "$C_REPO" >/dev/null 2>&1
check "CI passed: landable" "landable landable" "$(cl cn .state) $(cl ch .state)"
cf session setting gate-policy clear >/dev/null

echo "== cihold: a gate that runs on an older head than the branch is stale (item 3) =="
C_OLD="$C_HEAD"
git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m newer
C_NEW="$(git -C "$C_REPO" rev-parse HEAD)"
cf lane new --repo "$C_REPO" --lane gs --pattern solo --idea x --gate "sleep 600" --branch feat/gs >/dev/null 2>&1
cf lane set --repo "$C_REPO" --lane gs --key pr --value "https://github.com/o/r/pull/55" >/dev/null
cf lane node --repo "$C_REPO" --lane gs --node impl --status "done" --result pass >/dev/null 2>&1
C_RUN="$(cf lane node --repo "$C_REPO" --lane gs --node tests --status running 2>/dev/null | awk '/^RUN/ {print $2}')"
mkdir -p "$C_DIR/gates/gs"
cgate() { # head: the running gate's heartbeat, its process alive
    jq -cn --arg r "$C_RUN" --arg h "$1" --arg log "$C_DIR/gates/gs/tests.$C_RUN.log" --arg d "$C_REPO" --argjson p "$$" \
        '{lane: "gs", node: "tests", run: $r, pane: "w1:p2", pid: $p, dir: $d, head: $h, log: $log, started: 1, finished: false}' >"$C_DIR/gates/gs/tests.json"
    : >"$C_DIR/gates/gs/tests.$C_RUN.log"
}
cgate "$C_OLD"
cgh "{\"https://github.com/o/r/pull/55\": $(cpr 55 feat/gs "$C_OK" "$C_NEW")}"
out="$(cf engine tick --repo "$C_REPO" --lane gs 2>&1)"
check "the branch moved past the running gate's head: stale" "DO gs gate-stale: tests runs on ${C_OLD:0:7}, the pull request head is ${C_NEW:0:7}" "$out"
cf engine tick --repo "$C_REPO" --lane gs >/dev/null 2>&1
check "the view says it under attention" "tests: the gate runs on ${C_OLD:0:7}, an older head than the pull request head ${C_NEW:0:7}" "$(jq -r '.[] | select(.lane == "gs") | .attention[]' "$C_DIR/view.json")"
cgate "$C_NEW"
out="$(cf engine tick --repo "$C_REPO" --lane gs 2>&1)"
check_absent "a gate on the pull request head is not stale" "gate-stale" "$out"
cgate "$C_NEW"
cgh "{\"https://github.com/o/r/pull/55\": $(cpr 55 feat/gs "$C_OK" "$C_OLD")}"
check_absent "a gate ahead of a pull request not pushed yet is not stale" "gate-stale" "$(cf engine tick --repo "$C_REPO" --lane gs 2>&1)"

rm -rf "${C_TMP:?}"
unset -f cf cl cpr cgh clane cgate
