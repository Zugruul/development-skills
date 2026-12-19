#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-setticket.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh set --key ticket: a ticket attached to a lane that already runs (made after the lane), changed or
# cleared. It writes .inputs.ticket, the field the standup reads first, and one history line; a bad value
# (a newline, too long) is refused and changes nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TK_TMP="$(mktemp -d)"
TK_REPO="$TK_TMP/repo"
git init -q -b main "$TK_REPO" && git -C "$TK_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TK_DIR="$TK_REPO/.git/herdr-graph"
printf '{}' >"$TK_TMP/state.json"
tk() { (cd "$TK_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TK_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$TK_REPO" 2>&1); }
tkl() { yq -o=json '.' "$TK_DIR/$1.yaml" | jq -c "$2"; }

tk new --lane t --pattern solo --idea "Make the export faster. Then more." --gate true >/dev/null
tk standup add --lane t --type main --text "stream rows instead of buffering" >/dev/null
check_eq "a new lane has no ticket" "null" "$(tkl t '.inputs.ticket')"
out="$(tk standup copy --lane t)"
check_absent "standup before: no ticket" "PAY-42" "$out"

echo "== set: a ticket made after the lane =="
out="$(tk set --lane t --key ticket --value PAY-42)"; rc=$?
check_eq "set ticket: exit 0" "0" "$rc"
check "set ticket: says so" "TICKET t PAY-42" "$out"
check_eq "set ticket: writes .inputs.ticket" '"PAY-42"' "$(tkl t '.inputs.ticket')"
check "set ticket: one history line" "ticket = PAY-42" "$(tkl t '.history[-1]')"
out="$(tk standup copy --lane t)"
check "standup copy names the ticket" "(PAY-42)" "$out"
out="$(tk standup show --lane t)"
check "standup show names the ticket" "PAY-42" "$out"

echo "== set: change it =="
tk set --lane t --key ticket --value PAY-43 >/dev/null
check_eq "change ticket: the new value" '"PAY-43"' "$(tkl t '.inputs.ticket')"
out="$(tk standup copy --lane t)"
check "standup copy names the new ticket" "(PAY-43)" "$out"
check_absent "standup copy forgets the old ticket" "PAY-42" "$out"

echo "== set: refuse a bad value, nothing changes =="
out="$(tk set --lane t --key ticket --value "$(printf 'PAY-1\nPAY-2')")"; rc=$?
check_eq "a newline: refused (2)" "2" "$rc"
check "a newline: says why" "one line" "$out"
out="$(tk set --lane t --key ticket --value "$(printf 'x%.0s' $(seq 1 201))")"; rc=$?
check_eq "too long: refused (2)" "2" "$rc"
check "too long: says why" "at most 200" "$out"
out="$(tk set --lane t --key ticket --value "   ")"; rc=$?
check_eq "blank: refused (2)" "2" "$rc"
check_eq "refused: the ticket stays" '"PAY-43"' "$(tkl t '.inputs.ticket')"
out="$(tk set --lane t --key ticket)"; rc=$?
check_eq "no --value: refused (2)" "2" "$rc"
check "no --value: says how to clear" '--value ""' "$out"
check_eq "no --value: the ticket stays" '"PAY-43"' "$(tkl t '.inputs.ticket')"

echo "== set: clear it =="
out="$(tk set --lane t --key ticket --value "")"; rc=$?
check_eq "clear ticket: exit 0" "0" "$rc"
check "clear ticket: says so" "TICKET t cleared" "$out"
check_eq "clear ticket: the field is gone" "false" "$(tkl t '.inputs | has("ticket")')"
check "clear ticket: one history line" "ticket cleared" "$(tkl t '.history[-1]')"
out="$(tk standup copy --lane t)"
check_absent "standup after clear: no ticket" "PAY-43" "$out"

echo "== docs: usage, README and the skills name it =="
check "lane.sh usage names --key ticket" "ticket" "$(sed -n '/lane.sh set --lane L --key/p' "$PLUGIN/scripts/lane.sh")"
check "README: set --key ticket" "set --lane <lane> --key ticket" "$(cat "$PLUGIN/README.md")"
check "orchestrate skill: the ticket input" "--input ticket=" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "router: set --key ticket" "--key ticket" "$(cat "$PLUGIN/references/router.md")"

echo "== docs: one definition of a ticket, and every other place points to it =="
check "README: the Tickets section" "## Tickets" "$(cat "$PLUGIN/README.md")"
check "README: a ticket is the deliverable" "A **ticket** is a unit of work: the deliverable" "$(cat "$PLUGIN/README.md")"
for f in skills/orchestrate/SKILL.md skills/standup/SKILL.md references/router.md scripts/lane.sh; do
    check "$f points to the definition" "README.md" "$(grep "#tickets" "$PLUGIN/$f")"
done
check "AGENTS.md points to the definition" "README.md#tickets" "$(cat "$PLUGIN/../../AGENTS.md")"
check_eq "the definition is written once" "1" "$(cat "$PLUGIN/README.md" "$PLUGIN"/skills/*/SKILL.md "$PLUGIN"/references/*.md "$PLUGIN/../../AGENTS.md" | grep -c "is a unit of work")"
check "standup skill: set --key ticket" "--key ticket" "$(cat "$PLUGIN/skills/standup/SKILL.md")"

[ -n "$TK_TMP" ] && [ -d "$TK_TMP" ] && rm -rf "${TK_TMP:?}"
unset -f tk tkl
