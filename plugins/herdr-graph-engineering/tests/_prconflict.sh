#!/usr/bin/env bash
# _prconflict.sh -- shared helper of section-prconflict*.sh: a repository with one lane, a stub GitHub
# whose answer pcpr sets, and pcread, one cycle of the fetcher and one tick. Sourced, not run.
# shellcheck disable=SC2034  # the sections read PC_TWO and PC_FAR
PC_TMP="$(mktemp -d)"
PC_REPO="$PC_TMP/app"
PC_DIR="$PC_REPO/.git/herdr-graph"
PC_ONE="https://github.com/o/app/pull/1"
PC_TWO="https://github.com/o/app/pull/2"
PC_FAR="https://github.com/o/lib/pull/7"
mkdir -p "$PC_TMP/gh"
printf '{"agents":{}}' >"$PC_TMP/state.json"
pcx() { local s="$1"; shift; (cd "$PC_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID \
    XDG_STATE_HOME="$PC_TMP/state" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$PC_TMP" GH_STUB_DIR="$PC_TMP/gh" \
    HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# pcpr URL STATE MERGEABLE HEAD [BRANCH]: the pull request as GitHub answers it now
pcpr() {
    local j='{}'
    [ ! -f "$PC_TMP/gh/gh.json" ] || j="$(cat "$PC_TMP/gh/gh.json")"
    jq -c --arg u "$1" --arg s "$2" --arg m "$3" --arg h "$4" --arg b "${5:-side}" '.[$u] = {number: ($u | split("/") | last | tonumber), url: $u, state: $s, mergeable: $m, headRefOid: $h,
        headRefName: $b, isDraft: false, isCrossRepository: false, baseRefName: "main", createdAt: "2999-01-01T00:00:00Z", title: "change"}' <<<"$j" >"$PC_TMP/gh/gh.json"
}
# pcread: the timer's next cycle, then the engine's tick (it writes the lane facts from the cache)
pcread() {
    [ ! -f "$PC_DIR/gh-facts.json" ] || { jq '.fetched_at = "2000-01-01T00:00:00Z"' "$PC_DIR/gh-facts.json" >"$PC_TMP/c" && mv "$PC_TMP/c" "$PC_DIR/gh-facts.json"; }
    pcx ghfacts fetch --repo "$PC_REPO" >/dev/null 2>&1
    pcx engine tick --repo "$PC_REPO" >/dev/null 2>&1
}
pccache() { jq -c "$1" "$PC_DIR/gh-facts.json"; }
# pcview JQ: of the lane's entry in the view that the tick wrote
pcview() { jq -c ".[] | select(.lane == \"one\") | $1" "$PC_DIR/view.json"; }
pcmarks() { pcview '[.prs[] | select(.conflict == true) | .number] | sort'; }
pctext() { pcx status --text --no-gh --repo "$PC_REPO" | grep -o 'pr: #[0-9]*[*]* ' | tr -d '\n'; }

git init -q -b main "$PC_REPO" && git -C "$PC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$PC_REPO" remote add origin https://github.com/o/app.git
pcx lane new --repo "$PC_REPO" --lane one --pattern solo --idea x --gate true --branch feat/one >/dev/null 2>&1
pcx lane set --repo "$PC_REPO" --lane one --key pr --value "$PC_ONE" >/dev/null 2>&1

