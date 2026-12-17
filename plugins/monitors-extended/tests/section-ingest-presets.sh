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
printf '%s' '{"issues":[{"key":"PAY-131","fields":{"summary":"Retry declined cards once","priority":{"id":"2"},"labels":["agent"],"updated":"2026-12-04T09:00:00.000+0000","status":{"name":"In Progress","statusCategory":{"key":"indeterminate"}},"description":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"Retry once."}]}]}}},
{"key":"PAY-132","fields":{"summary":"Done one","priority":null,"labels":[],"updated":"2026-12-04T09:00:00.000+0000","status":{"statusCategory":{"key":"done"}},"description":null}}]}' >"$IP_TMP/curl.out"
jj="$(ip ingest-render plugin-ingest-jira --scope "project PAY" 2>&1)"
out="$(run_adapter "$jj" JIRA_SITE=acme.atlassian.net JIRA_EMAIL=me@example.com JIRA_API_TOKEN=stub-not-real 2>&1)"
check "jira: the qualified id holds the site" '"qualified_id":"jira:acme:PAY-131"' "$out"
check "jira: the priority id as a number" '"priority":2' "$(head -1 <<<"$out")"
check "jira: no priority is null" '"priority":null' "$(sed -n 2p <<<"$out")"
check "jira: the description as plain text" '"body":"Retry once."' "$out"
check "jira: a done status is closed" '"state":"closed"' "$(sed -n 2p <<<"$out")"
check "jira: the status name of each issue" '"status":"In Progress"' "$(head -1 <<<"$out")"
check "jira: the status group from the category" '"status_group":"active"' "$(head -1 <<<"$out")"
check "jira: a done category is the done group" '"status_group":"done"' "$(sed -n 2p <<<"$out")"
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
printf '%s' '{"tasks":[{"id":"86abc","name":"Hero banner","url":"https://app.clickup.com/t/86abc","text_content":"Design it","priority":{"id":"1","priority":"urgent"},"tags":[{"name":"design"}],"date_updated":"1796374800000","status":{"status":"in progress","type":"custom"},"assignees":[{"username":"sam.lee","email":"x@example.org"}]},
{"id":"86abd","name":"Closed one","url":"u","priority":null,"tags":[],"date_updated":null,"status":{"type":"closed"}}]}' >"$IP_TMP/curl.out"
jk="$(ip ingest-render plugin-ingest-clickup --scope "list 901" --query "tags[]=agent" 2>&1)"
out="$(run_adapter "$jk" CLICKUP_TOKEN=pk_stub 2>&1)"
check "clickup: the qualified id holds the list" '"qualified_id":"clickup:901:86abc"' "$out"
check "clickup: urgent is priority 1" '"priority":1' "$(head -1 <<<"$out")"
check "clickup: the update time as ISO-8601" '"updated_at":"2026-12-04T' "$(head -1 <<<"$out")"
check "clickup: a closed status is closed" '"state":"closed"' "$(sed -n 2p <<<"$out")"
check "clickup: no priority is null" '"priority":null' "$(sed -n 2p <<<"$out")"
check "clickup: the status name of each task" '"status":"in progress"' "$(head -1 <<<"$out")"
check "clickup: the status group from the status type" '"status_group":"active"' "$(head -1 <<<"$out")"
check "clickup: the assignees as usernames" '"assignees":["sam.lee"]' "$(head -1 <<<"$out")"
args="$(cat "$IP_TMP/curl.args")"
check "clickup: the list's task endpoint, with the query" "https://api.clickup.com/api/v2/list/901/task?include_closed=false&subtasks=true&page=0&tags[]=agent" "$args"
check "clickup: the token from the environment" "Authorization: pk_stub" "$args"
out="$(run_adapter "$jk" 2>&1)"
check "clickup: a missing CLICKUP_TOKEN fails and says so" "CLICKUP_TOKEN" "$out"
ip ingest-render plugin-ingest-clickup --scope "board x" >/dev/null 2>&1
check_rc "render: a ClickUp scope is list ID (exit 2)" 2 $?

# --- ClickUp through the connector of the allowed Claude profile ---
check "ingest-list: names the ClickUp connector preset" "plugin-ingest-clickup-connector	plugin	" "$(ip ingest-list 2>&1)"
jn="$(ip ingest-render plugin-ingest-clickup-connector --scope "list 901" --query "tagged agent" 2>&1)"
check_eq "connector: the source is clickup" "clickup" "$(jq -r .source <<<"$jn")"
check "connector: it needs claude and jq" '["claude","jq"]' "$(jq -c .requires <<<"$jn")"
check_eq "connector: no token in the environment" "[]" "$(jq -c .env <<<"$jn")"
check "connector: the lane runs it on the allowed Claude profile" '"--set","profile=claude"' "$(jq -c .new <<<"$jn")"
check "connector: it polls hourly" '"--set","poll-every=1h"' "$(jq -c .new <<<"$jn")"
check "connector: a model fetch gets 600 s" '"--set","fetch-timeout=600s"' "$(jq -c .new <<<"$jn")"
jo="$(ip ingest-render plugin-ingest-clickup-connector --scope "list 901" --set poll-every=30m 2>&1)"
check "connector: the user's setting wins" '"--set","poll-every=30m"' "$(jq -c .new <<<"$jo")"
check_absent "connector: and the preset's own value of it goes" "poll-every=1h" "$(jq -c .new <<<"$jo")"
ip ingest-render plugin-ingest-clickup-connector --scope "list 901" --command "x" >/dev/null 2>&1
check_rc "connector: it renders its own command (exit 2)" 2 $?
# a stub claude: logs its arguments, prints $IP_TMP/claude.out (a model's answer), exits $IP_TMP/claude.rc
printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done >"%s/claude.args"\ncat "%s/claude.out"\nexit "$(cat "%s/claude.rc" 2>/dev/null || echo 0)"\n' \
    "$IP_TMP" "$IP_TMP" "$IP_TMP" >"$IP_BIN/claude"
chmod +x "$IP_BIN/claude"
printf '%s\n' 'Here are the tasks:' \
    '{"_meta":{"me":"sam.lee","statuses":[{"name":"TO DO","group":"not-started","order":0}],"junk":1}}' \
    '{"id":"86c1","title":"Export fails on the reports page","url":"https://app.clickup.com/t/86c1","body":"The export returns 500.","priority":"2","labels":["bug"],"updated_at":"2026-12-01T00:00:00Z","state":"open","status":"IN PROGRESS","status_group":"active","assignees":["sam.lee"],"assignee_email":"x@example.org"}' \
    '```' '{"id":86,"title":"Old one","state":"closed"}' '{"title":"no id"}' >"$IP_TMP/claude.out"
out="$(run_adapter "$jn" 2>&1)"
check_eq "connector: one line per task with an id and a title, and the workflow line" "3" "$(grep -c '^{' <<<"$out")"
check "connector: the qualified id holds the list" '"qualified_id":"clickup:901:86c1"' "$(grep -v _meta <<<"$out" | head -1)"
check "connector: a priority as text becomes a number" '"priority":2' "$(grep -v _meta <<<"$out" | head -1)"
check_eq "connector: only the item fields" "assignees,body,id,labels,priority,qualified_id,state,status,status_group,title,updated_at,url" "$(grep -v _meta <<<"$out" | head -1 | jq -r 'keys | join(",")')"
check "connector: a closed task is closed" '"state":"closed"' "$(grep -v _meta <<<"$out" | sed -n 2p)"
check "connector: the status name passes" '"status":"IN PROGRESS"' "$(grep -v _meta <<<"$out" | head -1)"
check "connector: the status group passes" '"status_group":"active"' "$(grep -v _meta <<<"$out" | head -1)"
check "connector: the assignee handles pass" '"assignees":["sam.lee"]' "$(grep -v _meta <<<"$out" | head -1)"
check "connector: the workflow line passes as _meta" '{"_meta":{"me":"sam.lee","statuses":[{"name":"TO DO","group":"not-started","order":0}]}}' "$out"
check "connector: a number id becomes text" '"id":"86"' "$(grep -v _meta <<<"$out" | sed -n 2p)"
args="$(cat "$IP_TMP/claude.args")"
check "connector: the prompt asks for the status name" "status (the task's status name, as written)" "$args"
check_eq "connector: claude runs headless, the prompt first" "-p" "$(head -1 <<<"$args")"
check "connector: the prompt names the list" "ClickUp list 901" "$(sed -n 2p <<<"$args")"
check "connector: the prompt passes the query" "Only tasks that match: tagged agent." "$(sed -n 2p <<<"$args")"
check "connector: the prompt asks for de-identified text" "title and body must be de-identified" "$args"
check "connector: only the connector's read tools" "mcp__claude_ai_ClickUp__clickup_filter_tasks,mcp__claude_ai_ClickUp__clickup_get_task," "$args"
check "connector: it may resolve the current user, for a filter such as assigned to me" "mcp__claude_ai_ClickUp__clickup_resolve_assignees,mcp__claude_ai_ClickUp__clickup_get_user" "$args"
check_absent "connector: no write tool" "create_task_comment" "$args"
check "connector: no shell, edit or web tool" "Bash,Edit,Write" "$args"
run_adapter "$jn" CLICKUP_MCP_SERVER=claude_ai_ClickUp_2 >/dev/null 2>&1
check "connector: CLICKUP_MCP_SERVER names another server" "mcp__claude_ai_ClickUp_2__clickup_get_task" "$(cat "$IP_TMP/claude.args")"
out="$(run_adapter "$jn" CLICKUP_MCP_SERVER='x;y' 2>&1)"
check "connector: a bad server name is refused" "CLICKUP_MCP_SERVER: letters" "$out"
echo 1 >"$IP_TMP/claude.rc"
run_adapter "$jn" >/dev/null 2>&1
check_rc "connector: a failed claude fails the fetch" 1 $?
rm -f "$IP_TMP/claude.rc"

rm -rf "${IP_TMP:?}"
