#!/usr/bin/env bash
# section-options.sh -- sourced by run-tests.sh; do not run standalone.
# The generic options: org, site, filters, thresholds, interval and lane, and the refusals.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== options: values reach the reads, bad values are refused =="

MD_TMP="$(mktemp -d)"
MD_REPO="$MD_TMP/repo"
git_repo "$MD_REPO"
mkdir -p "$MD_TMP/home" "$MD_TMP/config"
pr() {
    (cd "$MD_REPO" && env HOME="$MD_TMP/home" XDG_CONFIG_HOME="$MD_TMP/config" HERDR_PRESET_NOW=1796083200 HERDR_PRESET_TOOL_PATH="$FIX" \
        PATH="$MD_TMP/bin:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@")
}
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
read_of() { probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }

j="$(pr render datadog-slo --os linux --set org=org-b --set site=us3.datadoghq.com --set tag=env:test \
    --set tags=team:team-a,service:svc-a --set 'name_regex=^edge' --set slo_ids=slo-alpha-001,slo-beta-002 \
    --set query='availability' --set service_tag=service --set budget_pct=35 --set drop_pct=7 --set burn=elevated \
    --set top=5 --set list_limit=25 --set status_limit=50 --set max_findings=3 --set interval=15m)"
r="$(read_of "$j" slo-list)"
check "org: reaches the list read" "list 'org-b' 'us3.datadoghq.com'" "$r"
check "tag: reaches both the list filter and the projection" "'env:test'" "$r"
check "query: reaches the list read" "'availability' 'env:test'" "$r"
check "list_limit: the list page size" "'service' '25'" "$r"
check "name_regex: passed to the projection as data" "'^edge'" "$r"
check "slo_ids: passed to the projection as data" "'slo-alpha-001,slo-beta-002'" "$r"
check "tags: the local tag filter" "'team:team-a,service:svc-a'" "$r"
check "service_tag: the service tag key" "'service' '25'" "$r"
r="$(read_of "$j" slo-status)"
check "org: reaches the status read" "status 'org-b' 'us3.datadoghq.com'" "$r"
check "status_limit: the batched status page size" "'service' '50'" "$r"
check "status: the query and tag reach the search read" "'availability' 'env:test'" "$r"
check "site: reaches the link" "'us3.datadoghq.com'" "$r"
check "interval: the input" '"15m"' "$(jq -c '.inputs.interval' <<<"$j")"
check "budget_pct: in the brief" "35" "$(jq -r '.idea' <<<"$j")"
check "drop_pct: in the brief" "7" "$(jq -r '.idea' <<<"$j")"
check "burn: in the brief" "elevated" "$(jq -r '.idea' <<<"$j")"
check "top: in the brief" "5" "$(jq -r '.idea' <<<"$j")"
check "max_findings: in the brief" "3" "$(jq -r '.idea' <<<"$j")"
check "until: 7 days from a custom start" "time 2026-12-08T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"

j="$(pr render datadog-slo --os linux --set until=2d)"
check "until: days from the start" "time 2026-12-03T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
j="$(pr render datadog-slo --os linux --set until=2027-01-01T00:00:00Z)"
check "until: an ISO time" "time 2027-01-01T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
j="$(pr render datadog-slo --os linux --set burn=)"
check "burn: empty turns the rule off" "no burn finding" "$(jq -r '.idea' <<<"$j")"

j="$(pr render datadog-slo --os linux --lane monitor-datadog-slo-2)"
check "--lane: renders that name" '"monitor-datadog-slo-2"' "$(jq -c '.lane' <<<"$j")"
check "--lane: the probes file follows the name" "monitor-datadog-slo-2-probes.yaml" "$(jq -r '.probes_file' <<<"$j")"

refuse() { # label, expected text, args...
    local label="$1" want="$2" out rc
    shift 2
    out="$(pr render datadog-slo --os linux "$@" 2>&1)"; rc=$?
    check_rc "$label: refused" 2 "$rc"
    check "$label: names the rule" "$want" "$out"
}
refuse "an unknown key" "nope" --set nope=1
refuse "an int out of range" "budget_pct" --set budget_pct=101
refuse "a negative int" "budget_pct" --set budget_pct=-1
refuse "a zero limit" "list_limit" --set list_limit=0
refuse "a limit over 1000" "list_limit" --set list_limit=1001
refuse "a zero top" "top" --set top=0
refuse "a top over 100" "top" --set top=101
refuse "a bad name regex" "name_regex" --set 'name_regex=['
refuse "an id list with an empty id" "slo_ids" --set 'slo_ids=slo-alpha-001,,slo-beta-002'
refuse "an id list with a space" "slo_ids" --set 'slo_ids=slo alpha'
refuse "a single quote in a value" "single quote" --set "org=it's"
refuse "a newline in a value" "newline" --set "org=a
b"
refuse "a control character in a value" "control character" --set "org=a$(printf '\001')b"
refuse "a bad burn regex" "burn" --set 'burn=['
refuse "a bad interval" "interval" --set interval=5x
refuse "an interval over 45m" "45m" --set interval=46m
refuse "a lane with uppercase" "lane" --lane Monitor-X
refuse "a lane with an underscore" "lane" --lane monitor_x
out="$(pr render nope --os linux 2>&1)"; rc=$?
check_rc "an unknown preset: exit 3" 3 "$rc"
check "an unknown preset: names it" "NO PRESET" "$out"
mkdir -p "$MD_TMP/no-tools"
j="$(cd "$MD_REPO" && env HOME="$MD_TMP/home" XDG_CONFIG_HOME="$MD_TMP/config" HERDR_PRESET_NOW=1796083200 \
    HERDR_PRESET_TOOL_PATH="$MD_TMP/no-tools" PATH="$MD_TMP/bin:$PATH" bash "$PLUGIN/scripts/preset.sh" render datadog-slo --os linux)"
check "no pup at render: the probes are still the runtime gate (not silent n/a)" "2" "$(probes_of "$j" | jq 'length')"
check "no pup at render: both probes parse the gate exit" "2" "$(probes_of "$j" | jq '[.[] | select(.parse == "exit")] | length')"
check "no pup at render: the target and both probes are approved" "3" "$(jq '.approvals | length' <<<"$j")"
rm -rf "${MD_TMP:?}"
