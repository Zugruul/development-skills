#!/usr/bin/env bash
# _aftermerge.sh -- shared setup of the section-aftermerge*.sh files; each sources it. Not runnable
# standalone. Each section gets its own scratch repository, so the sections run side by side.
#   an_end    removes the scratch folder and the helpers
# shellcheck disable=SC2034  # N_COM and N_DIR are used by the sections
N_TMP="$(cd "$(mktemp -d)" && pwd -P)"
N_REPO="$N_TMP/repo"
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
N_DIR="$N_REPO/.git/herdr-graph"
N_COM=on
nx() { local s="$1"; shift; (cd "$N_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_CLOSE_ON_MERGE="$N_COM" XDG_CONFIG_HOME="$N_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# a fixture write with no tick after it (each lane.sh write runs a whole tick)
nq() { local s="$1"; shift; (cd "$N_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID XDG_CONFIG_HOME="$N_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$N_TMP" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
nl() { if [ -f "$N_DIR/$1.yaml" ]; then yq -r "$2" "$N_DIR/$1.yaml"; else yq -r "$2" "$N_DIR/closed/$1.yaml"; fi; }
ntick() { nx engine tick --act --repo "$N_REPO" --lane "$1" 2>&1; }
nset() { nx session setting "$1" "$2" --repo "$N_REPO" --lane "$3" >/dev/null; }
# a pair lane with its merged pull request, every node passed, its implementer idle in pane p-<lane>
nlane() { # lane pr-number [entry]
    nq lane new --repo "$N_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" >/dev/null
    jq -cn --arg a "claude-$1" --arg p "p-$1" '{agents: {($a): {name: $a, pane_id: $p, agent: "claude", agent_status: "idle", cwd: "/x"}}}' >"$N_TMP/state.json"
    : >"$N_TMP/calls.log"
    nq lane node --repo "$N_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null 2>&1
    nq lane set --repo "$N_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    [ -z "${3:-}" ] || nq lane done-extra --repo "$N_REPO" --lane "$1" --text "$3" --after-merge >/dev/null
    nq lane node --repo "$N_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
    jq -cn --argjson n "$2" --arg b "feat/$1" '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "MERGED", isDraft: false,
        isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "someone"}}}' >"$N_TMP/gh.json"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' "$N_TMP/gh.json" >"$N_DIR/gh-facts.json"
}
nagent() { nl "$1" '.owned[] | select(.kind == "agent") | .status'; }
nwaits() { grep -c "^WAIT $1 " <<<"$2"; }

# nflow LANE STAGE: the lane has joined a lifecycle and reached STAGE (merged: lane done; live-ok: lane closed)
nflow() {
    mkdir -p "$N_TMP/config/herdr-graph/lifecycles" "$N_DIR/lifecycle"
    printf '%s\n' 'name: flow' 'stages:' '  - {id: merged, on: pr-merged, manual: true, by: me, lane: done}' \
        '  - {id: live-ok, on: validated, by: me, lane: closed}' >"$N_TMP/config/herdr-graph/lifecycles/flow.yaml"
    jq -cn --arg s "$2" '{name: "flow", stage: $s, history: [{stage: $s, at: "2026-01-01T10:00:00Z", by: "me"}]}' >"$N_DIR/lifecycle/$1.json"
}
an_end() { rm -rf "${N_TMP:?}"; unset -f nflow nx nq nl ntick nset nlane nagent nwaits an_end; unset N_TMP N_REPO N_DIR N_COM; }
