#!/usr/bin/env bash
# section-presets.sh -- sourced by run-tests.sh; do not run standalone.
# preset.sh: list, show, check and render the datadog-slo preset: its probes, approvals, streams and
# finding rules, and the target read. No Datadog call is made.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: list, show, check, render =="

MD_TMP="$(mktemp -d)"
MD_REPO="$MD_TMP/repo"
git_repo "$MD_REPO"
MD_TOP="$(git -C "$MD_REPO" rev-parse --show-toplevel)"
mkdir -p "$MD_TMP/home" "$MD_TMP/config"
REAL_HOME="$HOME"
# pr ARGS...: preset.sh in a scratch repository with a scratch HOME and a fixed clock
pr() {
    (cd "$MD_REPO" && env HOME="$MD_TMP/home" XDG_CONFIG_HOME="$MD_TMP/config" HERDR_PRESET_NOW=1796083200 HERDR_PRESET_TOOL_PATH="$FIX" \
        PATH="$MD_TMP/bin:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@")
}
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
read_of() { probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }

out="$(pr list 2>&1)"
check "list: names datadog-slo from the plugin" "datadog-slo	plugin	" "$out"
check "check: the preset passes the schema" "PRESET OK datadog-slo" "$(pr check "$PLUGIN/presets/datadog-slo.yaml" 2>&1)"
out="$(pr show datadog-slo 2>&1)"
check "show: says where the preset comes from" "SOURCE plugin $PLUGIN/presets/datadog-slo.yaml" "$out"
check "show: prints the file" "name: datadog-slo" "$out"
pr show nope >/dev/null 2>&1
check_rc "show: an unknown preset is exit 3" 3 $?

for os in linux macos; do
    j="$(pr render datadog-slo --os "$os" 2>&1)"
    check_rc "render ($os): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
    check "render ($os): the default lane name" '"monitor-datadog-slo"' "$(jq -c '.lane' <<<"$j")"
    check "render ($os): the probes text is YAML with a probes list" "true" "$(jq -r '.probes' <<<"$j" | yq '.probes | length > 0' 2>&1)"
    all="$(jq -r '[.inputs.targets, .probes, .idea] | join("\n")' <<<"$j")"
    left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
    check_rc "render ($os): no placeholder is left ($left)" 0 "${#left}"
    # shellcheck disable=SC2016  # a literal ${
    check_absent "render ($os): no shell variable is left" '${' "$all"
    check_absent "render ($os): no test machine home path" "$REAL_HOME/" "$all"
    check "render ($os): until is a time 7 days from the start" "time 2026-12-08T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
    check "render ($os): the default probes file" "$MD_TOP/.git/herdr-graph/reports/monitor-datadog-slo-probes.yaml" "$(jq -r '.probes_file' <<<"$j")"
    check "render ($os): the target is the auth preflight" "auth '' 'datadoghq.com'" "$(jq -r '.inputs.targets' <<<"$j")"
    check_absent "render ($os): the target has no ;" ";" "$(jq -r '.inputs.targets' <<<"$j")"
    check "render ($os): two probes" "2" "$(probes_of "$j" | jq 'length')"
    check "render ($os): probe names are unique" "2" "$(probes_of "$j" | jq '[.[].name] | unique | length')"
    check "render ($os): the list and batched status reads" '["slo-list","slo-status"]' "$(probes_of "$j" | jq -c '[.[].name]')"
    check_absent "render ($os): no per-SLO status fan-out" "slos status" "$(probes_of "$j")"
    check_absent "render ($os): no creator field in the probes" "creator" "$all"
    check_absent "render ($os): no judge" "judge" "$(probes_of "$j" | jq -c '[.[].parse]')"
    runtime="$(jq -r '.runtime_file' <<<"$j")"
    check "render ($os): the runtime file is in the lane's reports folder" "$MD_TOP/.git/herdr-graph/reports/monitor-datadog-slo-pup-gate-" "$runtime"
    check "render ($os): the runtime helper is included" "PUP_MISSING" "$(jq -r '.runtime' <<<"$j")"
    while IFS= read -r r; do
        check "render ($os): a read runs the runtime gate" "cmd: $runtime" "$r"
        check "render ($os): the read saves its whole projected JSON" "true" "$(probes_of "$j" | jq -r --arg r "$r" '.[] | select(.read == $r) | .save')"
        check "render ($os): the read is approved once" "${r#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
    done < <(probes_of "$j" | jq -r '.[].read')
    check "render ($os): every approval is the target or a probe read" "3" "$(jq '.approvals | length' <<<"$j")"
    reads_all="$(probes_of "$j" | jq -r '.[].read')"$'\n'"$(jq -r '.inputs.targets' <<<"$j")"
    while IFS= read -r a; do
        [ -n "$a" ] || continue
        check "render ($os): an approval is a rendered read" "cmd: $a" "$reads_all"
    done < <(jq -r '.approvals[]' <<<"$j")
    s="$(jq -c '.streams' <<<"$j")"
    check "render ($os): at most 7 streams" "0" "$(jq 'length > 7 | if . then 1 else 0 end' <<<"$s")"
    for id in slos breached budget-left log alerts; do
        check "render ($os): the $id stream" "\"$id\"" "$(jq -c '[.[].id]' <<<"$s")"
    done
    check "render ($os): slos is a table" '"table"' "$(jq -c '.[] | select(.id == "slos") | .kind' <<<"$s")"
    check "render ($os): breached is a gauge" '"gauge"' "$(jq -c '.[] | select(.id == "breached") | .kind' <<<"$s")"
    check "render ($os): budget-left is a line" '"line"' "$(jq -c '.[] | select(.id == "budget-left") | .kind' <<<"$s")"
    idea="$(jq -r '.idea' <<<"$j")"
    check "render ($os): the brief names the budget threshold" "budget" "$idea"
    check "render ($os): the brief names a new breach" "newly BREACHED" "$idea"
    check "render ($os): the brief names a fast drop" "dropped" "$idea"
    check "render ($os): the brief names no data after reporting" "NO DATA" "$idea"
    check "render ($os): the brief names the read cap" "status_limit" "$idea"
    check_absent "render ($os): no claim about a matched total the reads do not hold" "more SLOs matched" "$idea"
    check "render ($os): an unrepresented status row is NOT READ" "A listed SLO with no status row is NOT READ" "$idea"
    check "render ($os): the brief says only reads" "read-only" "$idea"
done

j="$(pr render datadog-slo --os linux)"
check "source: the preset file is the source input" "/presets/datadog-slo.yaml" "$(jq -r '.inputs.source' <<<"$j")"
check "target: the auth preflight, no SLO read" "auth" "$(jq -r '.inputs.targets' <<<"$j")"
rm -rf "${MD_TMP:?}"
