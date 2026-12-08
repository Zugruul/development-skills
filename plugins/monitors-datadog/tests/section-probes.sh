#!/usr/bin/env bash
# section-probes.sh -- sourced by run-tests.sh; do not run standalone.
# The rendered reads run with a synthetic pup fixture. They must project only the allowed fields:
# no creator, email or handle; list filters apply locally; the batched status read gives the budget,
# state, burn and link, sorted by budget left. Each data read is gated by its own auth check.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== probes: synthetic pup reads are projected and bounded =="

MD_TMP="$(mktemp -d)"
MD_REPO="$MD_TMP/repo"
git_repo "$MD_REPO"
mkdir -p "$MD_TMP/home" "$MD_TMP/config"
pr() {
    (cd "$MD_REPO" && env HOME="$MD_TMP/home" XDG_CONFIG_HOME="$MD_TMP/config" HERDR_PRESET_NOW=1796083200 HERDR_PRESET_TOOL_PATH="$FIX" \
        PATH="$MD_TMP/bin:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@")
}
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
write_runtime() { # RENDER-JSON -> the runtime file, executable
    local rf
    rf="$(jq -r '.runtime_file' <<<"$1")"
    mkdir -p "$(dirname "$rf")"
    jq -r '.runtime' <<<"$1" >"$rf"
    chmod +x "$rf"
}
read_of() {
    write_runtime "$1"
    probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'
}
run_read() { # READ ARGS-FILE -> the read's output, with the synthetic pup first on PATH
    local r="${1#cmd: }" args="$2"
    : >"$args"
    (cd "$MD_REPO" && env PUP_FIXTURE_DIR="$FIX" PUP_ARGS_FILE="$args" PATH="$FIX:$PATH" bash -c "$r" 2>&1)
}
keys_of() { jq -c '[.. | objects | keys[]] | unique' <<<"$1"; }

j="$(pr render datadog-slo --os linux)"
list="$(read_of "$j" slo-list)"
out="$(run_read "$list" "$MD_TMP/list.args")"
check_rc "list: the auth check and one list call" 2 "$(wc -l <"$MD_TMP/list.args" | tr -d ' ')"
check "list: no agent envelope and read-only" "--no-agent --read-only" "$(cat "$MD_TMP/list.args")"
check "list: uses the default org session with an empty --org" "--org  slos list" "$(cat "$MD_TMP/list.args")"
check "list: three synthetic SLOs" "3" "$(jq 'length' <<<"$out")"
check "list: the service comes from the configurable tag" "svc-a" "$(jq -r '.[0].service' <<<"$out")"
check "list: a missing service tag is a dash" "-" "$(jq -r '.[] | select(.id == "slo-gamma-003") | .service' <<<"$out")"
check "list: the allowed keys only" '["id","name","service","tags","target","timeframe","type"]' "$(jq -c '.[0] | keys' <<<"$out")"
check "list: target and timeframe" '[99.9,"30d"]' "$(jq -c '[.[0].target, .[0].timeframe]' <<<"$out")"
check_absent "list: no creator key" "creator" "$(keys_of "$out")"
check_absent "list: no email key" "email" "$(keys_of "$out")"
check_absent "list: no handle key" "handle" "$(keys_of "$out")"
check_absent "list: no creator value" "fixture-person" "$out"
check_absent "list: no creator email value" "example.invalid" "$out"

status="$(read_of "$j" slo-status)"
out="$(run_read "$status" "$MD_TMP/status.args")"
check_rc "status: the auth check and one batched search call" 2 "$(wc -l <"$MD_TMP/status.args" | tr -d ' ')"
check "status: the batched search endpoint" "api v1/slo/search" "$(cat "$MD_TMP/status.args")"
check "status: the page size" "page[size]=100" "$(cat "$MD_TMP/status.args")"
check "status: no agent envelope and read-only" "--no-agent --read-only" "$(cat "$MD_TMP/status.args")"
check "status: three statuses" "3" "$(jq 'length' <<<"$out")"
check "status: sorted by error budget left" '["slo-beta-002","slo-alpha-001","slo-gamma-003"]' "$(jq -c '[.[].id]' <<<"$out")"
check "status: states are OK, BREACHED and NO DATA" '["BREACHED","OK","NO DATA"]' "$(jq -c '[.[].state]' <<<"$out")"
check "status: the budget left" '-5' "$(jq -c '.[0].budget_left' <<<"$out")"
check "status: the budget unit" '"minutes"' "$(jq -c '.[0].budget_unit' <<<"$out")"
check "status: the burn level" '"elevated"' "$(jq -c '.[0].burn' <<<"$out")"
check "status: the link" '"https://app.datadoghq.com/slo?slo_id=slo-beta-002"' "$(jq -c '.[0].link' <<<"$out")"
check "status: the allowed keys only" '["budget_left","budget_unit","burn","burn_timeframe","id","link","name","service","sli","state","tags","target","timeframe","type"]' "$(jq -c '.[0] | keys' <<<"$out")"
check_absent "status: no creator key" "creator" "$(keys_of "$out")"
check_absent "status: no email key" "email" "$(keys_of "$out")"
check_absent "status: no handle key" "handle" "$(keys_of "$out")"
check_absent "status: no creator value" "fixture-person" "$out"
check_absent "status: no creator email value" "example.invalid" "$out"
check_absent "status: no raw response attributes" '"attributes"' "$out"

j="$(pr render datadog-slo --os linux --set 'name_regex=^batch')"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/f.args")"
check "filter: the name regex" '["slo-beta-002"]' "$(jq -c '[.[].id]' <<<"$out")"
out="$(run_read "$(read_of "$j" slo-status)" "$MD_TMP/f.args")"
check "filter: the name regex on the status read too" '["slo-beta-002"]' "$(jq -c '[.[].id]' <<<"$out")"

j="$(pr render datadog-slo --os linux --set slo_ids=slo-gamma-003)"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/f.args")"
check "filter: ids" '["slo-gamma-003"]' "$(jq -c '[.[].id]' <<<"$out")"

j="$(pr render datadog-slo --os linux --set tags=team:team-a)"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/f.args")"
check "filter: every named tag is required" '["slo-alpha-001","slo-gamma-003"]' "$(jq -c '[.[].id]' <<<"$out")"

j="$(pr render datadog-slo --os linux --set service_tag=team)"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/f.args")"
check "service_tag: another tag key gives the service column" "team-b" "$(jq -r '.[] | select(.id == "slo-beta-002") | .service' <<<"$out")"

j="$(pr render datadog-slo --os linux --set org=org-b --set list_limit=25 --set status_limit=50 --set site=us3.datadoghq.com)"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/f.args")"
check "options: org, limit and the default session flag reach the stub" "--org org-b slos list --limit 25" "$(cat "$MD_TMP/f.args")"
check "options: the query and tag filters are passed, empty by default" "--query  --tags-query" "$(cat "$MD_TMP/f.args")"
out="$(run_read "$(read_of "$j" slo-status)" "$MD_TMP/f.args")"
check "options: org and status page size reach the stub" "--org org-b api v1/slo/search -F page[size]=50" "$(cat "$MD_TMP/f.args")"
check "options: the site in the link" '"https://app.us3.datadoghq.com/slo?slo_id=slo-alpha-001"' "$(jq -c '.[1].link' <<<"$out")"

# tag: both reads must select the same SLOs. The extra fixture has one env:other SLO; the server
# filters are stubbed, so the local projection must drop it too.
j="$(pr render datadog-slo --os linux --set tag=env:test)"
export PUP_FIXTURE_LIST="$FIX/list-tag.json" PUP_FIXTURE_SEARCH="$FIX/search-tag.json"
out="$(run_read "$(read_of "$j" slo-list)" "$MD_TMP/tag.args")"
check "tag: the list keeps env:test" "3" "$(jq 'length' <<<"$out")"
check_absent "tag: the list drops env:other" "slo-delta-004" "$out"
out="$(run_read "$(read_of "$j" slo-status)" "$MD_TMP/tag.args")"
check "tag: the status read keeps env:test" "3" "$(jq 'length' <<<"$out")"
check_absent "tag: the status read drops env:other" "slo-delta-004" "$out"
check "tag: the status search carries the tag" "query=env:test" "$(cat "$MD_TMP/tag.args")"

j="$(pr render datadog-slo --os linux --set query=availability --set tag=env:test)"
out="$(run_read "$(read_of "$j" slo-status)" "$MD_TMP/tag.args")"
check "tag: query and tag are one search filter" "query=availability env:test" "$(cat "$MD_TMP/tag.args")"
check_absent "tag: the status read drops env:other with query and tag" "slo-delta-004" "$out"
unset PUP_FIXTURE_LIST PUP_FIXTURE_SEARCH

j="$(pr render datadog-slo --os linux)"
out="$(run_read "$(read_of "$j" slo-status)" "$MD_TMP/tag.args")"
check_absent "an empty query and tag leave no stray space in the search filter" "query= " "$(cat "$MD_TMP/tag.args")"

# the target runs too: the preflight check, no SLO read
j="$(pr render datadog-slo --os linux)"
write_runtime "$j"
t="$(jq -r '.inputs.targets' <<<"$j")"
out="$(run_read "$t" "$MD_TMP/target.args")"
check_rc "target: one auth check" 1 "$(wc -l <"$MD_TMP/target.args" | tr -d ' ')"
check "target: it is the preflight" "auth status" "$(cat "$MD_TMP/target.args")"
check "target: authenticated says OK" "OK:" "$out"
check_absent "target: no creator" "creator" "$out"
rm -rf "${MD_TMP:?}"
