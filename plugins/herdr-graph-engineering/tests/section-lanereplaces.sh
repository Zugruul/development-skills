#!/usr/bin/env bash
# section-lanereplaces.sh -- sourced by run-tests.sh; do not run standalone.
# A lane that replaces another one: lane.sh new --replaces and set --key replaces record the link and
# refuse a missing lane, the lane itself and a cycle; view.json links both open lanes, and
# status.sh --text says it under the replaced lane, with every lane counted once. The panel's row:
# panel/test/lane-replaces.test.tsx.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

R_TMP="$(mktemp -d)"
R_REPO="$R_TMP/repo"
R_DIR="$R_REPO/.git/herdr-graph"
git init -q -b main "$R_REPO" && git -C "$R_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$R_TMP/state.json"
data_rules_none "$R_TMP/config"
rp() { local s="$1"; shift; (cd "$R_REPO" && XDG_CONFIG_HOME="$R_TMP/config" XDG_STATE_HOME="$R_TMP/xdg" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$s.sh" "$@"); }
rnew() { HERDR_GRAPH_IN_TICK=1 rp lane new --repo "$R_REPO" --pattern investigate --idea "work" --why "a test" "$@" 2>&1; }
rset() { HERDR_GRAPH_IN_TICK=1 rp lane set --repo "$R_REPO" --lane "$1" --key replaces --value "$2" 2>&1; }
rl() { yq -r "$2" "$R_DIR/$1.yaml"; }
rtick() { rp engine tick --repo "$R_REPO" --no-gh >/dev/null 2>&1; }
rv() { jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2" "$R_DIR/view.json"; }
# rsec LANE SECTION: the lane's section in the written view; rtext: the text output of that view
rsec() { jq -c --arg l "$1" --arg s "$2" 'map(if .lane == $l then .section = $s else . end)' "$R_DIR/view.json" >"$R_TMP/v.json" && cp "$R_TMP/v.json" "$R_DIR/view.json"; }
rtext() { rp status --text --cached --repo "$R_REPO" 2>/dev/null; }
# rblock LANE: the lane's own lines in the text output
rblock() { rtext | awk -v l="$1" '/^  [^ ]/ { on = ($1 == l) } /^[^ ]/ { on = 0 } on'; }

echo "== lane replaces: recorded and refused =="
rnew --lane conv >/dev/null
out="$(rnew --lane conv-new --replaces conv)"; rc=$?
check_rc "a new lane takes the link" 0 "$rc"
check_eq "it is in the lane file" "conv" "$(rl conv-new .replaces)"
check "and is said" "REPLACES conv-new conv" "$out"
check_eq "a lane without the link has no field" "false" "$(rl conv 'has("replaces")')"
out="$(rnew --lane x1 --replaces nolane)"; rc=$?
check_rc "new: a missing lane is refused" 6 "$rc"
check "with its name" "NO LANE: nolane" "$out"
check_eq "and no lane is made" "none" "$(if [ -e "$R_DIR/x1.yaml" ]; then echo made; else echo none; fi)"
out="$(rnew --lane x1 --replaces x1)"; rc=$?
check_rc "new: itself is refused" 6 "$rc"
check "and says so" "cannot replace itself" "$out"
rnew --lane third >/dev/null
rset third conv-new >/dev/null
check_eq "set records it later" "conv-new" "$(rl third .replaces)"
out="$(rset third nolane)"; rc=$?
check_rc "set: a missing lane is refused" 6 "$rc"
out="$(rset third third)"; rc=$?
check_rc "set: itself is refused" 6 "$rc"
out="$(rset conv third)"; rc=$?
check_rc "set: a cycle is refused" 6 "$rc"
check "and says so" "CYCLE" "$out"
check_eq "a refusal changes nothing" "conv-new false" "$(rl third .replaces) $(rl conv 'has("replaces")')"
out="$(rset third ../third)"; rc=$?
check_rc "a path is no lane name" 2 "$rc"
rset third "" >/dev/null
check_eq "an empty value clears it" "false" "$(rl third 'has("replaces")')"
rset third conv-new >/dev/null
HERDR_GRAPH_IN_TICK=1 rp lane rename --repo "$R_REPO" --lane conv-new --to conv-redo >/dev/null 2>&1
check_eq "a renamed lane keeps the link to it" "conv-redo" "$(rl third .replaces)"
rset third "" >/dev/null

echo "== lane replaces: the view and the text output =="
rtick
check_eq "view: the new lane names the old one" "conv" "$(rv conv-redo '.replaces // "none"')"
check_eq "view: the old lane names the new one" "conv-redo" "$(rv conv '(.replaced_by // []) | join(",")')"
check_eq "view: other lanes have neither field" "false" "$(rv third 'has("replaces") or has("replaced_by")')"
check_eq "view: the entries match the contract" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$PLUGIN/tests/view-schema.jq" "$R_DIR/view.json" 2>&1)"
check "text: under a working lane" "    ↳ replaced by conv-redo · working" "$(rblock conv)"
check "text: each lane is counted once" "WORKING (3)" "$(rtext)"
rsec conv landable; rsec conv-redo needs
jq -c 'map(if .lane == "conv-redo" then .base_section = "landable" | .prs = [{number: 3870, url: "https://github.com/example/app/pull/3870", state: "OPEN"}] else . end)' "$R_DIR/view.json" >"$R_TMP/v.json" && cp "$R_TMP/v.json" "$R_DIR/view.json"
check "text: under a landable lane, with state, mark and pull request" "    ↳ replaced by conv-redo · landable · NEEDS YOU · #3870" "$(rblock conv)"
out="$(rtext)"
check "text: the new lane stays under NEEDS YOU" "NEEDS YOU (1)
  conv-redo" "$out"
check "text: LANDABLE counts the old lane alone" "LANDABLE (1)
  conv  " "$out"
rsec conv needs
check "text: under a lane that needs the user" "↳ replaced by conv-redo" "$(rblock conv)"
check "text: both counted once there" "NEEDS YOU (2)" "$(rtext)"

echo "== lane replaces: the replaced lane is closed =="
mkdir -p "$R_DIR/closed"
yq '.state = "closed" | .status = "closed" | .closed_at = "2026-12-01T00:00:00Z"' "$R_DIR/conv.yaml" >"$R_DIR/closed/conv.yaml" && rm -f "$R_DIR/conv.yaml"
rtick
check_eq "view: the new lane is a normal lane" "false" "$(rv conv-redo 'has("replaces")')"
check_absent "text: no line about it" "replaced by" "$(rtext)"
check_eq "the lane file keeps the link" "conv" "$(rl conv-redo .replaces)"
stop_loops
rm -rf "${R_TMP:?}"
