#!/usr/bin/env bash
# _goals.sh -- shared setup of the section-goals*.sh files; each sources it. Not runnable standalone.
# Each section gets its own scratch repository, so a status.sh or lane.sh call reads only the
# lanes of its own section (one repository for all of them made the goals tests run near the
# section time limit on a loaded host).
#   goals_end    removes the scratch folder and the helpers
O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$O_TMP/config"
og() { local s="$1"; shift; (cd "$O_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 HERDR_GRAPH_INTERVAL=0.2 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$O_TMP/state.json"
: >"$O_TMP/calls.log"
O_DIR="$(git -C "$O_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
onew() { og lane new --repo "$O_REPO" --lane "$1" --pattern "${2:-solo}" --idea "${3:-add a limiter}" --gate "${4:-npm test}" >/dev/null; }
olf() { yq -r "$1" "$O_DIR/$2.yaml"; }
ol() { og lane "$@" --repo "$O_REPO"; }
onode() { ol node --lane "$1" --node "$2" --status "$3" "${@:4}"; }
# a gate marked failed with the tick held: since #834 each tick retries a failed gate itself, and
# these checks read the failed node, or call lane.sh retry on it, before any tick (as #849)
ofail() { HERDR_GRAPH_IN_TICK=1 onode "$1" "$2" failed "${@:3}"; }
# the goals of a node, then one jq program over them
gq() { yq -o=json '.' "$O_DIR/$1.yaml" | jq -r --arg n "$2" "[(.goals // [])[] | select(.node == \$n)] | $3"; }
ghash() { cksum <"$1" | tr -s ' ' | sed 's/^ //; s/ $//'; }
printf 'FAIL x\n' >"$O_TMP/log1"
printf 'when: "x"\nnodes:\n  approve: {human: "OK?"}\ndone: [report]\n' >"$O_TMP/human.yaml"
hnew() { og lane new --repo "$O_REPO" --lane "$1" --pattern-file "$O_TMP/human.yaml" --idea x >/dev/null; }
goals_end() {
    rm -rf "${O_TMP:?}"
    unset XDG_CONFIG_HOME
    unset -f og onew olf hbq gatelane gaterun unrecorded rg ol onode gq ghash bad mnew hnew st_adopt sj sg line pp pn pframe gl flat click rowof goals_end
}
