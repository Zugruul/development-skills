#!/usr/bin/env bash
# section-datarulesblock.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 2: before setup (state missing or unconfirmed) no ingest lane reads its source and
# no monitor read or feeder reaches an outside system (data-rules.sh check --reach); a repository-only
# read still runs. Once the rules are set (state none), the same reads run.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the block before setup =="

B_TMP="$(cd "$(mktemp -d)" && pwd -P)"
B_REPO="$B_TMP/repo" B_CFG="$B_TMP/config" B_BIN="$B_TMP/bin"
mkdir -p "$B_CFG" "$B_BIN"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '#!/bin/sh\nprintf "{\\"ok\\":1}\\n__HTTP_STATUS__200"\n' >"$B_BIN/curl"
printf '#!/bin/sh\necho 42\n' >"$B_BIN/datadog-ci"
chmod +x "$B_BIN/curl" "$B_BIN/datadog-ci"
printf '#!/bin/sh\necho '"'"'{"id": "A-1", "title": "one"}'"'"'\n' >"$B_TMP/adapter.sh"
bs() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$B_CFG" PATH="$B_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$B_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
reach() { bs data-rules check --reach "$1"; }

echo "-- check --reach in state missing"
for r in "mcp: datadog.query_metrics" "http: https://api.example.com/health" "page: https://app.example.com" "cmd: datadog-ci slo get x" "cmd: pup slos list" \
    "cmd: curl -s https://api.datadoghq.com/api/v1/slo" "cmd: FOO=1 /usr/local/bin/sentry-cli issues list" "cmd: curl https://status.example.com"; do
    out="$(reach "$r")"; rc=$?
    check "missing: $r is refused" "REACH DENIED" "$out"
    check_rc "missing: $r exits 6" 6 "$rc"
done
check "the refusal says what to do" "Set the data rules first: /herdr-graph-engineering:data-rules" "$(reach "mcp: sentry.list_issues")"
check "the refusal names the vendor" "it reaches datadog" "$(reach "cmd: datadog-ci slo get x")"
for r in "cmd:/bin/bash -lc 'sentry-cli info'" "cmd:/usr/bin/env sentry-cli info"; do
    out="$(reach "$r")"; rc=$?
    check "missing: $r is refused" "REACH DENIED" "$out"
    check_rc "missing: $r exits 6" 6 "$rc"
done
for r in "cmd: doppler run -p proj -- sentry-cli info" "cmd: uv run --with x sentry-cli info" "cmd: pipx run --spec x sentry-cli info" \
    "cmd: poetry run sentry-cli info" "cmd: bundle exec sentry-cli info" "cmd: dotenv -- sentry-cli info" "cmd: firejail sentry-cli info"; do
    out="$(reach "$r")"; rc=$?
    check "missing: $r is refused" "REACH DENIED" "$out"
    check_rc "missing: $r exits 6" 6 "$rc"
done
check "missing: cmd: poetry run pytest runs" "REACH ALLOWED" "$(reach "cmd: poetry run pytest")"
check "missing: cmd: /usr/bin/env git status runs" "REACH ALLOWED" "$(reach "cmd: /usr/bin/env git status")"
# a vendor command behind a shell interpreter, a common prefix or a package runner, and the value of an option
for r in "cmd: bash -c 'sentry-cli info'" "cmd: sh -c \"jira issue list\"" "cmd: zsh -lc 'cd x && datadog-ci slo get'" "cmd: timeout 10 sentry-cli info" \
    "cmd: timeout -s KILL 10 sentry-cli info" "cmd: watch -n 5 sentry-cli info" "cmd: npx @sentry/cli info" "cmd: npx -y @datadog/datadog-ci@2 slo get" \
    "cmd: nice -n 5 sentry-cli info" "cmd: sudo -u bob sentry-cli info" "cmd: env -u X jira issue list" "cmd: stdbuf -oL sentry-cli info" \
    "cmd: flock /tmp/l sentry-cli info" "cmd: ionice -c 2 -n 7 sentry-cli info" "cmd: pnpm dlx @sentry/cli info" "cmd: bash -o pipefail -c 'sentry-cli info'"; do
    out="$(reach "$r")"; rc=$?
    check "missing: $r is refused" "REACH DENIED" "$out"
    check_rc "missing: $r exits 6" 6 "$rc"
done
for r in "cmd: ps aux" "cmd: ps aux | grep jira" "cmd: echo jira" "http: http://localhost:8080/health" "http: http://127.0.0.1/x" "file: README.md" "graph: health" "lane: x"; do
    out="$(reach "$r")"; rc=$?
    check "missing: $r runs" "REACH ALLOWED" "$out"
    check_rc "missing: $r exits 0" 0 "$rc"
done

echo "-- monitor probes and cmd targets in state missing"
out="$(bs monitor probe --repo "$B_REPO" --read "http: https://api.example.com/health")"
check_eq "an http probe of an outside host is refused" "refused" "$(jq -r .state <<<"$out")"
check "its reason is the data rules" "data rules are not set" "$(jq -r '.error // .why // .reason // ""' <<<"$out")$out"
out="$(bs monitor probe --repo "$B_REPO" --read "cmd: datadog-ci slo get x")"
check_eq "a cmd probe of a built-in vendor command is refused" "refused" "$(jq -r .state <<<"$out")"
printf 'seen\n' >"$B_TMP/seen.txt"
out="$(bs monitor probe --repo "$B_REPO" --read "mcp: datadog.get_slo" --observed "$B_TMP/seen.txt")"
check_eq "an mcp probe is refused" "refused" "$(jq -r .state <<<"$out")"
out="$(bs monitor probe --repo "$B_REPO" --read "http: http://localhost:9/health")"
check_absent "a loopback http probe is not refused by the data rules" "data rules" "$out"
out="$(bs monitor probe --repo "$B_REPO" --read "graph: health")"
check_absent "a graph probe is not refused by the data rules" "data rules" "$out"

echo "-- feeders in state missing"
bs lane new --repo "$B_REPO" --lane mon --pattern monitor --idea "watch" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null
mkdir -p "$B_REPO/.git/herdr-graph/reports"
cat >"$B_REPO/.git/herdr-graph/reports/mon-probes.yaml" <<'YAML'
probes: []
feeders:
  - stream: slo
    read: "cmd: datadog-ci slo get x"
    every: 30
YAML
out="$(bs feeder start --repo "$B_REPO" --monitor mon --no-wait)"
check "a feeder of a built-in vendor command is refused" "REFUSED slo" "$out"
check "its reason is the data rules" "data rules are not set" "$out"

echo "-- ingest lanes in state missing"
out="$(bs ingest new --repo "$B_REPO" --source acme --instance one --command "sh $B_TMP/adapter.sh" --gate "true")"; rc=$?
check "a new ingest lane is refused" "DATA RULES NOT SET (state missing)" "$out"
check_rc "a new ingest lane exits 6" 6 "$rc"
check "the refusal says what to do" "/herdr-graph-engineering:data-rules" "$out"

echo "-- state none: the same reads run"
data_rules_none "$B_CFG"
check "none: an outside http read passes the data rules" "REACH ALLOWED" "$(reach "http: https://api.example.com/health")"
check "none: an mcp read passes the data rules" "REACH ALLOWED" "$(reach "mcp: datadog.query_metrics")"
out="$(bs monitor probe --repo "$B_REPO" --read "cmd: datadog-ci slo get x")"
check_absent "none: the cmd probe is not refused by the data rules" "data rules" "$out"
out="$(bs ingest new --repo "$B_REPO" --source acme --instance one --command "sh $B_TMP/adapter.sh" --gate "true")"; rc=$?
check "none: a new ingest lane is made" "INGEST" "$out"
lane="$(printf '%s' "$out" | sed -n 's/^INGEST \([^ ]*\).*/\1/p' | head -1)"
check "none: a fetch runs" "FETCHED" "$(bs ingest fetch --repo "$B_REPO" --lane "$lane")"

echo "-- unconfirmed: the tick waits, fetch and start are refused"
yq -i '.marks.sources.acme = ["pii"]' "$B_CFG/herdr-graph/data-rules.yaml"
out="$(HERDR_GRAPH_IN_TICK=1 bs ingest tick --repo "$B_REPO" --lane "$lane")"
check "unconfirmed: the tick waits" "WAIT $lane data rules not set (state unconfirmed)" "$out"
out="$(bs ingest fetch --repo "$B_REPO" --lane "$lane")"; rc=$?
check "unconfirmed: a fetch is refused" "DATA RULES NOT SET (state unconfirmed)" "$out"
check_rc "unconfirmed: a fetch exits 6" 6 "$rc"
out="$(bs ingest start --repo "$B_REPO" --lane "$lane")"; rc=$?
check "unconfirmed: a start is refused" "DATA RULES NOT SET" "$out"
check_rc "unconfirmed: a start exits 6" 6 "$rc"

rm -rf "${B_TMP:?}"
