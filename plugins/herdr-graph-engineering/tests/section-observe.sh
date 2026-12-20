#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC2016  # each runner sets PATH for its own subshell only; jq programs in single quotes
# section-observe.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's observability tab (5): view.json carries the lane's audit (its last 200 history
# lines, with history the total) and its decide.sh records (the session files, the last 50 by
# time, with decisions_total), from src/view.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
O_DIR="$O_REPO/.git/herdr-graph"
mkdir -p "$O_TMP/gh"
echo '{}' >"$O_TMP/state.json"
on() { local s="$1"; shift; (cd "$O_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$O_TMP" GH_STUB_DIR="$O_TMP/gh" NO_COLOR=1 TZ=UTC && gh_run "$s" "$@"); }
oview() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$O_DIR/view.json"; }

echo "== observe: audit holds the last 200 history lines, history the total =="
on lane new --repo "$O_REPO" --lane obs --pattern solo --idea x --gate true >/dev/null
on engine pause --repo "$O_REPO" --lane obs --text "test fixture" >/dev/null 2>&1
yq -o=json '.' "$O_DIR/obs.yaml" | jq '.history += [range(1; 251) | "2026-06-15T10:00:00Z note \(.)"]' | yq -P -o=yaml '.' >"$O_DIR/obs.yaml.new" && mv "$O_DIR/obs.yaml.new" "$O_DIR/obs.yaml"
total="$(yq -r '.history | length' "$O_DIR/obs.yaml")"

echo "== observe: decisions come from the session files, for this lane and repository only =="
root="$(cd "$O_REPO" && pwd -P)"
sdir="$XDG_STATE_HOME/herdr-graph/sessions"
mkdir -p "$sdir"
{
    echo "session: s1"
    echo "decisions:"
    for i in $(seq 1 55); do
        printf '  - {id: %s, at: "2026-06-15T10:%02d:00Z", tier: 1, class: answer, lane: obs, repo: "%s", node: impl, what: "w%s", why: "y", source: "the user said yes"}\n' "$i" "$((i % 60))" "$root" "$i"
    done
    printf '  - {id: 56, at: "2026-06-15T11:00:00Z", tier: merge, class: merge, lane: obs, repo: "%s", node: "", what: "merged #1", why: "auto-merge on"}\n' "$root"
    echo '  - {id: 57, at: "2026-06-15T11:00:00Z", tier: 1, class: answer, lane: obs, repo: "/elsewhere", what: "other repo"}'
    echo '  - {id: 58, at: "2026-06-15T11:00:00Z", tier: 1, class: answer, lane: other, repo: "", what: "other lane"}'
} >"$sdir/s1.yaml"
on engine tick --repo "$O_REPO" >/dev/null 2>&1
check_eq "audit: 200 lines" "200" "$(oview obs '.audit | length')"
check_eq "audit: the newest line last" '"2026-06-15T10:00:00Z note 250"' "$(oview obs '.audit[-1]')"
check_eq "audit: history is the whole count" "$total" "$(oview obs '.history')"
check_eq "decisions: 56 of this lane and repository" "56" "$(oview obs '.decisions_total')"
check_eq "decisions: the last 50 by time, the merge last" "50 merge merge" "$(oview obs '"\(.decisions | length) \(.decisions[-1].class) \(.decisions[-1].tier)"' | tr -d '"')"
check_eq "decisions: the source is kept" '"the user said yes"' "$(oview obs '.decisions[0].source')"

echo "== observe: a session file's decisions are parsed once per change of the file =="
ocache="$XDG_STATE_HOME/herdr-graph/view-cache/decisions-s1.json"
check_eq "the parsed decisions are kept, by the file's checksum" "yes" "$([ -s "$ocache" ] && echo yes || echo no)"
# a cache whose key still matches is read as it is: no yq of the session file
{ head -1 "$ocache"; echo '[{"id": 99, "at": "2026-06-15T12:00:00Z", "tier": "1", "class": "answer", "lane": "obs", "repo": "", "node": "", "what": "from the cache", "why": "", "source": ""}]'; } >"$ocache.new" && mv "$ocache.new" "$ocache"
on engine tick --repo "$O_REPO" >/dev/null 2>&1
check_eq "an unchanged session file: its decisions come from the cache" '"from the cache"' "$(oview obs '.decisions[-1].what')"
printf '  - {id: 59, at: "2026-06-15T13:00:00Z", tier: 1, class: answer, lane: obs, repo: "", what: "new one"}\n' >>"$sdir/s1.yaml"
on engine tick --repo "$O_REPO" >/dev/null 2>&1
check_eq "a changed session file is parsed again" '"new one"' "$(oview obs '.decisions[-1].what')"
check_eq "with every decision of it" "57" "$(oview obs '.decisions_total')"
echo '{"id": 1, "at": "2026-06-14T09:00:00Z", "tier": "1", "class": "answer", "lane": "obs", "repo": "", "node": "impl", "what": "archived one", "why": "y", "source": "", "seen": true}' >"$sdir/s1.decisions-archive.jsonl"
on engine tick --repo "$O_REPO" >/dev/null 2>&1
check_eq "the archived decisions count too (decide.sh moves the older seen ones there)" "58" "$(oview obs '.decisions_total')"
# that the tick skip does not watch view-cache is tested by behaviour in section-tickcost.sh

rm -rf "${O_TMP:?}"
