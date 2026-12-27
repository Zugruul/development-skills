#!/usr/bin/env bash
# section-noqueue.sh -- sourced by run-tests.sh; do not run standalone.
# One way of work with AFK on and off: the orchestrator decides each question and records it. Only the 5
# reasons of references/needs-person.md need a person: with AFK off one item, with AFK on one digest line.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
N_REPO="$N_TMP/repo"
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
N_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$N_TMP/state" XDG_CONFIG_HOME="$N_TMP/config"
n() { local s="$1"; shift; (cd "$N_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
nneeds() { n session show --json | jq '(.needs // []) | length'; }
ndig() { n decide list --json | jq '[.[] | select(.class == "needs-person")] | length'; }
nopen() { yq -o=json '.' "$N_REPO/.git/herdr-graph/$1.yaml" | jq '[(.questions // [])[] | select(.answer == null)] | length'; }
ndec() { n decide add --repo "$N_REPO" --lane work --what w --why y --undo "git revert HEAD" "$@"; }
printf '{}' >"$N_TMP/gh.json"; printf '{}' >"$N_TMP/state.json"
n session set --key pane --value w1:p1 >/dev/null
echo "a report" >"$N_TMP/opinion.md"

echo "== noqueue: the one list =="
# shellcheck source=../scripts/src/person.sh
NP_OUT="$(bash -c '. "$1"; for r in access money secret final limit; do person_ok "$r" && echo "ok $r"; done; person_ok nice || echo "no nice"; person_ok "" || echo "no empty"; person_refusal' _ "$PLUGIN/scripts/src/person.sh" 2>&1)"
for x in access money secret final limit; do
    check "$x is a reason" "ok $x" "$NP_OUT"
    check "references/needs-person.md has $x" "| \`$x\` |" "$(cat "$PLUGIN/references/needs-person.md" 2>/dev/null)"
done
check "another word is none" "no nice" "$NP_OUT"
check "no word is none" "no empty" "$NP_OUT"
check "the refusal says to decide" "DECIDE IT: this is no item for the user." "$NP_OUT"
check "and names the reasons" "access, money, secret, final or limit" "$NP_OUT"
# NEXT

rm -rf "${N_TMP:?}"
export XDG_STATE_HOME="$N_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f n nneeds ndig nopen ndec
