#!/usr/bin/env bash
# section-monitors-datadog.sh -- sourced by run-tests.sh; do not run standalone.
# The monitors-datadog preset against the real monitor of herdr-graph-engineering. This lives at
# repository level because a plugin's own tests never reach into another plugin.
# P2: every rendered read and the target passes monitor.sh guard (ALLOWED) or is listed in the
# preset's approvals (NEEDS APPROVAL), with the default values and the edge values of the filters.
# P4: the rendered probes file runs whole through monitor.sh probe on a scratch monitor lane with a
# synthetic pup: one line per probe, no error, two bounded pup calls, and no creator/email/handle in
# the probe lines or the saved reads.
echo "== monitors-datadog: the preset against monitor.sh =="
MD_TMP="$(mktemp -d)"
MD_REPO="$MD_TMP/repo"
git init -q -b main "$MD_REPO" && git -C "$MD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
MD_HG="$REPO/plugins/herdr-graph-engineering"
MD_MD="$REPO/plugins/monitors-datadog"
MD_BIN="$MD_TMP/bin" && mkdir -p "$MD_BIN" "$MD_TMP/home" "$MD_TMP/config" "$MD_TMP/fixtures"
data_rules_none "$MD_TMP/config"
cp "$MD_MD/tests/fixtures/pup" "$MD_BIN/pup" && chmod +x "$MD_BIN/pup"
cp "$MD_MD/tests/fixtures/list.json" "$MD_MD/tests/fixtures/search.json" "$MD_TMP/fixtures/"
MD_ENV=(env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK
    HOME="$MD_TMP/home" XDG_CONFIG_HOME="$MD_TMP/config" XDG_STATE_HOME="$MD_TMP/state"
    XDG_CACHE_HOME="$MD_TMP/cache" PATH="$MD_BIN:$MD_HG/tests/fixtures/stub-herdr:$PATH"
    HERDR_STUB_DIR="$MD_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_PRESET_NOW=1796083200
    HERDR_PRESET_TOOL_PATH="$MD_BIN" PUP_FIXTURE_DIR="$MD_TMP/fixtures" PUP_ARGS_FILE="$MD_TMP/pup.args")
mdp() { (cd "$MD_REPO" && "${MD_ENV[@]}" bash "$MD_MD/scripts/preset.sh" "$@"); }
mdh() { local s="$1"; shift; (cd "$MD_REPO" && "${MD_ENV[@]}" bash "$MD_HG/scripts/$s.sh" "$@"); }

md_guard() { # LABEL RENDER-JSON
    local j="$2" r v approvals
    approvals="$(jq -r '.approvals[]' <<<"$j")"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        r="${r#cmd: }"
        v="$(mdh monitor guard --cmd "$r" 2>&1)"
        case "$v" in
            ALLOWED*) check "P2 $1: allowed: ${r:0:70}" "ALLOWED" "$v" ;;
            "NEEDS APPROVAL"*) check "P2 $1: needs approval only when listed: ${r:0:50}" "$r" "$approvals" ;;
            *) check "P2 $1: allowed or a listed approval: ${r:0:70}" "ALLOWED" "$v" ;;
        esac
    done < <(jq -r '.inputs.targets' <<<"$j"; jq -r '.probes' <<<"$j" | yq -r '.probes[].read')
}
for os in linux macos; do
    md_guard "default ($os)" "$(mdp render datadog-slo --os "$os")"
    md_guard "filters ($os)" "$(mdp render datadog-slo --os "$os" --set org=org-b --set site=us3.datadoghq.com \
        --set query=availability --set tag=env:test --set tags=team:team-a,service:svc-a \
        --set 'name_regex=a\b"c|x y' --set slo_ids=slo-alpha-001,slo-beta-002 --set interval=45m \
        --set budget_pct=35 --set drop_pct=7 --set burn=elevated --set top=5 --set list_limit=25 \
        --set status_limit=50 --set max_findings=3)"
done

# P4: the probes file whole, with approved reads and a synthetic pup
mkdir -p "$MD_TMP/state" && printf '{"agents": {}}' >"$MD_TMP/state.json"
top="$(git -C "$MD_REPO" rev-parse --show-toplevel)"
j="$(mdp render datadog-slo --os linux)"
lane="$(jq -r '.lane' <<<"$j")"
pf="$(jq -r '.probes_file' <<<"$j")"
check "P4: the probes file is the lane's default" "$top/.git/herdr-graph/reports/$lane-probes.yaml" "$pf"
mkdir -p "$(dirname "$pf")" && jq -r '.probes' <<<"$j" >"$pf"
rf="$(jq -r '.runtime_file' <<<"$j")"
mkdir -p "$(dirname "$rf")" && jq -r '.runtime' <<<"$j" >"$rf" && chmod +x "$rf"
mdh lane new --repo "$MD_REPO" --lane "$lane" --pattern monitor --idea "$(jq -r '.idea' <<<"$j")" --owner graph \
    --input targets="$(jq -r '.inputs.targets' <<<"$j")" --input interval="$(jq -r '.inputs.interval' <<<"$j")" \
    --input until="$(jq -r '.inputs.until' <<<"$j")" >/dev/null 2>&1
check "P4: the monitor lane exists" "monitor" "$(yq -r '.pattern' "$top/.git/herdr-graph/$lane.yaml" 2>&1)"
while IFS= read -r a; do
    [ -n "$a" ] || continue
    mdh monitor allow --repo "$MD_REPO" --cmd "$a" --words "yes, read the SLOs through pup" >/dev/null 2>&1
done < <(jq -r '.approvals[]' <<<"$j")
: >"$MD_TMP/pup.args"
out="$(mdh monitor probe --monitor "$lane" --repo "$MD_REPO" 2>&1)"; rc=$?
check_rc "P4: one line per probe (2)" 2 "$(grep -c '^{' <<<"$out")"
check_rc "P4: no probe fails on the synthetic fixture" 0 "$(grep '"test"' <<<"$out" | grep -c '"state":"fail"')"
check_absent "P4: no probe in state error" '"state":"error"' "$out"
check_absent "P4: no creator in the probe lines" "creator" "$out"
check_absent "P4: no creator values in the probe lines" "fixture-person" "$out"
check_absent "P4: no email values in the probe lines" "example.invalid" "$out"
check_rc "P4: two preflight checks and two bounded SLO reads" 4 "$(wc -l <"$MD_TMP/pup.args" | tr -d ' ')"
check_rc "P4: two auth checks" 2 "$(grep -c 'auth status' "$MD_TMP/pup.args")"
check_rc "P4: one list call" 1 "$(grep -c 'slos list' "$MD_TMP/pup.args")"
check_rc "P4: one batched status call" 1 "$(grep -c 'api v1/slo/search' "$MD_TMP/pup.args")"
check_absent "P4: no per-SLO status call" "slos status" "$(cat "$MD_TMP/pup.args")"
for probe in slo-list slo-status; do
    line="$(grep "\"probe\":\"$probe\"" <<<"$out")"
    check "P4 $probe: the read is ok" '"state":"ok"' "$line"
    sf="$(jq -r '.saved.path // ""' <<<"$line")"
    check "P4 $probe: the whole projected read is saved" "yes" "$([ -s "$sf" ] && echo yes || echo no)"
    saved="$(cat "$sf" 2>/dev/null)"
    check_absent "P4 $probe: no creator key in the saved read" "creator" "$saved"
    check_absent "P4 $probe: no email key in the saved read" "email" "$saved"
    check_absent "P4 $probe: no handle key in the saved read" "handle" "$saved"
    check_absent "P4 $probe: no creator value in the saved read" "fixture-person" "$saved"
    check_absent "P4 $probe: no email value in the saved read" "example.invalid" "$saved"
done
sf="$(jq -r '.saved.path // ""' <<<"$(grep '"probe":"slo-status"' <<<"$out")")"
check "P4: the saved statuses are sorted by budget left" '["slo-beta-002","slo-alpha-001","slo-gamma-003"]' "$(jq -c '[.[].id]' "$sf" 2>/dev/null)"
check "P4: no status is invented for a missing row" "NO DATA" "$(jq -r '.[] | select(.id == "slo-gamma-003") | .state' "$sf" 2>/dev/null)"
[ "$rc" = 2 ] && check_rc "P4: no exit 2" 0 "$rc"
rm -rf "${MD_TMP:?}"
