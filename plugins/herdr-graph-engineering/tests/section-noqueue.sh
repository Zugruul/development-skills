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
n lane new --repo "$N_REPO" --lane work --pattern investigate --idea x --workspace w2 --input epic=none >/dev/null
for afk in off on; do
    n session afk "$afk" >/dev/null
    echo "== noqueue: a decision is recorded, AFK $afk =="
    for c in answer choice retry lane-type mark-ready something-else; do
        check "AFK $afk: $c is recorded" "DECIDED" "$(ndec --class "$c" --reversible yes)"
    done
    check "AFK $afk: with no source it says the recommended option" "recommended option" "$(n decide list --json | jq -r '.[-1].source')"
    check "AFK $afk: an old --tier does nothing, with a note" "NOTE: --tier" "$(ndec --tier 2 --class choice --reversible yes)"
    echo "== noqueue: the 5 reasons are never decided, AFK $afk =="
    for x in access money secret final limit; do
        out="$(ndec --class "$x" --reversible yes)"; rc=$?
        check_rc "AFK $afk: $x is refused" 6 "$rc"
        check "AFK $afk: $x says why" "NEEDS A PERSON ($x)" "$out"
    done
    for x in delete:final force-push:final post-comment:final send-message:final spend:money secrets:secret permission:access drop-check:limit done-criterion:limit; do
        out="$(ndec --class "${x%%:*}" --reversible yes)"; rc=$?
        check_rc "AFK $afk: ${x%%:*} is refused" 6 "$rc"
        check "AFK $afk: ${x%%:*} is ${x#*:}" "NEEDS A PERSON (${x#*:})" "$out"
    done
    for c in merge lane-close agent-dispose data-request; do
        out="$(ndec --class "$c" --reversible yes)"; rc=$?
        check_rc "AFK $afk: $c belongs to its script" 6 "$rc"
    done
    out="$(ndec --class choice --reversible no)"; rc=$?
    check_rc "AFK $afk: hard to undo needs a second opinion" 6 "$rc"
    check "AFK $afk: one that agrees is enough" "DECIDED" "$(ndec --class choice --reversible no --second-opinion "$N_TMP/opinion.md" --opinion agrees)"
    out="$(ndec --class choice --reversible no --second-opinion "$N_TMP/opinion.md")"; rc=$?
    check_rc "AFK $afk: the file alone does not say what it says" 6 "$rc"
    out="$(ndec --class choice --reversible no --second-opinion "$N_TMP/opinion.md" --opinion disagrees)"; rc=$?
    check_rc "AFK $afk: a disagreement needs the safer option" 6 "$rc"
    check "AFK $afk: with it the lane goes on" "DECIDED" "$(ndec --class choice --reversible no --second-opinion "$N_TMP/opinion.md" --opinion disagrees --safer "keep the old table")"
    check "AFK $afk: the safer option is the record" "keep the old table" "$(n decide list --json | jq -r '.[-1].what')"
    out="$(n decide add --repo "$N_REPO" --lane work --class choice --what w --why y --reversible yes --undo none)"; rc=$?
    check_rc "AFK $afk: what can be undone names its undo" 6 "$rc"
done

echo "== noqueue: a limit of the user holds in both modes =="
n session add --list standing --text "only I approve the plans of this lane" --limit plan-approval,deploy --lane work >/dev/null
for afk in off on; do
    n session afk "$afk" >/dev/null
    out="$(ndec --class deploy --reversible yes)"; rc=$?
    check_rc "AFK $afk: a class in a limit is refused" 6 "$rc"
    check "AFK $afk: with the user's words" "only I approve the plans of this lane" "$out"
    check "AFK $afk: another lane is free" "DECIDED" "$(n decide add --repo "$N_REPO" --lane other --class deploy --what w --why y --reversible yes --undo "git revert HEAD")"
done

echo "== noqueue: the digest line =="
n decide seen >/dev/null
out="$(ndec --class needs-person --person nice)"; rc=$?
check_rc "a digest line needs a reason of the list" 6 "$rc"
out="$(n decide add --repo "$N_REPO" --lane work --class needs-person --person access --what "Sign in to the shop" --why "the login is yours")"
check "a digest line" "DIGEST" "$out"
check "the same line again is not a second one" "$out" "$(n decide add --repo "$N_REPO" --lane work --class needs-person --person access --what "Sign in to the shop" --why "the login is yours")"
ndec --class choice --reversible yes --what "used the blue one" >/dev/null
ndec --class choice --reversible no --what "moved the table" --second-opinion "$N_TMP/opinion.md" --opinion agrees >/dev/null
out="$(n decide digest)"
check "the digest: what was decided" "Decided" "$out"
check "the digest: what needs the user" "Needs you" "$out"
check "with its reason" "(access) work: Sign in to the shop" "$out"
check "hard to undo comes first" "moved the table" "$(grep -A1 '^Decided' <<<"$out")"
n session afk off >/dev/null
echo "== noqueue: an item needs a reason =="
for afk in off on; do
    n session afk "$afk" >/dev/null
    for x in "" nice; do
        out="$(n session add --list needs --title t --text "Pick the colour" ${x:+--person "$x"})"; rc=$?
        check_rc "AFK $afk: a need with reason '$x' is refused" 6 "$rc"
        check "AFK $afk: and says to decide it" "DECIDE IT" "$out"
        out="$(n lane ask --repo "$N_REPO" --lane work --kind agent --text "Pick the colour" ${x:+--person "$x"})"; rc=$?
        check_rc "AFK $afk: a question with reason '$x' is refused" 6 "$rc"
        check "AFK $afk: and says to decide it too" "DECIDE IT" "$out"
    done
done
n session afk off >/dev/null
n0="$(nneeds)"
for x in access money secret final limit; do
    check "AFK off: $x is an item" "ADDED needs" "$(n session add --list needs --person "$x" --title "do $x" --text "do $x now")"
    check "AFK off: $x is a question" "QUESTION" "$(n lane ask --repo "$N_REPO" --lane work --kind agent --person "$x" --text "ask $x")"
done
check_eq "5 items" "$((n0 + 5))" "$(nneeds)"
check_eq "5 questions, each with its reason" "access money secret final limit" "$(yq -o=json '.' "$N_REPO/.git/herdr-graph/work.yaml" | jq -r '[.questions[] | select(.answer == null) | .person] | join(" ")')"
n session afk on >/dev/null
d0="$(ndig)" q0="$(nopen work)"
for x in access money secret final limit; do
    check "AFK on: $x is a digest line" "DIGEST" "$(n session add --list needs --person "$x" --title "away $x" --text "do $x now")"
    check "AFK on: a question for $x is a digest line" "DIGEST" "$(n lane ask --repo "$N_REPO" --lane work --kind agent --person "$x" --text "away ask $x")"
done
check_eq "AFK on: one line for each" "$((d0 + 10))" "$(ndig)"
check_eq "AFK on: no item" "$((n0 + 5))" "$(nneeds)"
check_eq "AFK on: no question" "$q0" "$(nopen work)"
n session afk off >/dev/null
# NEXT

rm -rf "${N_TMP:?}"
export XDG_STATE_HOME="$N_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f n nneeds ndig nopen ndec
