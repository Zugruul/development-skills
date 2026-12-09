#!/usr/bin/env bash
# section-viewd.sh -- sourced by run-tests.sh; do not run standalone.
# The per-lane view files (engine.sh write_view, src/view.sh view_d_write): beside view.json each tick
# writes <lane dir>/view.d/<lane>.json (one lane's view.json entry), view.d/index.json (each lane's
# file, hash, section and size, in view.json order) and view.seq (a number raised after each write).
# A lane file is written only when its entry changed; the files of lanes that left the view are
# removed; index.json goes last. A tick with no change writes none of them. view.json and
# view-panel.json (the Ink panel's input) do not change. HERDR_GRAPH_VIEW_D=0 writes no view.d.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

VW_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SC="$PLUGIN/scripts"
VWR="$VW_TMP/repo"
git init -q -b main "$VWR" && git -C "$VWR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
VW_CLOCK="$(date +%s)"
vw() { local s="$1"; shift; (cd "$VWR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$VW_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$VW_TMP/config" XDG_STATE_HOME="$VW_TMP/state" HERDR_GRAPH_CLOCK="$VW_CLOCK" bash "$SC/$s.sh" "$@"); }
printf '{"agents":{},"workspaces":[{"workspace_id":"w1","worktree":{"repo_root":"%s"}}]}' "$VWR" >"$VW_TMP/state.json"
VWD="$(git -C "$VWR" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
VDD="$VWD/view.d"
# vw_inodes: "file inode" of each lane file in view.d (a rename gives a new inode, so a rewrite shows)
# shellcheck disable=SC2012  # the lane files are slugs: ls -i gives "inode file" on GNU and BSD alike
vw_inodes() { (cd "$VDD" 2>/dev/null && ls -i ./*.json 2>/dev/null | awk '$2 != "./index.json" {print $2, $1}' | sort); }
# vw_mismatch: each lane of view.json whose view.d file (by index.json) is missing or differs, and each
# index entry with no lane in view.json; no output when they agree
vw_mismatch() {
    jq -rn --slurpfile v "$VWD/view.json" --slurpfile i "$VDD/index.json" --arg d "$VDD" '
        ($i[0].lanes | map({key: (.lane_file // .lane), value: .file}) | from_entries) as $m
        | ($v[0] | map(.lane_file // .lane)) as $keys
        | ($v[0][] | (.lane_file // .lane) as $k | select($m[$k] == null) | "no index entry: \($k)"),
          ($i[0].lanes[] | (.lane_file // .lane) as $k | select(($keys | index([$k])) == null) | "index entry not in view.json: \($k)")' 2>&1
    jq -c '.[]' "$VWD/view.json" | while IFS= read -r e; do
        k="$(jq -r '.lane_file // .lane' <<<"$e")"
        f="$(jq -r --arg k "$k" '.lanes[] | select((.lane_file // .lane) == $k) | .file' "$VDD/index.json")"
        [ -n "$f" ] || continue
        [ "$(jq -cS . <<<"$e")" = "$(jq -cS . "$VDD/$f" 2>&1)" ] || echo "differs: $k ($f)"
    done
}

echo "== viewd: a tick writes one file per lane, index.json and view.seq =="
vw lane new --repo "$VWR" --lane live-one --pattern investigate --idea "open one" >/dev/null
vw lane new --repo "$VWR" --lane index --pattern investigate --idea "a lane named index" >/dev/null
for x in a b c; do
    vw lane new --repo "$VWR" --lane "old-$x" --pattern investigate --idea "closed $x" >/dev/null
    lane_close_fixture vw "$VWR" "old-$x" >/dev/null
done
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "index.json is a JSON object with view_version 1" "object 1" "$(jq -r '"\(type) \(.view_version)"' "$VDD/index.json" 2>&1)"
check_eq "one index entry per lane of view.json, in its order" "$(jq -c '[.[] | .lane]' "$VWD/view.json" 2>&1)" "$(jq -c '[.lanes[].lane]' "$VDD/index.json" 2>&1)"
check_eq "every lane in view.json equals its view.d file" "" "$(vw_mismatch)"
check_eq "each index entry names its file, hash, section and size" "true" \
    "$(jq -r 'all(.lanes[]; (.file | type) == "string" and (.hash | type) == "string" and (.section | type) == "string" and (.size | type) == "number")' "$VDD/index.json" 2>&1)"
check_eq "each size is the file's byte size" "" "$(jq -r '.lanes[] | "\(.file) \(.size)"' "$VDD/index.json" | while read -r f s; do [ "$(wc -c <"$VDD/$f" | tr -d ' ')" = "$s" ] || echo "$f"; done)"
check_eq "the lane named index does not replace index.json" "index object" \
    "$(jq -r '.lanes[] | select(.lane == "index") | .file' "$VDD/index.json" | xargs -I{} jq -r .lane "$VDD/{}" 2>&1) $(jq -r type "$VDD/index.json" 2>&1)"
check_eq "one lane file per lane, nothing else" "6" "$(find "$VDD" -mindepth 1 | wc -l | tr -d ' ')"
seq1="$(cat "$VWD/view.seq" 2>&1)"
check_eq "view.seq is a number" "yes" "$(case "$seq1" in ('' | *[!0-9]*) echo "no: $seq1" ;; (*) echo yes ;; esac)"
check_eq "index.json names the same seq" "$seq1" "$(jq -r .seq "$VDD/index.json" 2>&1)"
check_eq "index.json matches the contract (viewIndex)" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def viewIndex -f "$HERE/view-schema.jq" "$VDD/index.json" 2>&1)"
check_eq "the lane files, as one array, match the contract (view)" "" \
    "$(jq -r '.lanes[].file' "$VDD/index.json" | (cd "$VDD" && xargs cat) | jq -s . | jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$HERE/view-schema.jq" 2>&1)"

echo "== viewd: a second tick with no lane change writes no lane file =="
vw engine tick --repo "$VWR" >/dev/null 2>&1
ino1="$(vw_inodes)" idx1="$(ls -i "$VDD/index.json" 2>&1)"
touch "$VW_TMP/mark"
sleep 1
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "no lane file is written again (same inodes)" "$ino1" "$(vw_inodes)"
check_eq "no file in view.d is newer than before the tick" "" "$(find "$VDD" -mindepth 1 -type f -newer "$VW_TMP/mark" 2>&1)"
check_eq "index.json is not written again" "$idx1" "$(ls -i "$VDD/index.json" 2>&1)"
check_eq "view.seq is not raised" "$(jq -r .seq "$VDD/index.json")" "$(cat "$VWD/view.seq" 2>&1)"
check_eq "and view.json still equals the files" "" "$(vw_mismatch)"

echo "== viewd: a changed lane writes only its file =="
seq2="$(cat "$VWD/view.seq")"
vw engine pause --lane live-one --repo "$VWR" --text "hold it" >/dev/null 2>&1
vw engine tick --repo "$VWR" >/dev/null 2>&1
lf="$(jq -r '.lanes[] | select(.lane == "live-one") | .file' "$VDD/index.json")"
check_eq "only the changed lane's file is new" "$lf" \
    "$(comm -13 <(printf '%s\n' "$ino1") <(vw_inodes) | awk '{print $1}' | sed 's|^\./||')"
check_eq "the file has the change" "true" "$(jq -r '.paused != null and .paused != false' "$VDD/$lf" 2>&1)"
check_eq "view.seq is raised" "yes" "$([ "$(cat "$VWD/view.seq")" -gt "$seq2" ] && echo yes || echo no)"
check_eq "every lane in view.json equals its view.d file" "" "$(vw_mismatch)"

echo "== viewd: a lane that leaves the view loses its file =="
gone="$(jq -r '.lanes[] | select(.lane == "old-b") | .file' "$VDD/index.json")"
rm -f "$VWD/closed/old-b.yaml"
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "the lane is not in view.json" "" "$(jq -r '.[] | select(.lane == "old-b") | .lane' "$VWD/view.json")"
check_eq "its file is removed" "gone" "$([ -e "$VDD/$gone" ] && echo kept || echo gone)"
check_eq "index.json does not name it" "" "$(jq -r '.lanes[] | select(.lane == "old-b") | .lane' "$VDD/index.json")"
check_eq "every lane in view.json equals its view.d file" "" "$(vw_mismatch)"

echo "== viewd: a missing or changed lane file is written again =="
rm -f "$VDD/$lf"
printf '{"lane":"hand"}\n' >"$VDD/$(jq -r '.lanes[] | select(.lane == "old-a") | .file' "$VDD/index.json")"
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "both are written again" "" "$(vw_mismatch)"
rm -rf "${VDD:?}"
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "a removed view.d is written again in full" "" "$(vw_mismatch)"
check_eq "no temporary file is left in the lane folder" "" "$(find "$VWD" -maxdepth 2 \( -name '*.tmp*' -o -name 'index.json.*' -o -name 'view.seq.*' -o -name '.w.*' \) 2>&1)"

echo "== viewd: view.json and view-panel.json do not change (the Ink panel's input) =="
vw engine tick --repo "$VWR" >/dev/null 2>&1
v_on="$(cat "$VWD/view.json")" p_on="$(cat "$VWD/view-panel.json")"
rm -rf "${VDD:?}" "$VWD/view.seq"
HERDR_GRAPH_VIEW_D=0 vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "view.json is the same with and without view.d" "$v_on" "$(cat "$VWD/view.json")"
check_eq "view-panel.json is the same with and without view.d" "$p_on" "$(cat "$VWD/view-panel.json")"
check_eq "HERDR_GRAPH_VIEW_D=0 writes no view.d and no view.seq" "none" "$([ -e "$VDD" ] || [ -e "$VWD/view.seq" ] && echo written || echo none)"
check_eq "the panel's source and bundle hold no view.d read" "" "$(grep -rl 'view\.d' "$PLUGIN/panel/src" "$PLUGIN/panel/dist" 2>/dev/null)"

echo "== viewd: the view files are no watched file of the skip check =="
vw engine tick --repo "$VWR" >/dev/null 2>&1
vw engine tick --repo "$VWR" >/dev/null 2>&1
rm -f "$VDD/$(jq -r '.lanes[] | select(.lane == "old-a") | .file' "$VDD/index.json")"
vw engine tick --repo "$VWR" >/dev/null 2>&1
vw engine tick --repo "$VWR" >/dev/null 2>&1
check_eq "after a tick that wrote a lane file, the next tick skips the open lane" "true" \
    "$(tail -1 "$VWD/ticktime.jsonl" | jq -r '[.lanes[] | select(.lane == "index") | .skip] | . == [true]' 2>&1)"

rm -rf "${VW_TMP:?}"
