#!/usr/bin/env bash
# shellcheck disable=SC2034  # N_COM is read by the helpers of _aftermerge.sh
# section-aftermerge.sh -- sourced by run-tests.sh; do not run standalone.
# A lane with an after-merge entry that is not met (lane.sh done-extra --after-merge) stays open: no
# path that finishes a lane by itself (close-on-merge, auto-done, a lifecycle stage, auto-close) moves
# it on or releases its implementer, and each tick says in one line what it waits for. Once the entry
# is met the lane goes on; the user's own word (done, close, force close) works at any time. The same
# paths never finish a lane while a node of it runs again after the merge.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_aftermerge.sh
. "$HERE/_aftermerge.sh"

echo "== aftermerge: auto-done waits for the entry, then goes on =="
nlane a 11 "the second part is merged"
nset auto-done on a
ntick a >/dev/null
out="$(ntick a)"
check_eq "auto-done on: the lane stays merged" "merged" "$(nl a .state)"
check_eq "its implementer is not released" "owned" "$(nagent a)"
check_absent "nor its pane closed" "pane close" "$(cat "$N_TMP/calls.log")"
check "the tick says what it waits for" "WAIT a planned after the merge: the second part is merged" "$out"
check "and the command that ends the wait" "lane.sh done-extra --lane a --met 1" "$out"
check_eq "in one line" "1" "$(nwaits a "$out")"
nq lane done-extra --repo "$N_REPO" --lane a --met 1 >/dev/null
ntick a >/dev/null
check_eq "the entry met: the lane closes as before" "closed" "$(nl a .state)"
check "through DONE" "state merged -> done" "$(nl a '.history[]')"

N_COM=off
nlane b 12 "the second part is merged"
nset auto-done on b
out="$(ntick b)"; out="$out"$'\n'"$(ntick b)"
check_eq "close-on-merge off, auto-done on: the lane stays merged" "merged" "$(nl b .state)"
check_eq "its implementer is not released" "owned" "$(nagent b)"
check "the tick says what it waits for" "WAIT b planned after the merge: the second part is merged" "$out"
nq lane done-extra --repo "$N_REPO" --lane b --met 1 >/dev/null
ntick b >/dev/null
check_eq "the entry met: DONE" "done" "$(nl b .state)"
check_eq "and its agent released" "released" "$(nagent b)"

echo "== aftermerge: both settings off, and an implementer that is gone =="
nlane c 13 "the second part is merged"
out="$(ntick c)"
check "auto-done off: the same line, never 'mark it done'" "WAIT c planned after the merge: the second part is merged" "$out"
check_eq "one line" "1" "$(nwaits c "$out")"
printf '{"agents": {}}' >"$N_TMP/state.json"
ntick c >/dev/null; ntick c >/dev/null
check_eq "no live agent: the lane still stays merged" "merged" "$(nl c .state)"

echo "== aftermerge: dispose.sh without the user's word =="
nlane d 14 "the second part is merged"
ntick d >/dev/null
nset auto-done on d
out="$(nx dispose --repo "$N_REPO" --lane d 2>&1)"; rc=$?
check_rc "auto-done's release is refused" 6 "$rc"
check "with the reason" "NOT DISPOSED: planned after the merge: the second part is merged" "$out"
out="$(nx dispose --repo "$N_REPO" --lane d --yes 2>&1)"
check "the user's yes releases" "DISPOSED d" "$out"

echo "== aftermerge: a lifecycle stage does not finish it =="
nlane e 15 "the second part is merged"
ntick e >/dev/null
nflow e merged
nset auto-done on e
out="$(ntick e)"
check_eq "a stage with lane: done: it stays merged" "merged" "$(nl e .state)"
check_eq "its implementer is not released" "owned" "$(nagent e)"
check "the tick says what it waits for" "WAIT e planned after the merge: the second part is merged" "$out"
nq lane done-extra --repo "$N_REPO" --lane e --met 1 >/dev/null
ntick e >/dev/null
check_eq "the entry met: DONE by its stage" "done" "$(nl e .state)"
nq lane done-extra --repo "$N_REPO" --lane e --text "one more part" --after-merge >/dev/null
nflow e live-ok
ntick e >/dev/null
check_eq "the last stage does not close it while an entry is open" "done" "$(nl e .state)"
nq lane done-extra --repo "$N_REPO" --lane e --met 2 >/dev/null
ntick e >/dev/null
check_eq "the entry met: closed by its last stage" "closed" "$(nl e .state)"

an_end
