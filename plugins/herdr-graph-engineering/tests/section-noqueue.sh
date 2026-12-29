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

echo "== noqueue: a human node held for a person: no class name gets past it =="
printf '%s\n' 'when: "x"' 'nodes:' '  first: {agent: implementer, access: write, brief: "{idea}"}' '  look: {human: "Which list do we take?", needs: [first]}' 'done: [draft-pr]' >"$N_TMP/look.yaml"
n lane new --repo "$N_REPO" --lane po --pattern review --idea x --input pr=https://github.com/o/r/pull/7 >/dev/null
for l in own ma free; do n lane new --repo "$N_REPO" --lane "$l" --pattern-file "$N_TMP/look.yaml" --idea x --gate false >/dev/null; done
n session add --list standing --text "only I pick the list" --limit human-node --lane own >/dev/null
n session add --list standing --text "I say what is posted" --limit all --lane pl >/dev/null
n lane new --repo "$N_REPO" --lane pl --pattern review --idea x --input pr=https://github.com/o/r/pull/8 >/dev/null
n lane mark --repo "$N_REPO" --lane ma --tags phi --from test >/dev/null
nhold() { n decide add --repo "$N_REPO" --lane "$1" --node "$2" --class "$3" --what "post it" --why y --reversible yes --undo "git revert HEAD"; }
for afk in off on; do
    n session afk "$afk" >/dev/null
    for c in human-node choice answer something-else; do
        for x in po:approve:final own:look:limit ma:look:secret; do
            IFS=: read -r l node why <<<"$x"
            out="$(nhold "$l" "$node" "$c")"; rc=$?
            check_rc "AFK $afk: $c at $l/$node is refused" 6 "$rc"
            check "AFK $afk: $c at $l/$node is $why" "NEEDS A PERSON ($why)" "$out"
        done
        check "AFK $afk: $c at a free human node is recorded" "DECIDED" "$(nhold free look "$c")"
    done
    check "AFK $afk: not to post stays a decision" "DECIDED" "$(nhold po approve no-post)"
    check "AFK $afk: but not against a limit of the user" "NEEDS A PERSON (limit)" "$(nhold pl approve no-post)"
done
unset -f nhold

echo "== noqueue: a split needs the words of the user =="
for afk in off on; do
    n session afk "$afk" >/dev/null
    for src in "" "recommended option" "the user:"; do
        out="$(ndec --class split --what "three lanes: parser, colour, docs" --reversible yes ${src:+--source "$src"})"; rc=$?
        check_rc "AFK $afk: a split with the source '$src' is refused" 6 "$rc"
        check "AFK $afk: it is a limit ('$src')" "NEEDS A PERSON (limit)" "$out"
    done
    check "AFK $afk: one lane, not split, is recorded" "DECIDED" "$(ndec --class split --what "one lane, not split" --reversible yes)"
    check "AFK $afk: with the user's words a split is recorded" "DECIDED" "$(ndec --class split --what "three lanes: parser, colour, docs" --reversible yes --source "the user: yes, make three lanes")"
done

echo "== noqueue: the digest line of the engine =="
n decide seen >/dev/null
out="$(ndec --by engine --class needs-person --person nice)"; rc=$?
check_rc "a digest line needs a reason of the list" 6 "$rc"
out="$(n decide add --repo "$N_REPO" --lane work --class needs-person --person access --what "Sign in to the shop" --why "the login is yours")"; rc=$?
check_rc "only the engine writes one: what the user must do is an item" 6 "$rc"
check "it names the commands" "lane.sh ask --lane L --person access" "$out"
out="$(n decide add --by engine --repo "$N_REPO" --lane work --class needs-person --person access --what "Sign in to the shop" --why "the login is yours")"
check "a digest line" "DIGEST" "$out"
check "the same line again is not a second one" "$out" "$(n decide add --by engine --repo "$N_REPO" --lane work --class needs-person --person access --what "Sign in to the shop" --why "the login is yours")"
ndec --class choice --reversible yes --what "used the blue one" >/dev/null
ndec --class choice --reversible no --what "moved the table" --second-opinion "$N_TMP/opinion.md" --opinion agrees >/dev/null
out="$(n decide digest)"
check "the digest: what was decided" "Decided" "$out"
check "the digest: what needs the user" "Needs you" "$out"
check "with its reason" "(access) work: Sign in to the shop" "$out"
check "hard to undo comes first" "moved the table" "$(grep -A1 '^Decided' <<<"$out")"
n session afk off >/dev/null

rm -rf "${N_TMP:?}"
export XDG_STATE_HOME="$N_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f n ndec
