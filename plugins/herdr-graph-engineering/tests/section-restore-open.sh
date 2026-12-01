#!/usr/bin/env bash
# section-restore-open.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh restore: a closed lane back to the open lanes, and its refusals.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
OSC="$PLUGIN/scripts"
OR="$O_TMP/repo"
git init -q -b main "$OR" && git -C "$OR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
OD="$(git -C "$OR" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
OBIN="$O_TMP/bin" && mkdir -p "$OBIN"
# fake openers: each logs its arguments, so nothing real ever opens
for b in browser opener gui-ed; do
    printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" %s "$*" >>"%s/opened.log"\n' "$b" "$O_TMP" >"$OBIN/$b"
    chmod +x "$OBIN/$b"
done
# ro [VAR=value...] script args...: the user's VISUAL/EDITOR never leak in; the browser and
# the system opener are the fakes unless a test says otherwise
ro() {
    local vars=()
    while [[ "${1:-}" == *=* ]]; do vars+=("$1"); shift; done
    local s="$1"; shift
    (cd "$OR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u VISUAL -u EDITOR \
        PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$O_TMP/config" \
        GRAPH_BROWSER="$OBIN/browser" GRAPH_OPENER="$OBIN/opener" ${vars[@]+"${vars[@]}"} bash "$OSC/$s.sh" "$@")
}
ost() { printf '%s' "$1" >"$O_TMP/state.json"; : >"$O_TMP/calls.log"; : >"$O_TMP/opened.log"; }
ohas() { [ -f "$1" ] && echo 1 || echo 0; }
ost '{}'

echo "== restore: lane.sh restore =="
ro lane new --repo "$OR" --lane was-done --pattern investigate --idea a >/dev/null
lane_done "$OD/was-done.yaml"
lane_close_fixture ro "$OR" was-done >/dev/null
out="$(ro lane restore --repo "$OR" --lane was-done)"
check "restore moves a closed lane back to the open lanes" "RESTORED was-done done $OD/was-done.yaml" "$out"
check "it is no longer in closed/" "0" "$(ohas "$OD/closed/was-done.yaml")"
check "a done lane comes back done" "done" "$(yq -r 'with(select(.state != "done" and .state != "closed"); .state = "open") | .state' "$OD/was-done.yaml")"
check "the history records it" "lane restored (done)" "$(yq -r '.history[]' "$OD/was-done.yaml")"
ro lane new --repo "$OR" --lane was-open --pattern investigate --idea b >/dev/null
lane_closed_file "$OR" was-open  # old data: closed while open
ro lane restore --repo "$OR" --lane was-open >/dev/null
check "an old lane closed while open comes back open" "open" "$(yq -r 'with(select(.state != "done" and .state != "closed"); .state = "open") | .state' "$OD/was-open.yaml")"
out="$(ro lane restore --repo "$OR" --lane was-open 2>&1)"; rc=$?
check_rc "restore refuses a lane that is not closed" 6 "$rc"
check "and says so" "NOT CLOSED: was-open" "$out"
lane_close_fixture ro "$OR" was-open >/dev/null
ro lane new --repo "$OR" --lane was-open --pattern investigate --idea c >/dev/null
out="$(ro lane restore --repo "$OR" --lane was-open 2>&1)"; rc=$?
check_rc "restore refuses when an open lane of that name exists" 6 "$rc"
check "and says so" "LANE EXISTS: was-open" "$out"
check "the closed file stays" "1" "$(ohas "$OD/closed/was-open.yaml")"
check "the open lane is untouched" "c" "$(yq -r .idea "$OD/was-open.yaml")"
check_rc "restore refuses a name that is not a slug" 2 "$(ro lane restore --repo "$OR" --lane ../x >/dev/null 2>&1; echo $?)"
check_absent "restore touches no worktree or branch" "worktree" "$(cat "$O_TMP/calls.log")"


rm -rf "$O_TMP"
