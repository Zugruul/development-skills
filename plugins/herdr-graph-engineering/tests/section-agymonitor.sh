#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq programs and literal text
# section-agymonitor.sh -- sourced by run-tests.sh; do not run standalone.
# The session permission rules of the monitor role in agy (src/agy.sh agy_monitor_rules), with a fake agy:
# its routine commands and state paths are allowed, what only the user or the orchestrator does is not.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Y_TMP="$(mktemp -d)"
Y_REPO="$Y_TMP/repo" Y_WT="$Y_TMP/wt" Y_HOME="$Y_TMP/home" Y_BIN="$Y_TMP/bin"
git init -q -b main "$Y_REPO" && git -C "$Y_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$Y_REPO" worktree add -q "$Y_WT" -b feat/y
Y_REPO="$(cd "$Y_REPO" && pwd -P)" Y_WT="$(cd "$Y_WT" && pwd -P)"
Y_APP="$Y_HOME/.gemini/antigravity-cli"
mkdir -p "$Y_BIN" "$Y_APP/cache"
# the fake agy: nothing here may run it (Herdr's stub starts agents); a run is a FAIL at the end
printf '#!/bin/sh\necho "$*" >>"%s/agy-ran"\nexit 9\n' "$Y_TMP" >"$Y_BIN/agy"
printf '#!/bin/sh\nexit 0\n' >"$Y_BIN/claude"
chmod +x "$Y_BIN/agy" "$Y_BIN/claude"
yy() { local s="$1"; shift; (cd "$Y_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u GEMINI_API_KEY -u AGY_ADC_AUTH HOME="$Y_HOME" XDG_CONFIG_HOME="$Y_TMP/config" XDG_STATE_HOME="$Y_TMP/state" PATH="$FIX/stub-herdr:$Y_BIN:$PATH" HERDR_STUB_DIR="$Y_TMP" HERDR_STUB_KINDS="claude, agy" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_START_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
yst() { printf '%s' "$1" >"$Y_TMP/state.json"; : >"$Y_TMP/calls.log"; }
yset() { jq -c "$@" "$Y_TMP/state.json" >"$Y_TMP/s.new" && mv "$Y_TMP/s.new" "$Y_TMP/state.json"; }
yown() { (cd "$Y_REPO" && HERDR_GRAPH_IN_TICK=1 XDG_STATE_HOME="$Y_TMP/state" bash "$PLUGIN/scripts/lane.sh" own --repo "$Y_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$Y_WT" >/dev/null); }
yargs() { sed -n 's/^ARGS //p' <<<"$1"; }
ysettings() { yargs "$1" | tr ' ' '\n' | awk 'f {print; exit} $0 == "--settings" {f = 1}'; }
yst '{}'
echo x >"$Y_APP/antigravity-oauth-token-unified" # a login, so that kind.sh takes agy
yy session set --key pane --value w1:p1 >/dev/null
yy session set --key orchestrator --value graph >/dev/null

echo "== agy: a monitor runs its own commands with no question, and nothing more =="
yy lane new --repo "$Y_REPO" --lane mon --pattern monitor --idea "watch a" --input targets=a --owner graph >/dev/null 2>&1; yown mon
Y_LD="$Y_REPO/.git/herdr-graph"
yallow() { jq -r '.permissions.allow[]?' "$1"; }
out="$(yy kind --role monitor --repo "$Y_REPO" --lane mon --kind agy)"
f="$(ysettings "$out")"
rules="$(yallow "$f")"
yhas() { check_eq "$1" "1" "$(grep -cxF -- "$2" <<<"$rules")"; }
for root in "$Y_LD/live-scripts" "$PLUGIN/scripts"; do
    for s in "monitor.sh check" "monitor.sh sweep" "monitor.sh until" "monitor.sh targets" "monitor.sh probe" "monitor.sh guard" "monitor.sh mask" \
        "monitor.sh push" "monitor.sh streams" "monitor.sh inbox" "monitor.sh status" "monitor.sh findings" "monitor.sh finding raise" "monitor.sh finding clear" \
        "feeder.sh list" "feeder.sh check" report.sh wait.sh pr-ci.sh "lane.sh standup add" "lane.sh standup progress"; do
        yhas "a monitor may run $s (${root##*/})" "command(bash $root/$s)"
    done
done
for p in reports mon-status.json reads/mon streams/lanes/mon feeders/mon; do yhas "a monitor may write $p" "write_file($Y_LD/$p)"; done
check_eq "it may write nothing else" "5" "$(grep -c '^write_file(' <<<"$rules")"
check_eq "each rule is there once" "" "$(sort <<<"$rules" | uniq -d)"
# what only the user or the orchestrator does; a rule is a prefix, so a bare script would allow each subcommand
check_eq "no rule for a whole monitor.sh, feeder.sh or lane.sh" "" "$(grep -E '/(monitor|feeder|lane|lane\.sh standup)(\.sh)?\)$' <<<"$rules")"
check_eq "no rule for a step of the user or the orchestrator" "" "$(grep -E 'monitor\.sh (allow|finding route|finding ack|tell|report-now|stop|restart|close)|standup (mark|title|share)|/(merge|data-rules|engine|trial|agy-permissions)\.sh|command\((git|gh|herdr)|setups|/hooks' <<<"$rules")"
check_eq "no rule for jq and yq: outside the sandbox they read the protected data and write files" "" "$(grep -E '^command\((jq|yq)' <<<"$rules")"
yre() { sed -n 's/^command(regex:\(.*\))$/\1/p' <<<"$rules" | while IFS= read -r re; do ! grep -qxE -- "$re" <<<"$1" || { echo allowed; break; }; done; }
for c in "sleep 300" "pwd" "date -u" "date -u +%Y-%m-%dT%H:%M:%SZ" "date -u '+%H:%M'"; do check_eq "no question for: $c" "allowed" "$(yre "$c")"; done
for c in "sleep 300 > $Y_WT/f" "pwd; rm f" "date -s 10:00" "date -u > f"; do check_eq "a question for: $c" "" "$(yre "$c")"; done
deny="$(jq -r '.permissions.deny[]' "$f")"
check "a monitor may not write in the checkout" "write_file($Y_WT)" "$deny"
check "a monitor may not read the protected data" "read_file($Y_LD/protected)" "$deny"
check "agy still holds it" "GUARD agy:" "$out"
for role in reviewer implementer; do
    rules="$(yallow "$(ysettings "$(yy kind --role "$role" --repo "$Y_REPO" --lane mon --kind agy)")")"
    check_eq "$role gets no command of a monitor" "" "$(grep '^command(' <<<"$rules")"
    check_eq "$role gets no state path of a monitor" "write_file($Y_LD/reports)" "$(grep '^write_file(' <<<"$rules")"
done
mkdir -p "$Y_TMP/state/herdr-graph/agy"
jq -n --arg w "command(bash $PLUGIN/scripts/wait.sh)" '{allow: [$w, "command(jq)"], deny: [], had: {}}' >"$Y_TMP/state/herdr-graph/agy/permissions-added.json"
jq -n --arg w "command(bash $PLUGIN/scripts/wait.sh)" '{permissions: {allow: ["command(ls)", $w, "command(jq)"], deny: ["command(sudo)"]}}' >"$Y_APP/settings.json"
f="$(ysettings "$(yy kind --role monitor --repo "$Y_REPO" --lane mon --kind agy)")"
rules="$(yallow "$f")"
yhas "the user's own rule stays" "command(ls)"
yhas "a rule of the orchestrator that a monitor needs too is there" "command(bash $PLUGIN/scripts/wait.sh)"
check_eq "the other rules of the orchestrator are not" "0" "$(grep -cxF 'command(jq)' <<<"$rules")"
check "the user's own deny rule stays" "command(sudo)" "$(jq -r '.permissions.deny[]' "$f")"
rm -f "$Y_APP/settings.json" "$Y_TMP/state/herdr-graph/agy/permissions-added.json"
yst '{}'
yy engine start --repo "$Y_REPO" --lane mon --node monitor --kind agy >/dev/null 2>&1
ymon() { sed -n 's/.*agent start agy-mon-monitor.* --settings \([^ ]*\).*/\1/p' "$Y_TMP/calls.log"; }
check "the engine starts a monitor with its rules" "command(bash $Y_LD/live-scripts/monitor.sh check)" "$(yallow "$(ymon)")"
yset --arg c "$Y_WT" '.agents["agy-mon-monitor"] |= (.agent = "agy" | .cwd = $c | .agent_session = {value: "talk-m"} | .agent_status = "idle")'
yy lane agents --repo "$Y_REPO" --lane mon >/dev/null 2>&1
yst '{}'
yy reopen --repo "$Y_REPO" --lane mon --agent agy-mon-monitor >/dev/null 2>&1
rules="$(yallow "$(ymon)")"
yhas "a reopened monitor has its commands" "command(bash $Y_LD/live-scripts/monitor.sh check)"
yhas "and its state" "write_file($Y_LD/mon-status.json)"
check "and may not write in the checkout" "write_file($Y_WT)" "$(jq -r '.permissions.deny[]' "$(ymon)")"
check_eq "no test started agy" "no" "$([ -e "$Y_TMP/agy-ran" ] && echo yes || echo no)"

git -C "$Y_REPO" worktree remove --force "$Y_WT" 2>/dev/null
rm -rf "${Y_TMP:?}"
