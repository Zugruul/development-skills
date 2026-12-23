#!/usr/bin/env bash
# section-ticksweep.sh -- sourced by run-tests.sh; do not run standalone.
# The sweep of a tick (src/tickskip.sh skip_newer) looks at claims/, gates/ and merge/ for the open
# lanes only, and never walks closed/cleared/: the files of closed lanes pile up, and the walk of them
# all was the longest step of a tick on a slow drive. A change of an open lane is seen at the next
# tick, for each kind of file. The skip entries (.tick-skip) of closed lanes are removed: section-ticksweeprun.sh, whole ticks.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SW_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SW_REPO="$SW_TMP/repo"
git init -q -b main "$SW_REPO" && git -C "$SW_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SW_DIR="$SW_REPO/.git/herdr-graph"
mkdir -p "$SW_DIR"; for l in op1 op2; do printf "lane: %s\nstate: open\n" "$l" >"$SW_DIR/$l.yaml"; done
# sw_old N: the files that N closed lanes leave behind
sw_old() {
    local i n
    mkdir -p "$SW_DIR/closed/cleared" "$SW_DIR/merge" "$SW_DIR/.tick-skip"
    for i in $(seq 1 "$1"); do
        n="old$i"
        mkdir -p "$SW_DIR/claims/$n" "$SW_DIR/gates/$n"
        printf '{}' >"$SW_DIR/claims/$n/impl.json"
        printf '{}' >"$SW_DIR/gates/$n/tests.json"
        printf '{}' >"$SW_DIR/merge/$n.json"
        printf 'lane: %s\nstate: closed\n' "$n" >"$SW_DIR/closed/cleared/$n.yaml"
        printf 'x\n' >"$SW_DIR/closed/cleared/$n.txt"
    done
}
sw_old 3
mkdir -p "$SW_DIR/claims/op1" "$SW_DIR/gates/op1"

echo "== ticksweep: skip_newer sees each kind of file of an open lane, and none of a closed one =="
# a find that logs its arguments
mkdir -p "$SW_TMP/shim"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s/find.log"\nexec "%s" "$@"\n' "$SW_TMP" "$(command -v find)" >"$SW_TMP/shim/find"
chmod +x "$SW_TMP/shim/find"
SW_ST="$SW_TMP/st" SW_CFG="$SW_TMP/cfg"
mkdir -p "$SW_ST" "$SW_CFG"
swnew() { PATH="$SW_TMP/shim:$PATH" bash -c '. "$1/scripts/src/tickskip.sh"; skip_newer "$2" "$3" "$4" "$5" "$6"' _ "$PLUGIN" "$SW_TMP/stamp" "$SW_DIR" "$SW_REPO/.git" "$SW_ST" "$SW_CFG"; }
# every file is old, the stamp is new; then one file changes
swseen() { # path (its folder is made): what skip_newer reports once the path is written after the stamp
    find "$SW_REPO/.git" "$SW_ST" "$SW_CFG" -exec touch -h -t 202001010000 {} +
    touch -t 202001020000 "$SW_TMP/stamp"
    [ -z "$1" ] || { mkdir -p "${1%/*}"; printf '{}' >"$1"; }
    swnew
}
check_eq "nothing changed: nothing is reported" "" "$(swseen "")"
for f in claims/op1/impl.json gates/op1/tests.json merge/op1.json claims/op2/impl.json claims/op1/view.json gates/op1/view.json late/op1.json; do
    check_eq "a write of $f is seen" "$SW_DIR/$f" "$(swseen "$SW_DIR/$f")"
done
for f in claims/old1/impl.json gates/old1/tests.json merge/old1.json closed/cleared/old1.txt; do
    check_eq "a write of $f, a closed lane's, is not" "" "$(swseen "$SW_DIR/$f")"
done
: >"$SW_TMP/find.log"
swnew >/dev/null
check "the open lanes' folders are walked" "$SW_DIR/claims/op1" "$(cat "$SW_TMP/find.log")"
check_eq "no closed lane's file is looked at" "0" "$(grep -c 'old[0-9]' "$SW_TMP/find.log")"
check_eq "and no walk starts at claims, gates or merge as a whole" "0" \
    "$(grep -cE "^$SW_DIR/(claims|gates|merge)( |$)" "$SW_TMP/find.log")"
# no open lane at all
mkdir -p "$SW_TMP/none/closed"
check_eq "a folder with no open lane: nothing, and no error" "" \
    "$(bash -c 'set -u; . "$1/scripts/src/tickskip.sh"; skip_newer "$2" "$3" "$3" "" ""' _ "$PLUGIN" "$SW_TMP/stamp" "$SW_TMP/none" 2>&1)"

rm -rf "${SW_TMP:?}"
unset -f sw_old swnew swseen
