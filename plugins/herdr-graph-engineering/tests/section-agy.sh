#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq programs and literal text
# section-agy.sh -- sourced by run-tests.sh; do not run standalone.
# The agent kind agy (Antigravity CLI), with a fake agy: its arguments for each access, the sign-in
# check (an agy without a login opens a browser, so it never starts), the session id from agy's own
# folder, reopen and restore, its screen, its tokens, the data rules, and extra folders of a lane.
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
ylane() { yy lane new --repo "$Y_REPO" --lane "$1" --pattern solo --idea "the agy idea" --gate true --branch feat/y --owner graph "${@:2}" >/dev/null 2>&1; yown "$1"; }
yargs() { sed -n 's/^ARGS //p' <<<"$1"; }
ysettings() { yargs "$1" | tr ' ' '\n' | awk 'f {print; exit} $0 == "--settings" {f = 1}'; }
yst '{}'
yy session set --key pane --value w1:p1 >/dev/null
yy session set --key orchestrator --value graph >/dev/null
ylane a

echo "== agy: no login, no start: an agy without a login opens a browser =="
out="$(yy kind --role implementer --repo "$Y_REPO" --lane a --list)"
check "the other kind is offered" "CANDIDATE claude recommended" "$out"
check_absent "agy is no candidate while it is not signed in" "CANDIDATE agy" "$out"
check "the list says why" "WARNING agy is not signed in" "$out"
out="$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy 2>&1)"; rc=$?
check_rc "a chosen agy that is not signed in is refused" 6 "$rc"
check "it says that the user signs in" "NOT SIGNED IN: agy" "$out"
out="$(yy engine start --repo "$Y_REPO" --lane a --node impl --kind agy 2>&1)"
check_absent "the engine starts no agy" "agent start agy" "$(cat "$Y_TMP/calls.log")"
check "the user is asked once (NEEDS YOU)" "1" "$(yy session show --json | jq '[.needs[] | select(.title | test("agy is not signed in"))] | length')"
mkdir -p "$Y_TMP/config/herdr-graph" && : >"$Y_TMP/config/herdr-graph/agy-signed-in"
check "a login in the system keyring: the user's own mark counts" "KIND agy" "$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy)"
rm -f "$Y_TMP/config/herdr-graph/agy-signed-in"
: >"$Y_APP/antigravity-oauth-token-unified"
check "an empty token file is no login" "NOT SIGNED IN" "$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy 2>&1)"
echo x >"$Y_APP/antigravity-oauth-token-unified"

echo "== agy: the arguments of a write role and of a read role =="
out="$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy)"
check "agy is picked" "KIND agy" "$out"
check "a write role edits with no question for each edit" "--mode auto" "$(yargs "$out")"
check_absent "never the option that skips every permission" "dangerously" "$out"
f="$(ysettings "$out")"
check_eq "its report folder needs no question" "[\"write_file($Y_REPO/.git/herdr-graph/reports)\"]" "$(jq -c .permissions.allow "$f")"
check_eq "a write role in a worktree: only the protected data of the lanes is denied" "[\"read_file($Y_REPO/.git/herdr-graph/protected)\"]" "$(jq -c .permissions.deny "$f")"
check_absent "and no read guard line" "GUARD" "$out"
out="$(yy kind --role reviewer --repo "$Y_REPO" --lane a --kind agy)"
f="$(ysettings "$out")"
check "a read role: agy itself refuses a write in the checkout" "\"write_file($Y_WT)\"" "$(jq -c .permissions.deny "$f")"
check "its sandbox may read the Git folder, which is outside a worktree" "\"read_file($Y_REPO/.git)\"" "$(jq -c .permissions.allow "$f")"
check "and the repository of the lane" "\"read_file($Y_REPO)\"" "$(jq -c .permissions.allow "$f")"
check "but never the protected data of the lanes" "\"read_file($Y_REPO/.git/herdr-graph/protected)\"" "$(jq -c .permissions.deny "$f")"
check_absent "and it may not write in the Git folder" "write_file($Y_REPO/.git)" "$(jq -c .permissions.allow "$f")"
check_absent "the Git folder is no extra work folder: that one may be written" "--add-dir" "$(yargs "$out")"
check "and kind.sh says which guard holds" "GUARD agy:" "$out"
Y_WT="$Y_REPO" ylane m
for role in reviewer implementer; do
    out="$(yy kind --role "$role" --repo "$Y_REPO" --lane m --kind agy)"
    check "the main checkout, $role: the protected data is denied too" "\"read_file($Y_REPO/.git/herdr-graph/protected)\"" "$(jq -c .permissions.deny "$(ysettings "$out")")"
    check_absent "and no warning about it" "WARNING agy can read the protected data" "$out"
done
out="$(yy kind --role reviewer --repo "$Y_REPO" --kind agy)"
check "no known checkout: only the brief guards, and it says so" "GUARD brief" "$out"
check "and the user's own choice gets a warning" "WARNING agy cannot read the Git folder" "$out"
ypref() { yy session setting preferred-agents "$1" --session graph >/dev/null 2>&1; }
ypick() { yy kind --role "$1" --repo "$Y_REPO" --lane a "${@:2}" 2>&1; }
ypref "agy, claude"
check "a read role that can read the Git folder may go to agy" "KIND agy" "$(ypick investigator)"
printf '{broken' >"$Y_APP/settings.json"
out="$(ypick investigator)"
check "it cannot: another allowed kind is picked" "KIND claude" "$out"
check "and it says why" "WARNING agy is not picked by itself for this read role: " "$out"
check "the list recommends the other kind too" "CANDIDATE claude recommended" "$(ypick investigator --list | head -1)"
check "agy stays in the list for the user" "CANDIDATE agy" "$(ypick investigator --list)"
check "a write role is not concerned" "KIND agy" "$(ypick implementer)"
ypref "agy only"
out="$(ypick investigator)"
check "agy is the only allowed kind: it is picked" "KIND agy" "$out"
check "with a warning" "WARNING agy cannot read the Git folder" "$out"
ypref clear
rm -f "$Y_APP/settings.json"
printf '{"agentMode": "accept-edits", "permissions": {"deny": ["command(sudo)"], "ask": ["command(git push)"]}}' >"$Y_APP/settings.json"
out="$(yy kind --role reviewer --repo "$Y_REPO" --lane a --kind agy)"
f="$(ysettings "$out")"
check "the user's own mode stays" "--mode accept-edits" "$(yargs "$out")"
check_eq "the user's own rules stay beside the lane's" "command(sudo) [\"command(git push)\"]" "$(jq -r '"\(.permissions.deny[0]) \(.permissions.ask | tojson)"' "$f")"
printf '{"agentMode": "plan"}' >"$Y_APP/settings.json"
check "a saved plan mode would ask for each edit: accept-edits" "--mode accept-edits" "$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy)"
printf '{broken' >"$Y_APP/settings.json"
out="$(yy kind --role reviewer --repo "$Y_REPO" --lane a --kind agy)"
check_absent "settings that do not parse: the user's rules are never replaced" "--settings" "$out"
check "then only the brief guards" "GUARD brief" "$out"
check "and the protected data has no rule: it says so" "WARNING agy can read the protected data of the lanes" "$out"
check "for a write role too" "WARNING agy can read the protected data of the lanes" "$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy)"
rm -f "$Y_APP/settings.json"
mkdir -p "$Y_TMP/config/herdr-graph/roles"
yrole() { printf -- '---\nname: %s\naccess: write\nkind: [agy]\n%s\n---\nWork. {output_path}\n' "$1" "$2" >"$Y_TMP/config/herdr-graph/roles/$1.md"; }
yrole ymodel $'model: gemini-4-carbon-high\neffort: high'
check "the role's model and effort reach agy" "--model gemini-4-carbon-high --effort high" "$(yargs "$(yy kind --role ymodel --repo "$Y_REPO" --lane a)")"
yrole ymode 'model: gemini-4-carbon-high --mode accept-edits'
out="$(yargs "$(yy kind --role ymode --repo "$Y_REPO" --lane a)")"
check "options behind the model reach agy too" "--model gemini-4-carbon-high --mode accept-edits" "$out"
check_eq "and no second mode" "1" "$(tr ' ' '\n' <<<"$out" | grep -cx -- '--mode')"

echo "== agy: more folders for the agents of a lane =="
mkdir -p "$Y_TMP/more" "$Y_TMP/with space"
ylane d --input "add_dirs=$Y_TMP/more,$Y_TMP/with space,relative,$Y_TMP/gone"
out="$(yy kind --role implementer --repo "$Y_REPO" --lane d --kind agy)"
check "agy gets the folder" "--add-dir $Y_TMP/more" "$(yargs "$out")"
check_eq "only the folder that is usable" "1" "$(yargs "$out" | tr ' ' '\n' | grep -cx -- '--add-dir')"
check "a folder that cannot be passed is named" "WARNING add_dirs: $Y_TMP/with space" "$out"
check "also one that does not exist" "WARNING add_dirs: $Y_TMP/gone" "$out"
check "a read role may not write there" "write_file($Y_TMP/more)" "$(jq -c .permissions.deny "$(ysettings "$(yy kind --role reviewer --repo "$Y_REPO" --lane d --kind agy)")")"
check "claude gets it too" "--add-dir $Y_TMP/more" "$(yargs "$(yy kind --role implementer --repo "$Y_REPO" --lane d --kind claude)")"
check_absent "a lane with none: no option" "--add-dir" "$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy)"

echo "== agy: start, session id, reopen and restore =="
yst '{}'
out="$(yy engine start --repo "$Y_REPO" --lane a --node impl --kind agy 2>&1)"
check "the engine starts agy" "STARTED a impl agy-a-impl" "$out"
check "with its arguments" "--mode auto" "$(grep 'agent start agy-a-impl' "$Y_TMP/calls.log")"
check "and the brief reaches it" "the agy idea" "$(jq -r '.agents["agy-a-impl"].last_prompt // ""' "$Y_TMP/state.json")"
check "past the sign-in the item is gone" "0" "$(yy session show --json | jq '[.needs[] | select(.title | test("agy is not signed in"))] | length')"
# ytalk ID START FOLDER: a conversation as agy stores it, the latest one of FOLDER
ytalk() {
    local d="$Y_APP/brain/$1/.system_generated/logs"
    mkdir -p "$d"
    printf '{"step_index":0,"created_at":"%s","type":"USER_INPUT","source":"u","status":"DONE","content":"x"}\n' "$2" >"$d/transcript.jsonl"
    { cat "$Y_APP/cache/last_conversations.json" 2>/dev/null || echo '{}'; } | jq -c --arg f "$3" --arg i "$1" '.[$f] = $i' >"$Y_TMP/lc" && mv "$Y_TMP/lc" "$Y_APP/cache/last_conversations.json"
}
ysid() { yy lane show --repo "$Y_REPO" --lane "$1" --json | jq -r --arg a "$2" '.agents[$a].session // "none"'; }
yset --arg c "$Y_WT" '.agents["agy-a-impl"] |= (.agent = "agy" | .cwd = $c | .agent_status = "idle")'
ytalk old-talk 2020-01-01T00:00:00Z "$Y_WT"
yy lane agents --repo "$Y_REPO" --lane a >/dev/null 2>&1
check_eq "a conversation older than the agent is not its session" "none" "$(ysid a agy-a-impl)"
ytalk talk-1 2099-01-01T00:00:00Z "$Y_WT"
yy lane agents --repo "$Y_REPO" --lane a >/dev/null 2>&1
check_eq "Herdr gives no id: the folder's latest conversation is the session" "talk-1" "$(ysid a agy-a-impl)"
yset --arg c "$Y_WT" '.agents.two = {name: "my-own", agent: "agy", cwd: $c, pane_id: "w9:p9", agent_status: "idle"}'
ytalk talk-2 2099-01-02T00:00:00Z "$Y_WT"
yy lane agents --repo "$Y_REPO" --lane a >/dev/null 2>&1
check_eq "two agy agents in one folder: no guess, the recorded id stays" "talk-1" "$(ysid a agy-a-impl)"
yset '.agents["agy-a-impl"].agent_session = {value: "from-herdr"}'
yy lane agents --repo "$Y_REPO" --lane a >/dev/null 2>&1
check_eq "an id that Herdr gives wins" "from-herdr" "$(ysid a agy-a-impl)"
yst '{}'
out="$(yy reopen --repo "$Y_REPO" --lane a --agent agy-a-impl 2>&1)"
check "reopen resumes the conversation" "REOPENED a agy-a-impl (agy, session from-herdr" "$out"
check "by its id, with the rights of its role" "--conversation from-herdr --mode auto" "$(grep 'agent start agy-a-impl' "$Y_TMP/calls.log")"
mv "$Y_APP/antigravity-oauth-token-unified" "$Y_TMP/tok"
yst '{}'
check "reopen without a login: refused" "NOT SIGNED IN: agy" "$(yy reopen --repo "$Y_REPO" --lane a --agent agy-a-impl 2>&1)"
check_absent "and nothing was made" "tab create" "$(cat "$Y_TMP/calls.log")"
mv "$Y_TMP/tok" "$Y_APP/antigravity-oauth-token-unified"
ylane r; ylane s
for l in r s; do
    yst '{}'
    yy engine start --repo "$Y_REPO" --lane "$l" --node impl --kind agy >/dev/null 2>&1
    yset --arg n "agy-$l-impl" '.agents[$n] |= (.agent = "agy" | .agent_session = {value: "talk-9"} | .agent_status = "idle")'
    yy lane agents --repo "$Y_REPO" --lane "$l" >/dev/null 2>&1
    lane_close_fixture yy "$Y_REPO" "$l" >/dev/null 2>&1
done
yst '{}'
out="$(yy restore --repo "$Y_REPO" --lane r 2>&1)"
check "restore brings the conversation back" "AGENT agy-r-impl (agy, session talk-9)" "$out"
check "with the same arguments" "--conversation talk-9 --mode auto" "$(grep 'agent start agy-r-impl' "$Y_TMP/calls.log")"
mv "$Y_APP/antigravity-oauth-token-unified" "$Y_TMP/tok"
yst '{}'
check "restore without a login: no agent, and it says why" "AGENT NOT RESTORED: NOT SIGNED IN: agy" "$(yy restore --repo "$Y_REPO" --lane s 2>&1)"
check_absent "and no agy started" "agent start agy" "$(cat "$Y_TMP/calls.log")"
mv "$Y_TMP/tok" "$Y_APP/antigravity-oauth-token-unified"
# a closed lane owns no worktree any more: the rights come from the folder that the agent starts in
ylane u
yst '{}'
yy engine start --repo "$Y_REPO" --lane u --node impl --kind agy >/dev/null 2>&1
yset --arg c "$Y_WT" '.agents["agy-u-impl"] |= (.agent = "agy" | .cwd = $c | .agent_session = {value: "talk-u"} | .agent_status = "idle")'
yy lane agents --repo "$Y_REPO" --lane u >/dev/null 2>&1
lane_close_fixture yy "$Y_REPO" u >/dev/null 2>&1
yclosed="$Y_REPO/.git/herdr-graph/closed/u.yaml"
yq -i '.graph.impl.agent = "reviewer"' "$yclosed"
yreopen() { yst '{"panes": {"w7:p1": {"pane_id": "w7:p1", "workspace_id": "w7"}}}'; yy reopen --repo "$Y_REPO" --lane u --agent agy-u-impl --pane w7:p1 2>&1; }
ystarted() { sed -n 's/.*agent start agy-u-impl.* --settings \([^ ]*\).*/\1/p' "$Y_TMP/calls.log"; }
out="$(yreopen)"
check "a read role of a closed lane opens again" "REOPENED u agy-u-impl" "$out"
check "it may not write in its folder" "\"write_file($Y_WT)\"" "$(jq -c .permissions.deny "$(ystarted)")"
check "and git works there" "\"read_file($Y_REPO/.git)\"" "$(jq -c .permissions.allow "$(ystarted)")"
check_absent "no warning" "WARNING" "$out"
yq -i '.agents["agy-u-impl"].cwd = "/nonexistent/gone"' "$yclosed"
check "its folder is gone, it starts in the main checkout: it says that agy does not hold it" "WARNING agy itself does not refuse a write" "$(yreopen)"

echo "== agy: the folder trust answer holds only for its own repository =="
ylane t1
yst '{"start": "not_ready"}'
yy session add --list standing --text "trust the clones of /elsewhere/other-repo" >/dev/null
out="$(yy engine start --repo "$Y_REPO" --lane t1 --node impl --kind agy 2>&1)"
check "an answer with no repository that names another one: the user is asked" "WAIT t1 agy-t1-impl waits on the folder trust dialog" "$out"
for text in "trust /elsewhere/repo" "trust lane worktrees of my-repo" "trust lane worktrees of this repository"; do
    yy session del --list standing --id "$(yy session show --json | jq -r '.standing[0].id')" >/dev/null
    yy session add --list standing --text "$text" >/dev/null
    check "not answered by: $text" "WAIT t1" "$(yy engine start --repo "$Y_REPO" --lane t1 --node impl --kind agy 2>&1)"
done
yy session set --key scratch --value "$Y_TMP/scratch" >/dev/null; mkdir -p "$Y_TMP/scratch"
echo "folder trust for repo-two worktrees: yes" >"$Y_TMP/scratch/graph-dialogs"
check "a dialogs line of a repository whose name only starts the same" "WAIT t1" "$(yy engine start --repo "$Y_REPO" --lane t1 --node impl --kind agy 2>&1)"
echo "folder trust for lane worktrees of repo: yes" >"$Y_TMP/scratch/graph-dialogs"
check "a dialogs line that names this repository answers" "DID t1 answered the folder trust dialog of agy-t1-impl" "$(yy engine start --repo "$Y_REPO" --lane t1 --node impl --kind agy 2>&1)"
rm -f "$Y_TMP/scratch/graph-dialogs"
yy session del --list standing --id "$(yy session show --json | jq -r '.standing[0].id')" >/dev/null
yy session add --list standing --text "trust $Y_REPO and its lanes" >/dev/null
check "a text that names this repository's path answers" "DID t1 answered" "$(yy engine start --repo "$Y_REPO" --lane t1 --node impl --kind agy 2>&1)"

echo "== agy: its screen =="
yrule="────────────────────────────────────────────────────────────"
yfoot="$yrule$yrule
>
$yrule$yrule
? for shortcuts                                        auto · Gemini 4 Hydrogen · low"
yclaim() { bash -c '. "$1/scripts/src/result.sh"; screen_claim impl "$2" | jq -r "[.kind, .result, .ref] | join(\"|\")"' _ "$PLUGIN" "$1"; }
check_eq "a RESULT line only in the echoed prompt is no result" "none||" "$(yclaim "$yrule
> Add a line. End with exactly this last line:
  NODE impl RESULT: pass <sha>

● Edited 1 file (note.txt)
  Still at it.

$yfoot")"
check_eq "the agent's own line is" "result|pass|done" "$(yclaim "$yrule
> Add a line. End with exactly this last line:
  NODE impl RESULT: pass <sha>

● Edited 1 file (note.txt)

  Added it.
  NODE impl RESULT: pass done

$yfoot")"
check_eq "a follow-up after a result: the old result does not count again" "question|question|NEED DECISION: which port?" "$(yclaim "$yrule
> First.

● Ran (true)
  NODE impl RESULT: question x

$yrule
> Go on.

○ Thought for 2s (ports)

  NEED DECISION: which port?

$yfoot")"
check_eq "a quote in another client's answer is no prompt" "result|pass|abc" "$(yclaim "⏺ As you said:
> quoted words
⏺ NODE impl RESULT: pass abc
❯ ")"
ybusy() { bash -c '. "$1/scripts/src/result.sh"; background_work agy "$2" && echo busy || echo clear' _ "$PLUGIN" "$1"; }
check_eq "a task in its footer is background work" "busy" "$(ybusy "$yfoot · 1 task")"
check_eq "a running subagent in its last line too" "busy" "$(ybusy "● Agent(image-generator: a hero) Generating image
$yfoot · 1 subagent(s)")"
check_eq "no subagent left: not" "clear" "$(ybusy "$yfoot · 0 subagent(s)")"
check_eq "a text that waits in its queue: it works" "busy" "$(ybusy "Press up to edit queued messages
$yfoot")"
check_eq "a footer without one is not" "clear" "$(ybusy "  I closed 2 tasks.
$yfoot")"

echo "== agy: Herdr says idle while its subagent works: no nudge, no stopped event, no second text =="
ylane q
yst '{}'
yy engine start --repo "$Y_REPO" --lane q --node impl --kind agy >/dev/null 2>&1
yscreen() { yset --arg s "$1" --arg c "$Y_WT" '.agents["agy-q-impl"] |= (.agent = "agy" | .agent_status = "idle" | .cwd = $c | .state_change_seq = ((.state_change_seq // 0) + 1) | .screen = $s)'; : >"$Y_TMP/calls.log"; }
ysub="● Agent(image-generator: a hero) Generating image

$yfoot · 1 subagent(s)"
yscreen "$ysub"
yy drift --repo "$Y_REPO" >/dev/null 2>&1
out="$(yy engine tick --repo "$Y_REPO" 2>&1; yy engine tick --repo "$Y_REPO" 2>&1)"
check_absent "a running subagent: no nudge" "Your turn ended" "$(cat "$Y_TMP/calls.log")"
check_absent "and it is not stopped" "stopped" "$out"
check_absent "no stopped event" "stopped" "$(jq -r '[.open[]? | select(.lane == "q") | .reason] | join(" ")' "$Y_TMP/state/herdr-graph/sessions/graph.events.json" 2>/dev/null)"
printf 'Use port 80.\n' >"$Y_TMP/msg.txt"
ysend() { yy brief send --agent agy-q-impl --file "$Y_TMP/msg.txt" "$@" 2>&1; }
out="$(ysend)"; rc=$?
check_rc "a text to it is refused as to a working agent" 4 "$rc"
check "and it says why" "is working" "$out"
check_absent "nothing was sent" "agent prompt agy-q-impl" "$(cat "$Y_TMP/calls.log")"
yscreen "Press up to edit queued messages
$ysub"
check "a steer that its queue holds is QUEUED" "QUEUED" "$(ysend --steer)"
yscreen "Press up to edit queued messages
$ysub"
check "the same text again while one waits there: not sent again" "already waits" "$(ysend --steer)"
check_absent "really not" "agent prompt" "$(cat "$Y_TMP/calls.log")"
printf 'Use port 81.\n' >"$Y_TMP/msg.txt"
check "another text goes out" "QUEUED" "$(ysend --steer)"
yscreen "user@host:~/wt$ agy --mode auto"
out="$(HERDR_GRAPH_AGY_READY=1 ysend)"; rc=$?
check_rc "agy has not drawn its input box yet: the text would go to the shell" 1 "$rc"
check "so it is not sent" "NOT SENT: agy shows no input box" "$out"
check_absent "really not sent" "agent prompt" "$(cat "$Y_TMP/calls.log")"
yscreen "wt on feat/y
❯ agy --mode auto"
out="$(HERDR_GRAPH_AGY_READY=1 ysend)"; rc=$?
check_rc "a shell whose prompt is ❯ is no input box of agy" 1 "$rc"
check "that says so" "NOT SENT: agy shows no input box" "$out"
check_absent "and nothing goes to that shell" "agent prompt" "$(cat "$Y_TMP/calls.log")"
yscreen "  Ready.

$yfoot"
check "with the input box it is" "SENT" "$(ysend)"
yscreen "  Ready again.

$yfoot · 1 task"
check "only a task of it runs, such as a server: it takes a text" "SENT" "$(ysend)"
yscreen "  Choose a theme:
  1. dark
  2. light"
rm -f "$Y_REPO/.git/herdr-graph/busy.json"
yy drift --repo "$Y_REPO" >/dev/null 2>&1
out="$(yy engine tick --repo "$Y_REPO" 2>&1)"
check "stopped, with no input box: the orchestrator hears it" "DO q stopped: impl (agy-q-impl)" "$out"
check_absent "and no nudge goes out" "agent prompt agy-q-impl" "$(cat "$Y_TMP/calls.log")"
# its transcript shows each earlier prompt as a ">" under a rule too: that is no input box
yearlier="$yrule
> Add a line to note.txt
● Edited 1 file (note.txt)
  Done."
ymenu="$yearlier

  Select a model
  1. x
  2. y"
yscreen "$ymenu"
out="$(HERDR_GRAPH_AGY_READY=1 ysend)"; rc=$?
check_rc "an earlier prompt above a menu is no input box" 1 "$rc"
check "so the text is not sent" "NOT SENT: agy shows no input box" "$out"
check_absent "and no Enter goes to the menu" "agent prompt" "$(cat "$Y_TMP/calls.log")"
yscreen "$ymenu"
rm -f "$Y_REPO/.git/herdr-graph/busy.json"
yy drift --repo "$Y_REPO" >/dev/null 2>&1
out="$(yy engine tick --repo "$Y_REPO" 2>&1)"
check "a tick says that it stopped" "DO q stopped: impl (agy-q-impl)" "$out"
check_absent "and does not nudge the menu" "agent prompt agy-q-impl" "$(cat "$Y_TMP/calls.log")"
yscreen "$yearlier

$yfoot"
check "an earlier prompt with the real input box below it" "SENT" "$(ysend)"
yscreen "$yearlier

$yrule
> a draft of
  two lines
$yrule
? for shortcuts                                        auto · Gemini 4 Hydrogen · low"
check "an input box that holds a draft" "SENT" "$(ysend)"
ybox() { bash -c '. "$1/scripts/src/result.sh"; agy_box "$2" && echo box || echo none' _ "$PLUGIN" "$1"; }
check_eq "an empty screen keeps its answer" "box" "$(ybox "
 ")"
check_eq "a menu right under the box takes the Enter: no input box" "none" "$(ybox "$yrule
> /mod
$yrule
  1. x
  2. y")"
check_eq "a menu in rules below an earlier prompt: none" "none" "$(ybox "$yearlier
$yrule
  Select a model
  1. x
$yrule
  enter to select")"
check_eq "a prompt right above a rule and a long dialog: none" "none" "$(ybox "$yrule
> /model
$yrule
  Select a model
  x
  y")"
check_eq "a box that a shell prompt follows: agy ended" "none" "$(ybox "$yfoot
❯ ")"
yscreen "  I think I am done.

$yfoot"
yset '.prompt = "stalled"'
rm -f "$Y_REPO/.git/herdr-graph/busy.json"
yy drift --repo "$Y_REPO" >/dev/null 2>&1
yy engine tick --repo "$Y_REPO" >/dev/null 2>&1
check "nothing left: it is nudged" "Your turn ended" "$(cat "$Y_TMP/calls.log")"
yscreen "  I think I am done still.

$yfoot"
yy drift --repo "$Y_REPO" >/dev/null 2>&1
out="$(yy engine tick --repo "$Y_REPO" 2>&1)"
check_absent "a nudge that Herdr did not confirm is not sent again" "Your turn ended" "$(cat "$Y_TMP/calls.log")"
yset 'del(.prompt)'
yy lane node --repo "$Y_REPO" --lane q --node impl --status "done" --result pass --ref x >/dev/null 2>&1
yfu="$Y_TMP/state/herdr-graph/followups/agy-q-impl.json"
jq -cn --argjson t "$(($(date +%s) + 5))" '{agent: "agy-q-impl", at: $t, file: "m", seq: "0"}' >"$yfu"
yscreen "$ysub"
check_absent "a follow-up round goes on while its subagent works" "followup-result" "$(yy engine tick --repo "$Y_REPO" --lane q --wait 2>&1)"
# an agent that the user started and the graph adopted has any name
yname() { yset --arg n "$1" '.agents["agy-q-impl"].name = $n'; yq -i ".nodes.impl.agent = \"$1\"" "$Y_REPO/.git/herdr-graph/q.yaml"; }
yname helper
jq -c '.agent = "helper"' "$yfu" >"${yfu%/*}/helper.json"
check_absent "also for an agy agent with another name" "followup-result" "$(yy engine tick --repo "$Y_REPO" --lane q --wait 2>&1)"
rm -f "${yfu%/*}/helper.json"
yname agy-q-impl
yscreen "  All done.

$yfoot"
check "and ends when nothing is left" "DO q followup-result - impl (agy-q-impl)" "$(yy engine tick --repo "$Y_REPO" --lane q --wait 2>&1)"
yrun() { yy lane show --repo "$Y_REPO" --lane q --json | jq -r '.nodes.impl | "\(.status) \(.run)"'; }
# in the file: lane.sh node would ask for a tick, which starts the node first
yq -i '.nodes.impl.status = "waiting"' "$Y_REPO/.git/herdr-graph/q.yaml"
yscreen "$ysub"
was="$(yrun)"
out="$(yy engine start --repo "$Y_REPO" --lane q --node impl --kind agy 2>&1)"
check "a retry while its subagent works: it waits" "WAIT q the previous agent agy-q-impl is working" "$out"
check_eq "and no new run is recorded" "$was" "$(yrun)"
yscreen "  All done.

$yfoot · 1 task"
check "a retry while only a task runs starts" "STARTED q impl" "$(yy engine start --repo "$Y_REPO" --lane q --node impl --kind agy 2>&1)"
check "and its brief arrives" "agent prompt agy-q-impl" "$(cat "$Y_TMP/calls.log")"

echo "== agy: no disposal while its subagent works, though Herdr says idle =="
yentry() { yy lane show --repo "$Y_REPO" --lane q --json | jq -r '[.owned[] | select(.kind == "agent" and .status == "owned" and .name == "agy-q-impl") | .n] | last // "none"'; }
ydispose() { yy dispose --repo "$Y_REPO" --lane q --entry "$(yentry)" "$@" 2>&1; }
yscreen "$ysub"
out="$(ydispose --superseded)"; rc=$?
check_rc "a subagent of it works: refused" 6 "$rc"
check "and it says why" "NOT DISPOSED: agy-q-impl is working" "$out"
check_absent "its pane stays" "pane close" "$(cat "$Y_TMP/calls.log")"
check "the user's yes has the same check" "NOT DISPOSED: agy-q-impl is working" "$(ydispose --yes)"
ykeep="$(cat "$Y_TMP/state.json")" yfile="$(cat "$Y_REPO/.git/herdr-graph/q.yaml")"
yback() { yst "$ykeep"; printf '%s\n' "$yfile" >"$Y_REPO/.git/herdr-graph/q.yaml"; }
check "a force close stops it" "DISPOSED q entry" "$(ydispose --yes --force)"
check "and closes its pane" "pane close" "$(cat "$Y_TMP/calls.log")"
yback
check "the data rules stop it too" "DISPOSED q entry" "$(ydispose --data-rules)"
yback
yscreen "  All done.

$yfoot · 1 task"
check "only a task of it runs, such as a server: disposed of" "DISPOSED q entry" "$(ydispose --superseded)"
check "and its pane is closed" "pane close" "$(cat "$Y_TMP/calls.log")"

echo "== agy: tokens from its own transcript =="
ystep() { printf '{"step_index":%s,"created_at":"%s","type":"PLANNER_RESPONSE","source":"m","status":"DONE","content":"x","model":"%s","input_tokens":%s,"cache_read_tokens":%s,"output_tokens":%s}\n' "$@"; }
Y_DIR="$Y_REPO/.git/herdr-graph"
ycost() { # LANE SESSION
    printf '{"lane": "%s", "repo": "/fake/repo", "state": "done", "created": "2026-06-15T10:00:00Z", "graph": {"impl": {}}, "nodes": {"impl": {"status": "done"}},
        "agents": {"agy-%s-impl": {"node": "impl", "kind": "agy", "session": "%s"}},
        "history": ["2026-06-15T10:01:00Z impl running tab w:t1", "2026-06-15T10:01:00Z impl runs as agy", "2026-06-15T10:30:00Z impl done pass r", "2026-06-15T10:50:00Z state working -> done: settled"]}' "$1" "$1" "$2" | yq -P -o=yaml '.' >"$Y_DIR/$1.yaml"
    yy costs collect --repo "$Y_REPO" --lane "$1" 2>&1
}
ytalk cost-1 2026-06-15T10:02:00Z /w/none; ytalk cost-sub 2026-06-15T10:03:00Z /w/none
ystep 1 2026-06-15T10:02:00Z gemini-4-carbon-high 1000 0 50 >>"$Y_APP/brain/cost-1/.system_generated/logs/transcript.jsonl"
ystep 3 2026-06-15T10:04:00Z gemini-4-carbon-high 200 900 10 >>"$Y_APP/brain/cost-1/.system_generated/logs/transcript.jsonl"
mkdir -p "$Y_APP/brain/cost-1/.system_generated/subagents"; echo '{"conversationId": "cost-sub"}' >"$Y_APP/brain/cost-1/.system_generated/subagents/cost-sub.json"
ystep 1 2026-06-15T10:03:00Z gemini-4-hydrogen-low 7 0 3 >>"$Y_APP/brain/cost-sub/.system_generated/logs/transcript.jsonl"
ycost cy cost-1 >/dev/null
check_eq "input, output and cached tokens, its subagent's too" '{"input":1207,"output":63,"cache_read":900,"cache_write":0}' "$(jq -c '.runs[0].tokens' "$Y_DIR/costs/cy.json")"
check_eq "a model with no price is named, so its cost shows as not known" '["gemini-4-carbon-high","gemini-4-hydrogen-low"] false' "$(jq -r '"\(.runs[0].unpriced | tojson) \(.runs[0].unknown)"' "$Y_DIR/costs/cy.json")"
ytalk cost-0 2026-06-15T10:02:00Z /w/none
check "a transcript with no token counts: not known" "at least" "$(ycost cz cost-0)"
check_eq "and no cost of 0" 'true null' "$(jq -r '"\(.runs[0].unknown) \(.runs[0].cost)"' "$Y_DIR/costs/cz.json")"
check "with the reason" "no token counts" "$(jq -c .missing "$Y_DIR/costs/cz.json")"
check_eq "a lane with no transcript: not known" 'true null' "$(ycost cx nowhere >/dev/null; jq -r '"\(.runs[0].unknown) \(.runs[0].cost)"' "$Y_DIR/costs/cx.json")"

echo "== agy: the data rules refuse it for marked data =="
out="$(yy data-rules pick --kind agy --tags phi 2>&1)"; rc=$?
check_rc "a marked lane gets no agy" 6 "$rc"
check "the reason: this plugin has no guard in agy" "NO ALLOWED PROFILE agy for phi: this plugin has no guard in agy" "$out"
check "work with no mark: no profile, no refusal" "NO PROFILE agy" "$(yy data-rules pick --kind agy --tags none 2>&1)"
out="$(yy kind --role implementer --repo "$Y_REPO" --lane a --kind agy --data phi 2>&1)"
check "kind.sh refuses it too" "NO ALLOWED PROFILE" "$out"

echo "== agy: used only when the user names it, and never by itself for a review =="
check_eq "no shipped role names agy" "" "$(grep -l '^kind:.*agy' "$PLUGIN"/roles/*.md)"
ypref clear
check "an implementer: claude" "KIND claude" "$(ypick implementer)"
out="$(ypick implementer --list)"
check "the list recommends claude" "CANDIDATE claude recommended" "$(head -1 <<<"$out")"
check "agy is there for the user, not recommended" "CANDIDATE agy on-request" "$out"
check "the user's own choice runs" "KIND agy" "$(ypick implementer --kind agy)"
check "a review of claude's work: claude again, never agy" "KIND claude" "$(ypick reviewer --not claude)"
check "the list says so" "CANDIDATE agy on-request" "$(ypick reviewer --not claude --list)"
check "claude for it is not refused because of agy" "KIND claude" "$(ypick reviewer --not claude --kind claude)"
check "a failed claude: no kind, and not agy" "NO KIND" "$(ypick reviewer --without claude)"
check "also for an implementer" "NO KIND" "$(ypick implementer --without claude)"
check "agy wrote the change and claude failed: still no review by agy itself" "NO KIND" "$(ypick reviewer --not agy --without claude)"
ypref "claude; review: any other"
check "any other kind for a review does not name agy" "KIND claude" "$(ypick reviewer --not claude)"
ypref "agy, claude"
check "preferred-agents names agy: an implementer runs on it" "KIND agy" "$(ypick implementer)"
check "a review does not, while claude is allowed" "KIND claude" "$(ypick reviewer)"
check "also when claude wrote the change" "KIND claude" "$(ypick reviewer --not claude)"
check "nor the review of a pull request" "KIND claude" "$(ypick pr-reviewer --not claude)"
check_absent "and it is not recommended for one" "agy recommended" "$(ypick reviewer --not claude --list)"
check "claude failed: no kind, and not agy" "NO KIND" "$(ypick reviewer --without claude)"
check "also when agy wrote the change" "NO KIND" "$(ypick reviewer --not agy --without claude)"
printf -- '---\nname: security-reviewer\naccess: read\nkind: [claude]\n---\nWork. {output_path}\n' >"$Y_TMP/config/herdr-graph/roles/security-reviewer.md"
check "a review role of the user's own is a review too" "KIND claude" "$(ypick security-reviewer --not claude)"
check "also with no implementer named" "NO KIND" "$(ypick security-reviewer --without claude)"
printf -- '---\nname: agy-reviewer\naccess: read\nkind: [agy]\n---\nWork. {output_path}\n' >"$Y_TMP/config/herdr-graph/roles/agy-reviewer.md"
ypref clear
check "a review role of the user's own that names only agy runs on it" "KIND agy" "$(ypick agy-reviewer --not claude)"
ypref "claude; review: agy"
check "the user names agy alone for reviews: their own words" "KIND agy" "$(ypick reviewer --not claude)"
ypref clear
check "a role file of the user that names agy" "KIND agy" "$(ypick ymodel)"

check_eq "no test started agy" "no" "$([ -e "$Y_TMP/agy-ran" ] && echo yes || echo no)"

git -C "$Y_REPO" worktree remove --force "$Y_WT" 2>/dev/null
rm -rf "${Y_TMP:?}"
