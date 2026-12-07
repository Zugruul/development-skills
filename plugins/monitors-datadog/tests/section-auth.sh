#!/usr/bin/env bash
# section-auth.sh -- sourced by run-tests.sh; do not run standalone.
# The runtime pup gate: the preflight checks pup is on PATH and authenticated before any SLO read,
# the target and both probes use it, the approvals list them, and missing/auth/error states are
# explicit findings inputs (no SLO endpoint is called and no empty n/a data is produced).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-datadog/tests/run-tests.sh" >&2; exit 2; }
echo "== auth: the pup gate runs before every SLO read =="

AU_TMP="$(mktemp -d)"
AU_REPO="$AU_TMP/repo"
git_repo "$AU_REPO"
mkdir -p "$AU_TMP/home" "$AU_TMP/config"
apr() {
    (cd "$AU_REPO" && env HOME="$AU_TMP/home" XDG_CONFIG_HOME="$AU_TMP/config" HERDR_PRESET_NOW=1796083200 \
        HERDR_PRESET_TOOL_PATH="$FIX" PATH="$FIX:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@")
}
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
read_of() { probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }
write_runtime() { # RENDER-JSON -> the runtime file, executable
    local rf
    rf="$(jq -r '.runtime_file' <<<"$1")"
    mkdir -p "$(dirname "$rf")"
    jq -r '.runtime' <<<"$1" >"$rf"
    chmod +x "$rf"
    printf '%s' "$rf"
}
run_gate() { # READ ARGS-FILE AUTH-STATE [PATH] -> output, exit status of the read
    local r="${1#cmd: }" args="$2" state="$3" p="${4:-$FIX:$PATH}"
    : >"$args"
    (cd "$AU_REPO" && env PUP_AUTH_STATE="$state" PUP_FIXTURE_DIR="$FIX" PUP_ARGS_FILE="$args" PATH="$p" bash -c "$r" 2>&1)
}

j="$(apr render datadog-slo --os linux)"
rf="$(write_runtime "$j")"
check "runtime: the render names a runtime file" "$AU_REPO/.git/herdr-graph/reports/monitor-datadog-slo-pup-gate-" "$(jq -r '.runtime_file' <<<"$j")"
check "runtime: it holds the gate script" "PUP_MISSING" "$(jq -r '.runtime' <<<"$j")"
check "runtime: it is executable" "yes" "$([ -x "$rf" ] && echo yes || echo no)"
check "target: the preflight runs before any SLO read" "auth" "$(jq -r '.inputs.targets' <<<"$j")"
check_absent "target: no SLO list call in the target" "slos list" "$(jq -r '.inputs.targets' <<<"$j")"
for p in slo-list slo-status; do
    r="$(read_of "$j" "$p")"
    check "$p: runs the runtime gate" "$rf" "$r"
    check "$p: parses its exit code" '"parse":"exit"' "$(probes_of "$j" | jq -c --arg n "$p" '.[] | select(.name == $n) | {parse, test}')"
    check "$p: tests success" '"test":"== 0"' "$(probes_of "$j" | jq -c --arg n "$p" '.[] | select(.name == $n) | {parse, test}')"
    check "$p: saves the whole projected read" "true" "$(probes_of "$j" | jq -r --arg n "$p" '.[] | select(.name == $n) | .save')"
done
check "approvals: the target and the two probes" "3" "$(jq '.approvals | length' <<<"$j")"
while IFS= read -r a; do
    [ -n "$a" ] || continue
    check "approvals: the runtime command is listed" "$a" "$(jq -r '.inputs.targets' <<<"$j")"$'\n'"$(probes_of "$j" | jq -r '.[].read' | sed 's/^cmd: //')"
done < <(jq -r '.approvals[]' <<<"$j")

target="$(jq -r '.inputs.targets' <<<"$j")"
out="$(run_gate "$target" "$AU_TMP/target.args" ok)"; rc=$?
check_rc "target, authenticated: ok" 0 "$rc"
check "target, authenticated: says so" "OK:" "$out"
check_rc "target: one auth status call" 1 "$(wc -l <"$AU_TMP/target.args" | tr -d ' ')"
check "target: the read-only pup flags" -- "--no-agent --read-only" "$(cat "$AU_TMP/target.args")"
check "target: an auth status call" "auth status" "$(cat "$AU_TMP/target.args")"
check_absent "target: no SLO list call" "slos list" "$(cat "$AU_TMP/target.args")"
check_absent "target: no SLO search call" "api v1/slo/search" "$(cat "$AU_TMP/target.args")"

for p in slo-list slo-status; do
    r="$(read_of "$j" "$p")"
    out="$(run_gate "$r" "$AU_TMP/$p.args" ok)"; rc=$?
    check_rc "$p, authenticated: ok" 0 "$rc"
    check "$p, authenticated: a JSON array" "[" "${out:0:1}"
    check_rc "$p: the auth check, then one SLO read" 2 "$(wc -l <"$AU_TMP/$p.args" | tr -d ' ')"
    check "$p: the auth check comes first" "auth status" "$(head -1 "$AU_TMP/$p.args")"
done

for p in slo-list slo-status; do
    r="$(read_of "$j" "$p")"
    out="$(run_gate "$r" "$AU_TMP/$p-no.args" no)"; rc=$?
    check_rc "$p, not authenticated: exit 12" 12 "$rc"
    check "$p, not authenticated: says to log in" "AUTH_REQUIRED" "$out"
    check "$p, not authenticated: names the login command" "pup auth login --site datadoghq.com" "$out"
    check_absent "$p, not authenticated: no JSON data" '"id"' "$out"
    check_absent "$p, not authenticated: no SLO list call" "slos list" "$(cat "$AU_TMP/$p-no.args")"
    check_absent "$p, not authenticated: no SLO search call" "api v1/slo/search" "$(cat "$AU_TMP/$p-no.args")"
done
out="$(run_gate "$target" "$AU_TMP/target-no.args" no)"; rc=$?
check_rc "target, not authenticated: exit 12" 12 "$rc"
check "target, not authenticated: says to log in" "AUTH_REQUIRED" "$out"
check "target, not authenticated: names the default session" "default session" "$out"

for p in slo-list slo-status; do
    r="$(read_of "$j" "$p")"
    out="$(run_gate "$r" "$AU_TMP/$p-err.args" error)"; rc=$?
    check_rc "$p, auth check fails: exit 11" 11 "$rc"
    check "$p, auth check fails: says what to check" "AUTH_ERROR" "$out"
    check_absent "$p, auth check fails: no SLO call" "api v1/slo/search" "$(cat "$AU_TMP/$p-err.args")"
done

# no pup on PATH: a directory with bash and jq only, so the gate cannot find pup
mkdir -p "$AU_TMP/nobin"
ln -sf "$(command -v bash)" "$AU_TMP/nobin/bash"
ln -sf "$(command -v jq)" "$AU_TMP/nobin/jq"
for p in slo-list slo-status; do
    r="$(read_of "$j" "$p")"
    out="$(run_gate "$r" "$AU_TMP/$p-missing.args" ok "$AU_TMP/nobin")"; rc=$?
    check_rc "$p, pup missing: exit 10" 10 "$rc"
    check "$p, pup missing: says to install pup" "PUP_MISSING" "$out"
    check "$p, pup missing: says to install" "Install pup" "$out"
    check_absent "$p, pup missing: no JSON data" '"id"' "$out"
    check_rc "$p, pup missing: no pup call at all" 0 "$(wc -l <"$AU_TMP/$p-missing.args" | tr -d ' ')"
done
out="$(run_gate "$target" "$AU_TMP/target-missing.args" ok "$AU_TMP/nobin")"; rc=$?
check_rc "target, pup missing: exit 10" 10 "$rc"
check "target, pup missing: says to install pup" "PUP_MISSING" "$out"

# once auth works again, the same probe succeeds: the finding condition clears by itself
r="$(read_of "$j" slo-list)"
out="$(run_gate "$r" "$AU_TMP/again.args" ok)"; rc=$?
check_rc "after auth is restored: the same probe runs again" 0 "$rc"
check "after auth is restored: data is back" "slo-alpha-001" "$out"
rm -rf "${AU_TMP:?}"
