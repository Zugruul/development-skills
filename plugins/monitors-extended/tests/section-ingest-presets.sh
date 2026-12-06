#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal stub and jq text
# section-ingest-presets.sh -- sourced by run-tests.sh; do not run standalone.
# preset.sh ingest-list, ingest-show and ingest-render: the four ingest presets (GitHub issues, Jira,
# ClickUp, any command) for the ingest lanes of herdr-graph-engineering. Each rendered adapter runs
# here against a stub gh or curl on PATH (no network): it prints one JSON item a line, with the
# qualified id, the priority as a number and the closed state; credentials stay in the environment.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== ingest presets: list, show, render, the adapters against stubs =="

IP_TMP="$(mktemp -d)"
IP_REPO="$IP_TMP/repo"
git_repo "$IP_REPO"
IP_BIN="$IP_TMP/bin" && mkdir -p "$IP_BIN" "$IP_TMP/home" "$IP_TMP/config"
ip() { (cd "$IP_REPO" && env HOME="$IP_TMP/home" XDG_CONFIG_HOME="$IP_TMP/config" bash "$PLUGIN/scripts/preset.sh" "$@"); }
# the stubs: each logs its arguments to $IP_TMP/<tool>.args and prints $IP_TMP/<tool>.out; a Jira
# issue read (an epic) logs to <tool>.issue.args and prints <tool>.issue.out
for t in gh curl; do
    printf '#!/bin/sh\nk=""\ncase "$*" in */rest/api/3/issue/*) k=".issue" ;; esac\nfor a in "$@"; do printf "%%s\\n" "$a"; done >"%s/%s$k.args"\ncat "%s/%s$k.out"\n' \
        "$IP_TMP" "$t" "$IP_TMP" "$t" >"$IP_BIN/$t"
    chmod +x "$IP_BIN/$t"
done
# run_adapter JSON [VAR=VALUE...]: the rendered command with the env ingest.sh gives it, the stubs first on PATH
run_adapter() {
    local j="$1"; shift
    (cd "$IP_TMP" && env -i HOME="$IP_TMP/home" PATH="$IP_BIN:/usr/bin:/bin:/usr/local/bin:$(dirname "$(command -v jq)")" \
        INGEST_SOURCE="$(jq -r .source <<<"$j")" INGEST_INSTANCE="t" INGEST_SCOPE="$(jq -r .scope <<<"$j")" \
        INGEST_QUERY="$(jq -r .query <<<"$j")" INGEST_LANE="ingest-t" INGEST_LIMIT=200 "$@" bash -c "$(jq -r .command <<<"$j")" </dev/null)
}

# --- list and show ---
out="$(ip ingest-list 2>&1)"
for p in plugin-ingest-github-issues plugin-ingest-jira plugin-ingest-clickup plugin-ingest-command; do
    check "ingest-list: names $p from the plugin" "$p	plugin	" "$out"
done
out="$(ip ingest-show plugin-ingest-jira 2>&1)"
check "ingest-show: says where it comes from" "SOURCE plugin $PLUGIN/ingest-presets/plugin-ingest-jira.yaml" "$out"
ip ingest-show nope >/dev/null 2>&1
check_rc "ingest-show: an unknown preset is exit 3" 3 $?

# --- render ---
j="$(ip ingest-render plugin-ingest-github-issues --scope Zugruul/Development-Skills --query "is:open label:bug" 2>&1)"
check "render: the source" '"source":"github"' "$(jq -c '{source}' <<<"$j")"
check "render: the scope as given" "Zugruul/Development-Skills" "$(jq -r .scope <<<"$j")"
check "render: the tools it needs" '["gh","jq"]' "$(jq -c .requires <<<"$j")"
check "render: the ingest.sh new arguments" '["--source","github","--preset","plugin-ingest-github-issues","--scope","Zugruul/Development-Skills","--query","is:open label:bug","--command"' "$(jq -c .new <<<"$j")"
check "render: the command reads the scope from the environment" '$INGEST_SCOPE' "$(jq -r .command <<<"$j")"
check_absent "render: the scope is never written into the command" "Zugruul" "$(jq -r .command <<<"$j")"
ip ingest-render plugin-ingest-github-issues --scope "not a repo" >/dev/null 2>&1
check_rc "render: a GitHub scope is OWNER/REPO (exit 2)" 2 $?
ip ingest-render plugin-ingest-github-issues >/dev/null 2>&1
check_rc "render: the scope is required (exit 2)" 2 $?
j2="$(ip ingest-render plugin-ingest-github-issues --scope a/b --instance bugs --lane ingest-bugs --set mode=auto 2>&1)"
check "render: instance, lane and settings pass through" '"--instance","bugs","--lane","ingest-bugs","--set","mode=auto"' "$(jq -c .new <<<"$j2")"
ip ingest-render plugin-ingest-github-issues --scope a/b --set writeback=on >/dev/null 2>&1
check_rc "render: writeback stays off (exit 2)" 2 $?
ip ingest-render plugin-ingest-command --scope "sentry top" >/dev/null 2>&1
check_rc "render: the command preset needs --command (exit 2)" 2 $?
jc="$(ip ingest-render plugin-ingest-command --source sentry-errors --scope "api project" --command "sentry-top.sh --json" 2>&1)"
check "render: the command preset takes the command as written" "sentry-top.sh --json" "$(jq -r .command <<<"$jc")"
check "render: a custom source slug" '"source":"sentry-errors"' "$(jq -c '{source}' <<<"$jc")"
ip ingest-render plugin-ingest-jira --scope "project PAY" --set "api-token=abc123secret" >/dev/null 2>&1
check_rc "render: a credential in --set is refused (exit 2)" 2 $?
check "render: Jira names its environment" '["JIRA_SITE","JIRA_EMAIL","JIRA_API_TOKEN"]' "$(jq -c .env <<<"$(ip ingest-render plugin-ingest-jira --scope "project PAY" 2>&1)")"

# --- GitHub: gh issue list ---
printf '%s' '[{"number":905,"title":"Panel wraps long names","url":"https://github.com/zugruul/development-skills/issues/905","body":"b","labels":[{"name":"bug"},{"name":"P1"}],"updatedAt":"2026-12-04T10:00:00Z"},
{"number":906,"title":"No priority","url":"u","body":null,"labels":[],"updatedAt":"2026-12-04T11:00:00Z"}]' >"$IP_TMP/gh.out"
out="$(run_adapter "$j" 2>&1)"
check "github: one line per issue" "2" "$(grep -c '^{' <<<"$out")"
check "github: the qualified id, owner and repository lowercase" '"qualified_id":"github:zugruul/development-skills#905"' "$out"
check "github: the label P1 is priority 1" '"priority":1' "$(head -1 <<<"$out")"
check "github: no priority label is null" '"priority":null' "$(sed -n 2p <<<"$out")"
check "github: labels as strings" '"labels":["bug","P1"]' "$out"
check "github: a null body is empty" '"body":""' "$(sed -n 2p <<<"$out")"
args="$(cat "$IP_TMP/gh.args")"
check "github: lists open issues of the lowercase repository" "zugruul/development-skills" "$args"
check "github: passes the query to --search" "is:open label:bug" "$args"
check "github: at most INGEST_LIMIT" "200" "$args"

# --- Jira: the REST search ---
printf '%s' '{"issues":[{"key":"PAY-131","fields":{"summary":"Retry declined cards once","priority":{"id":"2"},"labels":["agent"],"updated":"2026-12-04T09:00:00.000+0000","status":{"statusCategory":{"key":"indeterminate"}},"description":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"Retry once."}]}]}}},
{"key":"PAY-132","fields":{"summary":"Done one","priority":null,"labels":[],"updated":"2026-12-04T09:00:00.000+0000","status":{"statusCategory":{"key":"done"}},"description":null}}]}' >"$IP_TMP/curl.out"
jj="$(ip ingest-render plugin-ingest-jira --scope "project PAY" 2>&1)"
out="$(run_adapter "$jj" JIRA_SITE=acme.atlassian.net JIRA_EMAIL=me@example.com JIRA_API_TOKEN=stub-not-real 2>&1)"
check "jira: the qualified id holds the site" '"qualified_id":"jira:acme:PAY-131"' "$out"
check "jira: the priority id as a number" '"priority":2' "$(head -1 <<<"$out")"
check "jira: no priority is null" '"priority":null' "$(sed -n 2p <<<"$out")"
check "jira: the description as plain text" '"body":"Retry once."' "$out"
check "jira: a done status is closed" '"state":"closed"' "$(sed -n 2p <<<"$out")"
check "jira: the browse link" '"url":"https://acme.atlassian.net/browse/PAY-131"' "$out"
args="$(cat "$IP_TMP/curl.args")"
check "jira: the search endpoint of the site" "https://acme.atlassian.net/rest/api/3/search/jql" "$args"
check "jira: the scope becomes JQL" 'jql=project = "PAY" AND statusCategory != Done' "$args"
check "jira: basic auth from the environment" "me@example.com:stub-not-real" "$args"
check_absent "jira: the token is never in the command" "stub-not-real" "$(jq -r .command <<<"$jj")"
out="$(run_adapter "$jj" JIRA_EMAIL=me@example.com JIRA_API_TOKEN=x 2>&1)"
check "jira: a missing JIRA_SITE fails and says so" "JIRA_SITE" "$out"
printf '%s' '{"key":"PAY-120","fields":{"summary":"Q1 checkout","updated":"2026-12-03T09:00:00.000+0000"}}' >"$IP_TMP/curl.issue.out"
je="$(ip ingest-render plugin-ingest-jira --scope "epic PAY-120" 2>&1)"
out="$(run_adapter "$je" JIRA_SITE=acme.atlassian.net JIRA_EMAIL=me@example.com JIRA_API_TOKEN=x 2>&1)"
check "jira: an epic is one line" "1" "$(grep -c '^{' <<<"$out")"
check "jira: the epic holds its children" '"children":[{' "$out"
check "jira: the epic's id" '"qualified_id":"jira:acme:PAY-120"' "$out"
check "jira: the epic's title" '"title":"Q1 checkout"' "$out"
check "jira: reads the epic itself" "https://acme.atlassian.net/rest/api/3/issue/PAY-120" "$(cat "$IP_TMP/curl.issue.args")"
check "jira: the children query" 'jql=parent = "PAY-120" AND statusCategory != Done' "$(cat "$IP_TMP/curl.args")"

# --- ClickUp: the list tasks ---
printf '%s' '{"tasks":[{"id":"86abc","name":"Hero banner","url":"https://app.clickup.com/t/86abc","text_content":"Design it","priority":{"id":"1","priority":"urgent"},"tags":[{"name":"design"}],"date_updated":"1796374800000","status":{"type":"open"}},
{"id":"86abd","name":"Closed one","url":"u","priority":null,"tags":[],"date_updated":null,"status":{"type":"closed"}}]}' >"$IP_TMP/curl.out"
jk="$(ip ingest-render plugin-ingest-clickup --scope "list 901" --query "tags[]=agent" 2>&1)"
out="$(run_adapter "$jk" CLICKUP_TOKEN=pk_stub 2>&1)"
check "clickup: the qualified id holds the list" '"qualified_id":"clickup:901:86abc"' "$out"
check "clickup: urgent is priority 1" '"priority":1' "$(head -1 <<<"$out")"
check "clickup: the update time as ISO-8601" '"updated_at":"2026-12-04T' "$(head -1 <<<"$out")"
check "clickup: a closed status is closed" '"state":"closed"' "$(sed -n 2p <<<"$out")"
check "clickup: no priority is null" '"priority":null' "$(sed -n 2p <<<"$out")"
args="$(cat "$IP_TMP/curl.args")"
check "clickup: the list's task endpoint, with the query" "https://api.clickup.com/api/v2/list/901/task?include_closed=false&subtasks=true&page=0&tags[]=agent" "$args"
check "clickup: the token from the environment" "Authorization: pk_stub" "$args"
out="$(run_adapter "$jk" 2>&1)"
check "clickup: a missing CLICKUP_TOKEN fails and says so" "CLICKUP_TOKEN" "$out"
ip ingest-render plugin-ingest-clickup --scope "board x" >/dev/null 2>&1
check_rc "render: a ClickUp scope is list ID (exit 2)" 2 $?

rm -rf "${IP_TMP:?}"
