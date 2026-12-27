#!/usr/bin/env bash
# section-noqueueitem.sh -- sourced by run-tests.sh; do not run standalone.
# An item for the user (session.sh add --list needs, lane.sh ask) needs one of the 5 reasons; under AFK it is
# one digest line (src/person.sh person_gate).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
N_REPO="$N_TMP/repo"
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
N_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$N_TMP/state" XDG_CONFIG_HOME="$N_TMP/config"
n() { local s="$1"; shift; (cd "$N_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
nneeds() { n session show --json | jq '(.needs // []) | length'; }
ndig() { n decide list --json | jq '[.[] | select(.class == "needs-person")] | length'; }
nopen() { yq -o=json '.' "$N_REPO/.git/herdr-graph/$1.yaml" | jq '[(.questions // [])[] | select(.answer == null)] | length'; }
printf '{}' >"$N_TMP/gh.json"; printf '{}' >"$N_TMP/state.json"
n session set --key pane --value w1:p1 >/dev/null

n lane new --repo "$N_REPO" --lane work --pattern investigate --idea x --workspace w2 --input epic=none >/dev/null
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

rm -rf "${N_TMP:?}"
export XDG_STATE_HOME="$N_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f n nneeds ndig nopen
