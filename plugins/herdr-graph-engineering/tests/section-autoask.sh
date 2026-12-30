#!/usr/bin/env bash
# section-autoask.sh -- sourced by run-tests.sh; do not run standalone.
# auto-ask (on by default, session scope): while AFK is off, each new NEEDS YOU item (a lane
# question never put to the user, a session need) is a watcher event that names the item id, so the
# orchestrator asks the user at once. With AFK on, or auto-ask off, nothing changes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_REPO="$A_TMP/repo"
git init -q -b main "$A_REPO" && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
A_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$A_TMP/state"
# the suite turns the default off (run-tests.sh); here it is the user's default again
as() { local s="$1"; shift; (cd "$A_TMP" && env -u HERDR_GRAPH_AUTO_ASK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$A_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="${A_CLOCK:-1000000}" HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ahook() { printf '%s' "$2" | HERDR_PANE_ID=w1:p1 as hook "$1"; }
arec() { as notify reconcile --session graph >/dev/null 2>&1; }
alist() { as notify list --session graph 2>&1; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$A_TMP/state.json"
as session set --key pane --value w1:p1 >/dev/null
as session set --key orchestrator --value graph >/dev/null

echo "== auto-ask: the setting =="
check "on by default" "AUTO-ASK on (default)" "$(as session setting auto-ask status)"
check "HERDR_GRAPH_AUTO_ASK=off turns the default off" "AUTO-ASK off (user)" "$(cd "$A_TMP" && HERDR_GRAPH_AUTO_ASK=off bash "$PLUGIN/scripts/session.sh" setting auto-ask status)"
check "off for the session" "AUTO-ASK off for this session" "$(as session setting auto-ask off)"
check "kept in the session file" "AUTO-ASK off (session)" "$(as session autoask status)"
check "the user's off wins over the default" "AUTO-ASK off (session)" "$(cd "$A_TMP" && bash "$PLUGIN/scripts/session.sh" autoask status)"
as session setting auto-ask on >/dev/null
check "on again" "AUTO-ASK on (session)" "$(as session setting auto-ask status)"
as session setting auto-ask on --repo "$A_REPO" >/dev/null 2>&1; rc=$?
check_rc "the session scope only" 2 "$rc"
check "the startup settings block shows it" "AUTO-ASK on (session)" "$(as resume --settings --session graph)"
check "the settings table holds it" "| \`auto-ask\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the settings skill names it" "auto-ask" "$(sed -n 3p "$PLUGIN/skills/settings/SKILL.md")"

echo "== auto-ask: a new item is an event that names its id =="
as lane new --repo "$A_REPO" --lane q --pattern investigate --idea x --owner graph >/dev/null
as lane ask --person access --repo "$A_REPO" --lane q --node investigate --text "merge order?" >/dev/null
as session add --list needs --person access --title "reload" --text "type /reload-plugins" >/dev/null
nid="$(as session show --json | jq -r '.needs[-1].id')"
arec
msg="$(as notify take --session graph 2>&1)"
check "items that arrive together are one message" "graph: q/investigate ask-user #1, session/- ask-need #$nid" "$msg"
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/common.sh
check "the hook knows it as the watcher's message" "yes" "$( (. "$PLUGIN/scripts/src/common.sh"; [[ "$msg" =~ $EVENT_MESSAGE_RE ]] && echo yes || echo no) )"
check_absent "never the question's text" "merge order" "$msg"
out="$(ahook stop '{"stop_hook_active":false}')"
check "the stop hook names the dialog form" "AskUserQuestion" "$out"
check "and points at the rules that hold its form, instead of repeating them" "references/auto-ask.md" "$out"
check_rc "the reason, which goes back at every stop, stays short" 0 "$([ "$(jq -r .reason <<<"$out" | wc -c | tr -d ' ')" -lt 350 ] && echo 0 || echo 1)"
as lane asked --repo "$A_REPO" --lane q --id 1 >/dev/null
as session del --list needs --id "$nid" >/dev/null
arec
check_absent "once recorded, the question leaves" "ask-user" "$(alist)"
check_absent "and the need too" "ask-need" "$(alist)"

echo "== auto-ask: AFK on or auto-ask off changes nothing =="
as lane ask --person access --repo "$A_REPO" --lane q --node investigate --text "second?" >/dev/null
as session add --list needs --person access --text "another" >/dev/null
as session afk on >/dev/null
A_CLOCK=1001000 arec
check_absent "AFK on: the question waits with no reminder" "awaiting-user" "$(alist)"
check_absent "AFK on: no ask event" "ask-" "$(alist)"
check "AFK on: the stop hook stays quiet" "[]" "[$(ahook stop '{"stop_hook_active":false}')]"
as session afk off >/dev/null
as session setting auto-ask off >/dev/null
A_CLOCK=1002000 arec
check "auto-ask off: the question only waits" "awaiting-user" "$(alist)"
check "notify.sh ack leaves a question that only waits for the user (no awaiting-user ack)" "NOTHING TO ACK" "$(as notify ack --session graph --lane q 2>&1)"
check_absent "auto-ask off: no ask event" "ask-" "$(alist)"
out="$(ahook stop '{"stop_hook_active":false}')"
check "auto-ask off: today's stop hook" "question dialog" "$out"
check_absent "without the dialog form" "AskUserQuestion" "$out"
as session setting auto-ask on >/dev/null
A_CLOCK=1003000 arec
check "back on: the waiting question is an event" "q/investigate ask-user #2" "$(as notify take --session graph 2>&1)"

rm -rf "$A_TMP"
export XDG_STATE_HOME="$A_STATE_OLD"
unset -f as ahook arec alist
