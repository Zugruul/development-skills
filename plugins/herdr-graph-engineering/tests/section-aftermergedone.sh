#!/usr/bin/env bash
# shellcheck disable=SC2034  # N_COM is read by the helpers of _aftermerge.sh
# section-aftermergedone.sh -- sourced by run-tests.sh; do not run standalone.
# The after-merge entry (section-aftermerge.sh), part two: a DONE lane with an open entry is not closed
# by a setting; the user's own word (done, close, force close) works at any time; prune keeps the
# implementer; the view and the resume block show the entry; and no path that finishes a lane by
# itself acts while a node of it runs again after the merge.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_aftermerge.sh
. "$HERE/_aftermerge.sh"
N_COM=off

echo "== aftermerge: a DONE lane with an open entry is not closed by a setting =="
nlane f 16
nset auto-done on f
ntick f >/dev/null
check_eq "it is DONE" "done" "$(nl f .state)"
nq lane done-extra --repo "$N_REPO" --lane f --text "the second part is merged" --after-merge >/dev/null
nset auto-close on f
out="$(ntick f)"
check_eq "auto-close on: not closed" "done" "$(nl f .state)"
check "the tick says what it waits for" "WAIT f planned after the merge: the second part is merged" "$out"
check "the panel's lane names it" "planned after the merge: the second part is merged" "$(jq -r '.[] | select(.lane == "f") | .attention | join("|")' "$N_DIR/view.json")"
out="$(nx engine close --repo "$N_REPO" --lane f 2>&1)"; rc=$?
check_rc "a close with no yes is refused" 6 "$rc"
check "with the reason" "NOT CLOSED: planned after the merge: the second part is merged" "$out"
out="$(CLOSE_PERM="afk cleanup" nx engine close --repo "$N_REPO" --lane f 2>&1)"
check "so is an AFK worktree removal" "NOT CLOSED: planned after the merge" "$out"
out="$(nx engine close --repo "$N_REPO" --lane f --yes 2>&1)"
check "the user's yes closes it" "CLOSED f" "$out"

echo "== aftermerge: the user's word on a MERGED lane =="
nlane g 17 "the second part is merged"
nset auto-done on g
ntick g >/dev/null
out="$(nx engine close --repo "$N_REPO" --lane g --force --yes --text "stop it" 2>&1)"
check "a force close works" "CLOSED g" "$out"
nlane h 18 "the second part is merged"
nset auto-done on h
nset auto-close on h
ntick h >/dev/null
nx engine "done" --repo "$N_REPO" --lane h --yes --text "drop the second part" >/dev/null 2>&1
ntick h >/dev/null
check_eq "done on the user's word: auto-close goes on" "closed" "$(nl h .state)"

# done on the user's word, with no pull request, while a node still counts as running (its work stopped): the close question
# comes as before; a node started again after that holds it
nq lane new --repo "$N_REPO" --lane j --pattern pair --idea x --gate true --branch feat/j >/dev/null
nq lane node --repo "$N_REPO" --lane j --node impl --status running --agent claude-j >/dev/null 2>&1
nx engine "done" --repo "$N_REPO" --lane j --yes --text "stop here" >/dev/null 2>&1
ntick j >/dev/null
check_eq "done on the user's word with an old running node: the close question is asked" "1" "$(nl j '[.questions[] | select(.kind == "close")] | length')"
nq lane node --repo "$N_REPO" --lane j --node impl --status running --agent claude-j >/dev/null 2>&1
ntick j >/dev/null
check_eq "a node that starts after the done opens it again" "working running" "$(nl j '.state + " " + .nodes.impl.status')"

echo "== aftermerge: prune keeps the implementer while an entry is open =="
nlane i 19 "the second part is merged"
yq -i '.graph.look = {"agent": "reviewer", "needs": ["impl"]} | .nodes.look = {"status": "done", "result": "pass", "agent": "claude-i-look", "run": "9999999999-1"}' "$N_DIR/i.yaml"
check "an open entry: kept" "KEEP i claude-i " "$(HERDR_GRAPH_PRUNE=on nx prune --repo "$N_REPO" --lane i --dry-run 2>&1)"
nq lane done-extra --repo "$N_REPO" --lane i --met 1 >/dev/null
check "the entry met: it goes as before" "WOULD PRUNE i claude-i " "$(HERDR_GRAPH_PRUNE=on nx prune --repo "$N_REPO" --lane i --dry-run 2>&1)"

echo "== aftermerge: the view and the resume block show the entry =="
nlane v 20 "the second part is merged"
ntick v >/dev/null
nv() { jq -r --arg l "$1" '.[] | select(.lane == $l) | '"$2" "$N_DIR/view.json"; }
check "the lane's attention names it" "follow-up: the second part is merged" "$(nv v '.attention | join("|")')"
check "its next step waits for it, not for a release" "after the merge: the second part is merged" "$(nv v .next_step.waits_for)"
check_eq "the engine holds it: no card asks to move it to DONE" "engine after-merge entry open" "$(nv v '.finish | "\(.by) \(.why)"')"
out="$(nx resume --repo "$N_REPO" 2>&1)"
check "the resume block marks it as after the merge" "extra: [ ] the second part is merged (after the merge)" "$out"
check "and says how to meet it" "lane.sh done-extra --lane v --met 1" "$out"

echo "== aftermerge: a node that runs again after the merge is never finished under =="
for k in on off; do
    N_COM=off; nlane "r$k" "3${#k}"; ntick "r$k" >/dev/null
    check_eq "close-on-merge $k: starts merged" "merged" "$(nl "r$k" .state)"
    N_COM=$k; nset auto-done on "r$k"; nset auto-close on "r$k"
    nq lane node --repo "$N_REPO" --lane "r$k" --node impl --status running --goal "part two" --why follow-up --agent "claude-r$k" >/dev/null 2>&1
    out="$(nx dispose --repo "$N_REPO" --lane "r$k" 2>&1)"
    check "close-on-merge $k: auto-done's release is refused at once, before a tick" "NOT DISPOSED: node impl runs" "$out"
    ntick "r$k" >/dev/null
    check_eq "close-on-merge $k: the lane works on" "working" "$(nl "r$k" .state)"
    check_eq "close-on-merge $k: its agent is not released" "owned" "$(nagent "r$k")"
done
N_COM=off
# the re-opened work is not marked (a lane whose merge has no settle record): its lifecycle must not finish it
nlane s 40; ntick s >/dev/null
yq -i 'del(.settled)' "$N_DIR/s.yaml"
nflow s merged
nset auto-done on s
nq lane node --repo "$N_REPO" --lane s --node impl --status running --goal "part two" --why follow-up --agent claude-s >/dev/null 2>&1
out="$(ntick s)"
check_eq "a lifecycle stage: the lane is not done while the node runs" "merged" "$(nl s .state)"
check_eq "and its agent is not released" "owned" "$(nagent s)"
check "the tick says what it waits for" "WAIT s node impl runs" "$out"
# a DONE lane whose pull request is merged is WORKING while a node runs again, and never closes under it
nq lane node --repo "$N_REPO" --lane s --node impl --status "done" --result pass >/dev/null 2>&1
ntick s >/dev/null
check_eq "the node over: DONE" "done" "$(nl s .state)"
nq lane node --repo "$N_REPO" --lane s --node impl --status running --goal "part three" --why follow-up --agent claude-s >/dev/null 2>&1
nflow s live-ok
out="$(ntick s)"
check_eq "a DONE lane: opened, not closed by its last stage while the node runs" "working running" "$(nl s '.state + " " + .nodes.impl.status')"
nset auto-close on s
out="$(nx engine close --repo "$N_REPO" --lane s 2>&1)"
check "nor by auto-close" "NOT CLOSED: lane s is working" "$out"

unset -f nv
unset k
an_end
