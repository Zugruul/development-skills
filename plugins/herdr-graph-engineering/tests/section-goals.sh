#!/usr/bin/env bash
# section-goals.sh -- sourced by run-tests.sh; do not run standalone.
# Phase goals: lane.sh keeps one goal for each piece of work on a node (.goals, never
# removed), status.sh summarizes the current or last one, each gate run keeps its own log,
# and large lane data never reaches jq as one argument.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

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

echo "== goals: a lane larger than one jq argument =="
onew big
onew small
head -c 140000 /dev/zero | tr '\0' x >"$O_TMP/huge.txt"
HUGE="$O_TMP/huge.txt" yq -i '.idea = load_str(strenv(HUGE)) | .notes = [{"at": "2026-01-01T00:00:00Z", "text": load_str(strenv(HUGE))}]' "$O_DIR/big.yaml"
out="$(og status --json --repo "$O_REPO" 2>&1)"
check "status.sh reads a lane file above 128 KiB" "big small" "$(jq -r '[.[].lane] | sort | join(" ")' <<<"$out" 2>&1)"
out="$(og measure --repo "$O_REPO" 2>&1)"
check "measure.sh reads it" "big" "$out"
check_absent "with no argument error" "Argument list too long" "$out"
out="$(og resume --repo "$O_REPO" 2>&1)"
check "resume.sh keeps the large lane in its block" "lane big " "$out"
check "and the lane beside it" "lane small " "$out"
check_absent "with no argument error there" "Argument list too long" "$out"
og session set --key pane --value w1:p1 >/dev/null 2>&1; og session set --key orchestrator --value graph >/dev/null 2>&1
for l in big small; do og lane set --repo "$O_REPO" --lane "$l" --key owner --value graph >/dev/null; done
og lane ask --repo "$O_REPO" --lane small --node impl --kind agent --text "which one?" >/dev/null
out="$(HERDR_GRAPH_NO_SIGNAL=1 og notify reconcile --session graph --full 2>&1)"; rc=$?
check_rc "the notify.sh event pass takes a large view" 0 "$rc"
check_absent "with no argument error in it" "Argument list too long" "$out"
check "and records the event of the other lane" "small" "$(og notify list --session graph 2>&1)"

rm -rf "$O_TMP"
unset XDG_CONFIG_HOME
unset -f og onew olf
