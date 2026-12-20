#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal brief text
# section-artifactproofs.sh -- sourced by run-tests.sh; do not run standalone.
# artifact-proofs (src/artifactproofs.sh): off by default, and off the brief is the brief of before,
# byte for byte. On for a lane (session, repository, lane type or lane; the narrowest wins), the brief
# of an implementer gets one "## Artifact proofs" section with the user's extra text. A missing
# extension is said with its install command; setup only reads; report.sh --artifact records the
# links with the node. A stub gh only: no real upload.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_REPO="$A_TMP/repo" A_OTHER="$A_TMP/other"
git init -q -b main "$A_REPO" && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git init -q -b main "$A_OTHER"
A_DIR="$A_REPO/.git/herdr-graph"
A_BIN="$A_TMP/bin" && mkdir -p "$A_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$A_BIN/$k"; chmod +x "$A_BIN/$k"; done
# the stub gh: the extension is listed only when $A_TMP/hasext exists; list fails unless $A_TMP/preview
# exists; every call is logged
printf '#!/bin/sh\necho "$*" >>"%s/gh.log"\ncase "$1 $2" in\n"extension list") [ -f "%s/hasext" ] && echo "gh pr-artifact github/gh-pr-artifact v1.0.0" ;;\n"pr-artifact --help") exit 0 ;;\n"pr-artifact list") [ -f "%s/preview" ] || { echo "HTTP 404: Not Found" >&2; exit 1; } ;;\n*) exit 1 ;;\nesac\nexit 0\n' \
    "$A_TMP" "$A_TMP" "$A_TMP" >"$A_BIN/gh"
chmod +x "$A_BIN/gh"
as() { local s="$1"; shift; (cd "$A_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$A_TMP/config" PATH="$FIX/stub-herdr:$A_BIN:$PATH" HERDR_STUB_DIR="$A_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH="$A_BIN/gh" NO_COLOR=1 HERDR_ENV=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
aw() { (cd "$A_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$A_REPO" >/dev/null 2>&1); }
al() { yq -r "$2" "$A_DIR/$1.yaml"; }
aset() { as session setting artifact-proofs "$@" --session graph; }
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$A_TMP/state.json"
as session set --key pane --value w1:p1 >/dev/null
as session set --key orchestrator --value graph >/dev/null
# abrief LANE PATTERN: a lane whose impl node the engine starts; prints its brief with the lane
# name, the run id and the report time made the same for every lane
abrief() {
    as lane new --repo "$A_REPO" --lane "$1" --pattern "$2" --idea "build the thing" --gate "sleep 600" --branch "feat/x" --owner graph >/dev/null
    mkdir -p "$A_TMP/co-$1"
    aw own --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$A_TMP/co-$1"
    as engine start --repo "$A_REPO" --lane "$1" --node impl >/dev/null 2>&1
    sed -e "s/$1/LANE/g" -e 's/[0-9]\{8\}T[0-9]\{6\}/TIME/g' -e 's/^Run id: .*/Run id: RUN/' -e 's/[0-9]\{10\}-[0-9]\{1,\}/RUN/g' \
        "$(find "$A_DIR/reports" -name "$1-impl-*.brief.md" | head -1)"
}

echo "== artifact-proofs: off by default, and off gives the brief of before, byte for byte =="
check "status: off by default" "ARTIFACT-PROOFS off (default)" "$(aset status)"
check_absent "status while off: no gh call" "extension" "$(cat "$A_TMP/gh.log" 2>/dev/null)"
B_DEF="$(abrief adef solo)"
check "a brief was built" "## Brief" "$B_DEF"
check_absent "off: no artifact section" "Artifact proofs" "$B_DEF"
check_absent "off: no word of the extension" "gh pr-artifact" "$B_DEF"
aset off >/dev/null
B_OFF="$(abrief aoff solo)"
check "set off: the same brief, byte for byte" same "$([ "$B_DEF" = "$B_OFF" ] && echo same)"

echo "== artifact-proofs: a repository-only on leaves other repositories off =="
as session setting artifact-proofs on --repo "$A_OTHER" --session graph >/dev/null
check "status of the other repository: on" "ARTIFACT-PROOFS on (repository)" "$(as session setting artifact-proofs status --repo "$A_OTHER" --session graph)"
check "status of this repository: still off" "ARTIFACT-PROOFS off (session)" "$(as session setting artifact-proofs status --repo "$A_REPO" --session graph)"
B_OTH="$(abrief aoth solo)"
check "this repository's brief is the brief of before, byte for byte" same "$([ "$B_DEF" = "$B_OTH" ] && echo same)"
check "status, on anywhere: the missing extension and its install command" "setup: gh-pr-artifact not installed; install it: gh extension install github/gh-pr-artifact" "$(aset status)"
check "status, on anywhere: the feature preview line" 'avatar menu > Feature preview > "Pull Request Artifacts"' "$(aset status)"

echo "== artifact-proofs: on for this repository, with extra text: the implementer's brief gets the section =="
as session setting artifact-proofs on --repo "$A_REPO" --text "only UI changes: one screenshot per changed screen, light and dark" --session graph >/dev/null
B_ON="$(abrief aon solo)"
check "the section is there" "## Artifact proofs"$'\n'"The artifact-proofs setting is on (repository)." "$B_ON"
check "the extra text reaches the brief" "- The user's extra instructions: only UI changes: one screenshot per changed screen, light and dark" "$B_ON"
check "it names the upload command" 'gh pr-artifact publish <pr-url> <file.md>' "$B_ON"
check "never secrets" 'Never upload secrets, `.env*` files, tokens' "$B_ON"
check "a missing extension is skipped, never installed" 'When it is missing, do not install it: write `ARTIFACTS SKIPPED: gh-pr-artifact not installed` in your report and go on.' "$B_ON"
check "an upload never fails the node" "An upload never fails this node." "$B_ON"
check "the links go to report.sh" '--artifact <link>' "$B_ON"
aonly() { awk '/^## Artifact proofs$/ {skip = 1; next} skip && /^## / {skip = 0} !skip' | grep -v '^$'; }
check "on adds only the section: the rest is the brief of before" same "$([ "$(printf '%s\n' "$B_ON" | aonly)" = "$(printf '%s\n' "$B_DEF" | grep -v '^$')" ] && echo same)"
check "the status shows the scope and its text" "extra: only UI changes" "$(aset status)"

echo "== artifact-proofs: a lane type scope wins over the repository; a lane scope over both =="
aset off --pattern solo >/dev/null
B_TYPE="$(abrief atype solo)"
check "off for lane type solo: the brief of before" same "$([ "$B_DEF" = "$B_TYPE" ] && echo same)"
check "the status lists the lane type" "lane type solo" "$(aset status)"
aset on --lane alane --repo "$A_REPO" --text "a benchmark output" >/dev/null
B_LANE="$(abrief alane solo)"
check "on for the lane: the section, with the lane's text" "The artifact-proofs setting is on (lane)." "$B_LANE"
check "the lane's text" "extra instructions: a benchmark output" "$B_LANE"
check "artifact-proofs: --pattern or --lane, not both" "--pattern or --lane, not both" "$(aset on --lane x --pattern solo --repo "$A_REPO" 2>&1)"
check "no secret as text" "SECRET" "$(aset on --text "token ghp_0123456789abcdef0123456789abcdef0123" 2>&1)"
aset clear >/dev/null
check "a plain clear clears every scope" "ARTIFACT-PROOFS off (default)" "$(as session setting artifact-proofs status --repo "$A_REPO" --session graph)"
check "resume.sh --settings lists it" "ARTIFACT-PROOFS off (default)" "$(as resume --settings --session graph 2>&1)"

echo "== artifact-proofs: setup only reads, and never fails =="
: >"$A_TMP/gh.log"
out="$(as artifact-proofs setup 2>&1)"; rc=$?
check_rc "setup without the extension ends 0" 0 "$rc"
check "it prints the install command" "gh-pr-artifact not installed. Install it yourself: gh extension install github/gh-pr-artifact" "$out"
check "it names the feature preview" 'Feature preview > "Pull Request Artifacts"' "$out"
touch "$A_TMP/hasext"
out="$(as artifact-proofs setup --pr https://github.com/o/r/pull/1 2>&1)"; rc=$?
check_rc "a preview that is off: still 0" 0 "$rc"
check "the preview off is one line" "check: the preview is off or not available for https://github.com/o/r/pull/1 (HTTP 404: Not Found). The setting stays usable" "$out"
touch "$A_TMP/preview"
check "the preview on: an upload can work" "an upload can work" "$(as artifact-proofs setup --pr https://github.com/o/r/pull/1 2>&1)"
check_absent "setup never installs or uploads" "extension install" "$(cat "$A_TMP/gh.log")"
check_absent "nor publishes" "publish" "$(cat "$A_TMP/gh.log")"

echo "== artifact-proofs: report.sh --artifact records the links with the node =="
out="$(as report --repo "$A_REPO" --lane aon --node impl --result fail --ref r.md --artifact https://github.com/o/r/pull/3/artifacts/7 --artifact not-a-link 2>&1)"
check "the report is recorded" "REPORTED aon impl fail" "$out"
check "a value that is no artifact link is said and left out" "NOTE --artifact not-a-link is not a pull request artifact link: left out" "$out"
check "the link is recorded with the node" "artifacts: https://github.com/o/r/pull/3/artifacts/7" "$(as lane show --repo "$A_REPO" --lane aon --json | jq -c '[.. | strings | select(test("artifacts:"))]')"

stop_loops
rm -rf "${A_TMP:?}"
