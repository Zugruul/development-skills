#!/usr/bin/env bash
# section-probesave.sh -- sourced by run-tests.sh; do not run standalone.
# A probe that saves its whole read (save: true, --save): the masked read goes to a file under the
# monitor lane's own reads folder, <git common dir>/herdr-graph/reads/<lane>/<probe>.txt, one older
# copy kept (<probe>.1.txt), each file and the folder capped; the probe line stays short (path,
# bytes, sha256); the read-only guard still runs first, and nothing is ever written outside.
# shellcheck disable=SC2016  # single quotes: literal commands for the guard
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

S_TMP="$(mktemp -d)"
S_REPO="$S_TMP/repo"
git init -q -b main "$S_REPO" && git -C "$S_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
S_DIR="$S_REPO/.git/herdr-graph"
S_READS="$S_DIR/reads/smon"
printf '{"agents": {}}' >"$S_TMP/state.json"
ss() { (cd "$S_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID XDG_CONFIG_HOME="$S_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$S_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_PROBE_MIN=0 bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
sp() { ss monitor probe --repo "$S_REPO" --monitor smon --every 0 "$@" 2>&1; }
s_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
ss session set --key pane --value w1:p1 >/dev/null 2>&1
ss lane new --repo "$S_REPO" --lane smon --pattern monitor --idea "watch the panel" --owner graph --input targets="cmd: uptime" --input probes="$S_TMP/probes.yaml" >/dev/null 2>&1

echo "== probe save: the whole masked read goes to a file; the line stays short =="
cat >"$S_REPO/leak.log" <<'EOF'
Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123
token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789
password=hunter2xyz
url https://deploy:s3cr3tpass@registry.example.org/v2
env value envsecretvalue42
first plain line
EOF
for i in $(seq 1 60); do printf 'plain row %s\n' "$i" >>"$S_REPO/leak.log"; done
S_OUT="$(MY_API_TOKEN=envsecretvalue42 sp --name leak --read "file: leak.log" --save)"
check "the probe is ok" "ok" "$(jq -r .state <<<"$S_OUT")"
check "the path is in the monitor lane's reads folder" "$S_READS/leak.txt" "$(jq -r .saved.path <<<"$S_OUT")"
check_rc "the file is there" 0 "$([ -f "$S_READS/leak.txt" ] && echo 0 || echo 1)"
S_F="$(cat "$S_READS/leak.txt" 2>/dev/null)"
for s in abcdefghijklmnopqrstuvwxyz0123 ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 hunter2xyz s3cr3tpass envsecretvalue42; do
    check_absent "the file is masked: $s" "$s" "$S_F"
done
check "the mask shows in the file" "***" "$S_F"
check "the file holds the whole read: its first plain line" "first plain line" "$S_F"
check "and its last row" "plain row 60" "$S_F"
check_rc "the bytes field is the file's size" "$(wc -c <"$S_READS/leak.txt" | tr -d ' ')" "$(jq -r .saved.bytes <<<"$S_OUT")"
check "the sha256 field is the file's hash" "$(s_sha "$S_READS/leak.txt")" "$(jq -r .saved.sha256 <<<"$S_OUT")"
check_absent "the line holds no row of the read" "plain row" "$S_OUT"
check "the evidence names the file" "saved $S_READS/leak.txt" "$(jq -r .evidence <<<"$S_OUT")"
check_rc "the line is short (under 1000 bytes)" 0 "$([ "${#S_OUT}" -lt 1000 ] && echo 0 || echo 1)"
check "the status file holds the saved fields" "$S_READS/leak.txt" "$(jq -r .probes.leak.saved.path "$S_DIR/smon-status.json")"
check "a parse still sees the whole read" "true" "$(sp --name leak-p --read "file: leak.log" --parse "text:plain row 1" --save | jq -r .value)"
check "with no parse the value is the hash" "$(s_sha "$S_READS/leak.txt")" "$(jq -r .value <<<"$S_OUT")"

echo "== probe save: one older copy, then the newest =="
printf 'second version\n' >"$S_REPO/leak.log"
sp --name leak --read "file: leak.log" --save >/dev/null
check "the new read is the file" "second version" "$(cat "$S_READS/leak.txt")"
check "the older read moved to .1" "first plain line" "$(cat "$S_READS/leak.1.txt" 2>/dev/null)"
printf 'third version\n' >"$S_REPO/leak.log"
sp --name leak --read "file: leak.log" --save >/dev/null
check "one older copy only: .1 is the second" "second version" "$(cat "$S_READS/leak.1.txt" 2>/dev/null)"
check_rc "no .2 copy" 1 "$([ -e "$S_READS/leak.2.txt" ] && echo 0 || echo 1)"

echo "== probe save: the caps hold =="
for i in $(seq 1 400); do printf 'line %s of a long read\n' "$i"; done >"$S_REPO/long.log"
S_OUT="$(HERDR_GRAPH_PROBE_SAVE_FILE_MAX=1000 sp --name long --read "file: long.log" --save)"
check_rc "a file never passes its cap" 0 "$([ "$(wc -c <"$S_READS/long.txt" | tr -d ' ')" -le 1000 ] && echo 0 || echo 1)"
check "the line says it was cut" "true" "$(jq -r .saved.cut <<<"$S_OUT")"
check "the line gives the read's whole size" "$(wc -c <"$S_REPO/long.log" | tr -d ' ')" "$(jq -r .saved.read_bytes <<<"$S_OUT")"
check "the cut keeps the top of the read" "line 1 of a long read" "$(cat "$S_READS/long.txt")"
for n in a b c d e f; do
    HERDR_GRAPH_PROBE_SAVE_FILE_MAX=1000 HERDR_GRAPH_PROBE_SAVE_DIR_MAX=3000 sp --name "cap-$n" --read "file: long.log" --save >/dev/null
    sleep 1
done
S_SUM="$(find "$S_READS" -type f -exec cat {} + | wc -c | tr -d ' ')"
check_rc "the folder never passes its cap ($S_SUM bytes)" 0 "$([ "$S_SUM" -le 3000 ] && echo 0 || echo 1)"
check_rc "the newest read stays" 0 "$([ -f "$S_READS/cap-f.txt" ] && echo 0 || echo 1)"
check_rc "the oldest read went first" 1 "$([ -e "$S_READS/cap-a.txt" ] && echo 0 || echo 1)"
check_rc "no temporary file stays" 0 "$(find "$S_READS" -name '*.tmp*' | wc -l | tr -d ' ')"
# a temporary file a killed run left behind (hidden, old) counts for the cap and goes first
head -c 2500 "$S_REPO/long.log" >"$S_READS/.stale.tmp.ABCDEF"
touch -t 202001010000 "$S_READS/.stale.tmp.ABCDEF"
HERDR_GRAPH_PROBE_SAVE_FILE_MAX=1000 HERDR_GRAPH_PROBE_SAVE_DIR_MAX=3000 sp --name cap-g --read "file: long.log" --save >/dev/null
S_SUM="$(find "$S_READS" -type f -exec cat {} + | wc -c | tr -d ' ')"
check_rc "a stale hidden temporary file: the cap still holds ($S_SUM bytes)" 0 "$([ "$S_SUM" -le 3000 ] && echo 0 || echo 1)"
check_rc "the stale temporary file went first" 1 "$([ -e "$S_READS/.stale.tmp.ABCDEF" ] && echo 0 || echo 1)"
check_rc "the other probe's newest file stays" 0 "$([ -f "$S_READS/cap-f.txt" ] && echo 0 || echo 1)"
check "the temporary name ends in its random part" 'mktemp "$ld/.$nm.tmp.XXXXXX"' "$(cat "$PLUGIN/scripts/monitor.sh")"

echo "== probe save: two names that slug alike get two files =="
printf 'read of a.b\n' >"$S_REPO/ab1.log"
printf 'read of a b\n' >"$S_REPO/ab2.log"
S_P1="$(sp --name "a.b" --read "file: ab1.log" --save | jq -r .saved.path)"
S_P2="$(sp --name "a b" --read "file: ab2.log" --save | jq -r .saved.path)"
check_rc "two different paths" 1 "$([ "$S_P1" = "$S_P2" ] && echo 0 || echo 1)"
check "the first holds its own read" "read of a.b" "$(cat "$S_P1" 2>/dev/null)"
check "the second holds its own read" "read of a b" "$(cat "$S_P2" 2>/dev/null)"
check_rc "no older copy mixes them" 0 "$(find "$S_READS" -name 'a-b*.1.txt' | wc -l | tr -d ' ')"
check "a name that is its own slug keeps its plain file" "$S_READS/cap-g.txt" "$(jq -r .probes['"cap-g"'].saved.path "$S_DIR/smon-status.json")"

echo "== probe save: a lane: read keeps its state as the value =="
S_OUT="$(sp --name lane-read --read "lane: smon" --save)"
check "the value is the lane state, not the hash" "$(yq -r .state "$S_DIR/smon.yaml")" "$(jq -r .value <<<"$S_OUT")"
check "saved.sha256 is the file's hash" "$(s_sha "$(jq -r .saved.path <<<"$S_OUT")")" "$(jq -r .saved.sha256 <<<"$S_OUT")"
S_OUT="$(sp --name graph-read --read "graph: health" --save)"
check "a graph: read keeps its JSON object as the value" '"version"' "$(jq -r .value <<<"$S_OUT")"
check "and saves it" '"version"' "$(cat "$(jq -r .saved.path <<<"$S_OUT")" 2>/dev/null)"
check "the docs name graph: among the reads that keep their value" 'An `http:`, `lane:`, `pr:` or `graph:` read keeps its own value' "$(cat "$PLUGIN"/references/monitor/*.md)"
check "the usage header too" 'http:, lane:, pr: and graph:' "$(cat "$PLUGIN/scripts/monitor.sh")"

echo "== probe save: the guard still refuses, and nothing is written outside =="
rm -rf "${S_READS:?}"
S_OUT="$(sp --name wr --read "cmd: cat leak.log > $S_TMP/out.txt" --save)"
check "a write through the read is refused" "refused" "$(jq -r .state <<<"$S_OUT")"
check_rc "the refused read wrote no file outside" 1 "$([ -e "$S_TMP/out.txt" ] && echo 0 || echo 1)"
check_rc "and saved nothing" 1 "$([ -e "$S_READS/wr.txt" ] && echo 0 || echo 1)"
check_absent "a refused line has no saved field" '"saved"' "$S_OUT"
S_OUT="$(sp --name "../../../../escape" --read "file: leak.log" --save)"
check_rc "a name with ../ never leaves the folder" 0 "$(find "$S_TMP" -name 'escape*' ! -path "$S_READS/*" | wc -l | tr -d ' ')"
check "it is saved inside, under a slug" "$S_READS/" "$(jq -r .saved.path <<<"$S_OUT")"
printf 'outside stays\n' >"$S_TMP/victim.txt"
mkdir -p "$S_READS" && ln -sf "$S_TMP/victim.txt" "$S_READS/link.txt"
sp --name link --read "file: leak.log" --save >/dev/null
check "a link at the file's place is never written through" "outside stays" "$(cat "$S_TMP/victim.txt")"
check_rc "the link is replaced by a file" 1 "$([ -L "$S_READS/link.txt" ] && echo 0 || echo 1)"
check_rc "and never kept as the older copy" 1 "$([ -L "$S_READS/link.1.txt" ] && echo 0 || echo 1)"
rm -rf "${S_READS:?}"
mkdir -p "$S_TMP/elsewhere" "$S_DIR/reads"
ln -s "$S_TMP/elsewhere" "$S_READS"
S_OUT="$(sp --name lf --read "file: leak.log" --save)"
check "a reads folder that is a link is an error" "error" "$(jq -r .state <<<"$S_OUT")"
check "the error says why" "is a link" "$(jq -r .evidence <<<"$S_OUT")"
check_rc "nothing written through it" 0 "$(find "$S_TMP/elsewhere" -type f | wc -l | tr -d ' ')"
rm -f "$S_READS"
check_rc "--save needs a monitor lane" 2 "$(ss monitor probe --repo "$S_REPO" --read "file: leak.log" --save >/dev/null 2>&1; echo $?)"

echo "== probe save: the probes file key =="
cat >"$S_TMP/probes.yaml" <<'EOF'
probes:
  - name: whole
    read: "file: leak.log"
    save: true
  - name: plain
    read: "file: leak.log"
  - name: bad
    read: "file: leak.log"
    save: "/tmp/elsewhere"
EOF
S_OUT="$(sp)"
check "save: true saves" "$S_READS/whole.txt" "$(grep '"whole"' <<<"$S_OUT" | jq -r .saved.path)"
check_absent "a probe without save saves nothing" '"saved"' "$(grep '"plain"' <<<"$S_OUT")"
check "save takes true or false only, never a path" "error" "$(grep '"bad"' <<<"$S_OUT" | jq -r .state)"
check "the error says so" "save is true or false" "$(grep '"bad"' <<<"$S_OUT" | jq -r .evidence)"
check_rc "the path value wrote nothing there" 1 "$([ -e /tmp/elsewhere/bad.txt ] && echo 0 || echo 1)"

echo "== probe save: the whole panel screen in one read =="
jq -cn '{agents: {}, pane_list: [{pane_id: "w8:p6F", tab_id: "w8:t1", cwd: "/x/plugins/herdr-graph-engineering", terminal_title_stripped: "herdr-graph-panel", viewport_rows: 88}],
    panes: {"w8:p6F": {bare_lines: 79, lines: (["PANEL TOP ROW"] + [range(2; 88) | "lane-\(.) WORKING"] + ["password=hunter2xyz"])}}}' >"$S_TMP/state.json"
mkdir -p "$S_REPO/.herdr-graph" && printf 'monitor_allow:\n  - "panel:"\n' >"$S_REPO/.herdr-graph/settings.yaml"
S_OUT="$(sp --name screen --read "panel:" --save)"
check "the panel probe is ok" "ok" "$(jq -r .state <<<"$S_OUT")"
check "the file holds the top row" "PANEL TOP ROW" "$(cat "$S_READS/screen.txt")"
check "and every lane row" "lane-87 WORKING" "$(cat "$S_READS/screen.txt")"
check_absent "masked on the panel too" "hunter2xyz" "$(cat "$S_READS/screen.txt")"

echo "== probe save: a renamed monitor lane takes its reads folder =="
mkdir -p "$S_READS" && printf 'x\n' >"$S_READS/keep.txt"
(cd "$S_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" rename --repo "$S_REPO" --lane smon --to smon2 >/dev/null 2>&1)
check_rc "the reads folder moved with the lane" 0 "$([ -f "$S_DIR/reads/smon2/keep.txt" ] && echo 0 || echo 1)"
check_rc "the old folder is gone" 1 "$([ -e "$S_READS" ] && echo 0 || echo 1)"

rm -rf "${S_TMP:?}"
