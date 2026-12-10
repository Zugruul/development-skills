#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupshare.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh standup share --all: every entry of one change shared in one step (the panel's [share all]).
# It sets the same shared marker as the [ ] click on the newest entry (standup mark --id <newest>),
# leaves excluded entries as they are, and works on a CLOSED lane too (--closed).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SH_TMP="$(mktemp -d)"
SH_REPO="$SH_TMP/repo"
git init -q -b main "$SH_REPO" && git -C "$SH_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SH_DIR="$SH_REPO/.git/herdr-graph"
printf '{}' >"$SH_TMP/state.json"
sh_() { (cd "$SH_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SH_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$SH_REPO" 2>&1); }
shl() { yq -o=json '.' "$SH_DIR/$1.yaml" | jq -c "$2"; }

sh_ new --lane s --pattern solo --idea "Make the export faster. Then more." --gate true >/dev/null

echo "== share --all: no entry yet =="
out="$(sh_ standup share --lane s --all)"; rc=$?
check_eq "nothing to share: exit 0" "0" "$rc"
check "nothing to share: says so" "STANDUP s nothing to share" "$out"
check_eq "nothing to share: no marker" "null" "$(shl s '.standup.shared')"

sh_ standup add --lane s --type main --text "stream rows instead of buffering" >/dev/null
sh_ standup add --lane s --type scope --text "also covers the CSV path" --by orchestrator >/dev/null
sh_ standup add --lane s --type review --text "renamed the flag" --reviewer alice >/dev/null
sh_ standup exclude --lane s --id 2 >/dev/null

echo "== share --all: the marker at the newest entry, as the [ ] click on it =="
out="$(sh_ standup share --lane s --all)"; rc=$?
check_eq "share --all: exit 0" "0" "$rc"
check "share --all: says so" "STANDUP s shared 3" "$out"
check_eq "share --all: the marker is the newest entry" "3" "$(shl s '.standup.shared')"
check "share --all: one history line" "standup: every entry shared (up to entry 3)" "$(shl s '.history[-1]')"
check_eq "share --all: the excluded entry stays excluded, the others untouched" '[null,true,null]' "$(shl s '[.standup.entries[].excluded]')"
out="$(sh_ standup show --lane s --unshared)"
check "show --unshared: nothing new" "NO STANDUP" "$out"

echo "== share --all: a newer entry moves it again; a second call changes nothing =="
sh_ standup add --lane s --type main --text "a second approach" >/dev/null
sh_ standup share --lane s --all >/dev/null
check_eq "the newer entry is shared too" "4" "$(shl s '.standup.shared')"
n="$(shl s '.history | length')"
out="$(sh_ standup share --lane s --all)"
check "already shared: says so" "STANDUP s nothing to share" "$out"
check_eq "already shared: no new history line" "$n" "$(shl s '.history | length')"

echo "== share without --all: refused =="
out="$(sh_ standup share --lane s)"; rc=$?
check_eq "no --all: usage (2)" "2" "$rc"
check "no --all: says how" "standup share --lane L --all" "$out"

echo "== docs: usage, README and the standup skill name it =="
check "lane.sh usage names standup share" "lane.sh standup share --lane L --all" "$(cat "$PLUGIN/scripts/lane.sh")"
check "README: share all" "standup share --lane <lane> --all" "$(cat "$PLUGIN/README.md")"
check "standup skill: share all" "standup share --lane <lane> --all" "$(cat "$PLUGIN/skills/standup/SKILL.md")"

[ -n "$SH_TMP" ] && [ -d "$SH_TMP" ] && rm -rf "${SH_TMP:?}"
unset -f sh_ shl
