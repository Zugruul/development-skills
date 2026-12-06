#!/usr/bin/env bash
# section-retry.sh -- sourced by run-tests.sh; do not run standalone.
# Retry limits (plan G.7): no default limit; a pattern or lane may still set max 1-10; readers show
# "retry n" without a max (src/goalline.sh retry_text). The preview pattern (G.5): plan, review,
# approve (retry to plan on changes), impl, impl-review, tests. test_retry_no_default_limit.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Y_TMP="$(mktemp -d)"
Y_REPO="$Y_TMP/repo"
git init -q -b main "$Y_REPO" && git -C "$Y_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
yr() { local s="$1"; shift; (cd "$Y_REPO" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$Y_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$Y_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$Y_TMP/state.json"

echo "== retry: test_retry_no_default_limit (G.7) =="
# the one exception: the opt-in browser check stops after two rounds back to impl (the approved plan)
check "no shipped pattern sets a retry max, but the browser check" "" "$(for f in "$PLUGIN"/patterns/*.yaml; do yq -r '[.nodes | to_entries[] | select(.key != "browser") | .value.retry.max // empty] | length' "$f" | grep -v '^0$'; done)"
for p in solo fast pair improve preview atomic; do
    yr lane new --repo "$Y_REPO" --lane "p-$p" --pattern "$p" --idea x --gate true --input quick=true --input base=main --input remote=origin >/dev/null 2>&1
done
check "and no lane from them has one, but the browser check" "0" "$(for f in "$Y_REPO"/.git/herdr-graph/p-*.yaml; do yq -r '[.graph | to_entries[] | select(.key != "browser") | .value.retry.max // empty] | length' "$f"; done | grep -vc '^0$')"
cat >"$Y_TMP/two.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl], retry: {to: impl, max: 2, on: fail}}
done: [draft-pr, {gate: tests}]
YAML
yr lane new --repo "$Y_REPO" --lane m2 --pattern-file "$Y_TMP/two.yaml" --idea x --gate true >/dev/null
yfail() { yr lane node --repo "$Y_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1; HERDR_GRAPH_IN_TICK=1 yr lane node --repo "$Y_REPO" --lane "$1" --node tests --status failed --result fail --exit 1 >/dev/null 2>&1; yr lane retry --repo "$Y_REPO" --lane "$1" --node tests 2>&1; }
yfail m2 >/dev/null; yfail m2 >/dev/null
check "a max of 2 stops at 2 and asks" "RETRY LIMIT m2" "$(yfail m2)"
for _ in 1 2 3 4 5 6; do yfail p-solo >/dev/null; done
out="$(yfail p-solo)"
check "without a max the 7th retry runs" "RETRY p-solo impl 7" "$out"
check "with no limit question" "0" "$(yq -r '[.questions[] | select(.answer == null)] | length' "$Y_REPO/.git/herdr-graph/p-solo.yaml")"
sed 's/max: 2/max: 11/' "$Y_TMP/two.yaml" >"$Y_TMP/eleven.yaml"
check "check-pattern refuses max 11" "max" "$(yr check-pattern "$Y_TMP/eleven.yaml" --repo "$Y_REPO" 2>&1)"
check "the status line shows retry 7" "retry 7" "$(yr status --text --repo "$Y_REPO" 2>/dev/null)"
check_absent "never max null" "null" "$(yr status --text --repo "$Y_REPO" 2>/dev/null)"
check "one retry_text for every reader" "def retry_text" "$(cat "$PLUGIN/scripts/src/goalline.sh")"

echo "== retry: the preview pattern (G.5) =="
pv="$PLUGIN/patterns/preview.yaml"
check "plan, review, approve, impl, impl-review, impl-review-post, tests" "plan review approve impl impl-review impl-review-post tests" "$(yq -r '.nodes | keys | join(" ")' "$pv")"
check "approve retries the plan on changes" "plan changes" "$(yq -r '.nodes.approve.retry | "\(.to) \(.on)"' "$pv")"
check "impl-review is an adversarial read-only review of impl" "reviewer read impl" "$(yq -o=json '.nodes."impl-review"' "$pv" | jq -r '"\(.agent) \(.access) \(.needs | join(","))"')"
check "it retries impl on changes" "impl changes" "$(yq -r '.nodes."impl-review".retry | "\(.to) \(.on)"' "$pv")"
check "tests need impl-review, when pass, retry impl on fail" "impl-review pass impl fail" "$(yq -o=json '.nodes.tests' "$pv" | jq -r '"\(.needs | join(",")) \(.when) \(.retry.to) \(.retry.on)"')"
check "it is a valid pattern" "PATTERN OK" "$(yr check-pattern --name preview --repo "$Y_REPO" 2>&1)"

rm -rf "$Y_TMP"
unset -f yr yfail
