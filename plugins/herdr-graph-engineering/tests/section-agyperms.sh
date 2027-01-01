#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq programs and literal text
# section-agyperms.sh -- sourced by run-tests.sh; do not run standalone.
# agy-permissions.sh: the allow rules of an orchestrator that runs in agy (Antigravity CLI). In a
# scratch HOME: status and check write nothing, on makes a backup, keeps the user's settings and is
# idempotent, off removes only what on added, a lane agent never gets the rules, and start.sh and
# resume.sh print the state only in an agy chat.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

V_TMP="$(cd "$(mktemp -d)" && pwd -P)"
V_HOME="$V_TMP/home" V_REPO="$V_TMP/repo" V_WT="$V_TMP/wt" V_STATE="$V_TMP/state" V_BIN="$V_TMP/bin"
V_SET="$V_HOME/.gemini/antigravity-cli/settings.json"
V_REC="$V_STATE/herdr-graph/agy/permissions-added.json"
mkdir -p "$V_HOME" "$V_BIN" "$V_STATE"
git init -q -b main "$V_REPO" && git -C "$V_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$V_REPO" worktree add -q "$V_WT" -b feat/v
# nothing here may run agy: a run is a FAIL at the end
printf '#!/bin/sh\necho "$*" >>"%s/agy-ran"\nexit 9\n' "$V_TMP" >"$V_BIN/agy"
chmod +x "$V_BIN/agy"
# vv SCRIPT ARGS...: a plugin script as an agy chat runs it (V_AGY empty: as another client does)
V_AGY=1
vv() {
    local s="$1"; shift
    (cd "${V_CWD:-$V_REPO}" && env -u CLAUDECODE -u HERDR_GRAPH_LANE_AGENT -u HERDR_GRAPH_IN_TICK -u GEMINI_API_KEY -u AGY_ADC_AUTH \
        ANTIGRAVITY_AGENT="$V_AGY" HOME="$V_HOME" XDG_CONFIG_HOME="$V_TMP/config" XDG_STATE_HOME="$V_STATE" \
        PATH="$FIX/stub-herdr:$V_BIN:$PATH" HERDR_STUB_DIR="$V_TMP" HERDR_STUB_KINDS="claude, agy" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 \
        GRAPH_GH=/nonexistent GRAPH_SOCAT=true NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@")
}
vagent() { jq -cn --arg k "$1" --arg d "$V_REPO" '{agents: {o: {name: "graph", pane_id: "w1:p1", tab_id: "w1:t1", workspace_id: "w1", agent: $k, agent_status: "idle", state_change_seq: 1, cwd: $d, foreground_cwd: $d}}}' >"$V_TMP/state.json"; }
vsum() { find "$V_HOME" "$V_STATE/herdr-graph/agy" -type f 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done; }
vbaks() { find "$V_HOME" -name 'settings.json.bak.*' | wc -l | tr -d ' '; }
vallow() { jq -r '.permissions.allow[]?' "$V_SET"; }
vagent agy

echo "== agyperms: status, check and print write nothing =="
before="$(vsum)"
out="$(vv agy-permissions status 2>&1)"; rc=$?
check_rc "status: exit 0" 0 "$rc"
check "no settings: missing" "AGY PERMISSIONS MISSING" "$out"
check "it names the fix command" "agy-permissions.sh on" "$out"
out="$(vv agy-permissions check 2>&1)"; rc=$?
check_rc "check: exit 1 while the rules are missing" 1 "$rc"
out="$(vv agy-permissions print 2>&1)"; rc=$?
check_rc "print: exit 0" 0 "$rc"
check "print shows the rules" "command(bash $PLUGIN/scripts/lane.sh)" "$out"
check_eq "none of them writes a file" "$before" "$(vsum)"
out="$(vv agy-permissions bogus 2>&1)"; rc=$?
check_rc "an unknown command is a usage error" 2 "$rc"

echo "== agyperms: on keeps the settings, with a backup =="
mkdir -p "${V_SET%/*}"
printf '{"model":"m","trustedWorkspaces":["/w"],"permissions":{"allow":["command(make)","command(jq)"],"ask":["command(git push)"],"deny":["command(sudo)"]}}\n' >"$V_SET"
cp "$V_SET" "$V_TMP/old.json"
out="$(vv agy-permissions on 2>&1)"; rc=$?
check_rc "on: exit 0" 0 "$rc"
check "it names the backup" "backup: $V_SET.bak." "$out"
check_rc "the backup is the old file" 0 "$(cmp -s "$V_TMP/old.json" "$V_SET".bak.*; echo $?)"
check_eq "every other setting stays" "$(jq -cS 'del(.permissions.allow, .permissions.deny)' "$V_TMP/old.json")" "$(jq -cS 'del(.permissions.allow, .permissions.deny)' "$V_SET")"
check_eq "the user's allow rules stay first" "command(make) command(jq)" "$(vallow | head -2 | tr '\n' ' ' | sed 's/ $//')"
check_eq "the user's deny rule stays first" "command(sudo)" "$(jq -r '.permissions.deny[0]' "$V_SET")"
check_eq "a rule that the user has is not added again" "1" "$(vallow | grep -cxF 'command(jq)')"
for r in "command(bash $PLUGIN/scripts/start.sh)" "command(bash $PLUGIN/scripts/engine.sh)" "command(herdr agent list)" "command(yq)" "command(git status)" "command(git fetch)" \
    "write_file($V_STATE/herdr-graph)" "read_file($PLUGIN)" "read_file($V_REPO/.git/herdr-graph)" "write_file($V_REPO/.git/herdr-graph/reports)"; do
    check_eq "it allows $r" "1" "$(vallow | grep -cxF -- "$r")"
done
for r in "read_file($V_STATE/herdr-graph/setups)" "write_file($V_STATE/herdr-graph/hooks)" "write_file($V_STATE/herdr-graph/agy)" "read_file($V_REPO/.git/herdr-graph/protected)"; do
    check_eq "it denies $r" "1" "$(jq -r '.permissions.deny[]' "$V_SET" | grep -cxF -- "$r")"
done
check_eq "each script it allows is there" "" "$(vallow | sed -n 's/^command(bash \([^ )]*\).*/\1/p' | while IFS= read -r f; do [ -f "$f" ] || echo "$f"; done)"

echo "== agyperms: the rules are narrow =="
check_eq "no wildcard rule and no whole shell, git or herdr" "" "$(vallow | grep -xE '[a-z_]+\(\*\)|command\((bash|sh|git|herdr|env|gh)\)|command\(regex:\.\*\)')"
check_absent "never the option that skips every permission" "dangerously" "$(cat "$V_SET")"
# a script that runs a command from its arguments, or that only the user decides, still asks
for s in agy-permissions merge merge-permission trial hx step baseline hook-run events data-rules self-update; do
    check_absent "$s.sh still asks" "scripts/$s.sh" "$(vallow)"
done
check_absent "servers.sh run COMMAND still asks" "servers.sh run)" "$(vallow)"
check_absent "servers.sh cleanup still asks: with add --pid it stops any process" "servers.sh cleanup)" "$(vallow)"
check "servers.sh del only takes an entry off the list" "servers.sh del)" "$(vallow)"
check_absent "servers.sh as a whole is not allowed" "servers.sh)" "$(vallow)"
for h in "pane run" "pane send-text" "agent send-keys" "agent start" "plugin install" "worktree remove"; do check_absent "herdr $h still asks" "command(herdr $h" "$(vallow)"; done
# vgit COMMAND: does a regex rule match the whole line, as agy matches it?
vgit() { local r; while IFS= read -r r; do if printf '%s\n' "$1" | grep -qxP -- "$r"; then echo yes; return; fi; done < <(vallow | sed -n 's/^command(regex:\(.*\))$/\1/p'); echo no; }
if printf 'a\n' | grep -qxP a 2>/dev/null; then
    while IFS='|' read -r want c; do
        c="${c//PIPE/|}"
        check_eq "$want: $c" "$want" "$(vgit "$c")"
    done <<'EOF'
yes|git -C /a/b status --short
yes|git -C /a/b log --oneline -5 2>&1 PIPE head -n 3
yes|git -C /a/b fetch --prune origin main
yes|git -C /a/b rev-parse origin/main
no|git -C /a/b status; id
no|git -C /a/b log $(id)
no|git -C /a/b log > /a/file
no|git -C /a/b log PIPE sh
no|git -C /a/b branch -D main
no|git -C /a/b push origin main
no|git -C /a/b fetch --upload-pack=/a/x origin
no|git -C /a/b fetch ext::sh
no|git -C /a/b remote set-url origin x
no|git -C /a/b -c core.pager=x log
EOF
else echo "SKIP agyperms: the git patterns (grep has no -P)"; fi

echo "== agyperms: idempotent, and refreshed after a move =="
before="$(vsum)"
out="$(vv agy-permissions on 2>&1)"; rc=$?
check_rc "on again: exit 0" 0 "$rc"
check "on again: already set" "ALREADY SET" "$out"
check_eq "on again: no file changes and no backup" "$before" "$(vsum)"
out="$(vv agy-permissions status 2>&1)"
check "status: ok" "AGY PERMISSIONS OK" "$out"
vv agy-permissions check >/dev/null 2>&1; rc=$?
check_rc "check: exit 0 with the rules" 0 "$rc"
check_eq "status and check change nothing" "$before" "$(vsum)"
# a rule of an older place of the plugin, recorded as the helper's own, goes away with on
jq '.permissions.allow += ["command(bash /old/scripts/lane.sh)"]' "$V_SET" >"$V_TMP/n" && cat "$V_TMP/n" >"$V_SET"
jq '.allow += ["command(bash /old/scripts/lane.sh)"]' "$V_REC" >"$V_TMP/n" && cat "$V_TMP/n" >"$V_REC"
vv agy-permissions on >/dev/null 2>&1
check_absent "on removes its own rule of an older plugin folder" "/old/scripts" "$(vallow)"
check_eq "a change of the settings has its own backup" "2" "$(vbaks)"

echo "== agyperms: a lane agent never gets these rules =="
echo x >"${V_SET%/*}/antigravity-oauth-token-unified"
vv lane new --repo "$V_REPO" --lane v --pattern solo --idea x --gate true --branch feat/v --owner graph >/dev/null 2>&1
(cd "$V_REPO" && HERDR_GRAPH_IN_TICK=1 XDG_STATE_HOME="$V_STATE" bash "$PLUGIN/scripts/lane.sh" own --repo "$V_REPO" --lane v --kind worktree --id x --workspace w-v --path "$V_WT" >/dev/null)
for role in implementer reviewer; do
    f="$(vv kind --role "$role" --repo "$V_REPO" --lane v --kind agy 2>/dev/null | sed -n 's/^ARGS .*--settings \([^ ]*\).*/\1/p')"
    check "$role: it has session settings" "/herdr-graph/agy/" "$f"
    l="$(jq -r '.permissions.allow[]' "$f" 2>/dev/null)"
    check "$role: the user's own rules stay" "command(jq)" "$l"
    check_absent "$role: no plugin script" "command(bash " "$l"
    check_absent "$role: no herdr" "command(herdr" "$l"
    check_absent "$role: no write in the state folder" "write_file($V_STATE/herdr-graph)" "$l"
done
out="$(cd "$V_REPO" && env HERDR_GRAPH_LANE_AGENT=1 HOME="$V_HOME" XDG_STATE_HOME="$V_STATE" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$V_TMP" bash "$PLUGIN/scripts/agy-permissions.sh" on 2>&1)"; rc=$?
check_rc "a lane agent cannot turn it on" 1 "$rc"

echo "== agyperms: off removes only its own rules =="
jq '.permissions.allow += ["command(ls)"] | .later = 1' "$V_SET" >"$V_TMP/n" && cat "$V_TMP/n" >"$V_SET"
n="$(vbaks)"
out="$(vv agy-permissions off 2>&1)"; rc=$?
check_rc "off: exit 0" 0 "$rc"
check_eq "off makes a backup" "$((n + 1))" "$(vbaks)"
check_eq "what is left: the user's settings, with what they added since" "$(jq -cS '.permissions.allow += ["command(ls)"] | .later = 1' "$V_TMP/old.json")" "$(jq -cS . "$V_SET")"
before="$(vsum)"
out="$(vv agy-permissions off 2>&1)"; rc=$?
check_rc "off again: exit 0" 0 "$rc"
check "off again: nothing to remove" "NOT SET" "$out"
check_eq "off again: no file changes" "$before" "$(vsum)"
printf '{"model":"m"}\n' >"$V_SET"
vv agy-permissions on >/dev/null 2>&1; vv agy-permissions off >/dev/null 2>&1
check_eq "off leaves no empty permissions behind" '{"model":"m"}' "$(jq -c . "$V_SET")"

echo "== agyperms: refusals =="
printf '{ not json' >"$V_SET"
n="$(vbaks)"
out="$(vv agy-permissions on 2>&1)"; rc=$?
check_rc "bad JSON: refused" 1 "$rc"
check "bad JSON: nothing changed" "nothing was changed" "$out"
check_eq "bad JSON: the file stays, no backup" "{ not json $n" "$(cat "$V_SET") $(vbaks)"
printf '{"permissions":{"allow":"command(ls)"}}' >"$V_SET"
out="$(vv agy-permissions on 2>&1)"; rc=$?
check_rc "rules that are no list: refused" 1 "$rc"
check "rules that are no list: nothing changed" "nothing was changed" "$out"
rm -f -- "$V_SET"
mkdir -p "$V_TMP/dots" && printf '{"model":"m"}\n' >"$V_TMP/dots/agy.json" && ln -s "$V_TMP/dots/agy.json" "$V_SET"
vv agy-permissions on >/dev/null 2>&1
check_eq "a linked settings file stays a link" "link" "$(if [ -L "$V_SET" ]; then echo link; else echo file; fi)"
check "and its target has the rules" "command(yq)" "$(cat "$V_TMP/dots/agy.json")"
vv agy-permissions off >/dev/null 2>&1
rm -f -- "$V_SET"

echo "== agyperms: start.sh and resume.sh say it, in an agy chat only =="
check "start.sh in agy: missing" "AGY PERMISSIONS MISSING" "$(vv start --scratch "$V_TMP" 2>&1)"
check "resume.sh in agy: missing" "AGY PERMISSIONS MISSING" "$(vv resume --session graph 2>&1)"
V_AGY=""
check "start.sh: Herdr's own word for the agent counts" "AGY PERMISSIONS MISSING" "$(vv start --scratch "$V_TMP" 2>&1)"
V_AGY=1
check_eq "neither start.sh nor resume.sh writes agy's settings" "absent" "$([ -e "$V_SET" ] && echo present || echo absent)"
vv agy-permissions on >/dev/null 2>&1
check "start.sh in agy: ok" "AGY PERMISSIONS OK" "$(vv start --scratch "$V_TMP" 2>&1)"
check "resume.sh in agy: ok" "AGY PERMISSIONS OK" "$(vv resume --session graph 2>&1)"
V_AGY="" ; vagent claude
check "status in another client: not checked" "AGY PERMISSIONS NOT CHECKED" "$(vv agy-permissions status 2>&1)"
check_absent "start.sh in another client says nothing about it" "AGY PERMISSIONS" "$(vv start --scratch "$V_TMP" 2>&1)"
check_absent "resume.sh in another client says nothing about it" "AGY PERMISSIONS" "$(vv resume --session graph 2>&1)"
check "the orchestrate skill names the command" "agy-permissions.sh" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "docs/agy.md names the command" "agy-permissions.sh" "$(cat "$PLUGIN/docs/agy.md")"
check_eq "nothing ran agy" "absent" "$([ -e "$V_TMP/agy-ran" ] && echo present || echo absent)"

stop_loops
rm -rf -- "${V_TMP:?}"
